#import "Studio.h"
#import "QuicksnapPolicy.h"
#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <PhotosUI/PhotosUI.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#include <string.h>

static char qsButtonKey;
static os_unfair_lock pendingLock = OS_UNFAIR_LOCK_INIT;
static UIImage *pendingImage;
static CVPixelBufferRef pendingBuffer;
static double pendingExpires;
static double pendingConsumedUntil;

static IMP oldProtectEnabled, oldProtectForced, oldIsProtected, oldProtectedLayout;
static IMP oldCreationAppear, oldCreationLayout;
static IMP oldOpticTakePhoto, oldWrapperTakePhoto;
static IMP oldOpticNextFrame, oldWrapperNextFrame;
static IMP oldPhotoResultImage, oldSampleBufferImage;
static atomic_bool qsHooksInstalled;
static atomic_bool qsLoadQueued;
static BOOL dyldRegistered;

static double clockNow(void) { return NSProcessInfo.processInfo.systemUptime; }

static UIImage *activePendingImage(BOOL markConsumed) {
    os_unfair_lock_lock(&pendingLock);
    double t = clockNow();
    UIImage *img = nil;
    if (pendingImage && t <= pendingExpires) {
        if (pendingConsumedUntil <= 0 || t <= pendingConsumedUntil) {
            img = pendingImage;
            if (markConsumed && pendingConsumedUntil <= 0)
                pendingConsumedUntil = t + 2.0;
        }
    } else if (pendingImage || pendingBuffer) {
        pendingImage = nil;
        if (pendingBuffer) { CFRelease(pendingBuffer); pendingBuffer = NULL; }
        pendingExpires = 0;
        pendingConsumedUntil = 0;
    }
    os_unfair_lock_unlock(&pendingLock);
    return img;
}

static CVPixelBufferRef copyActivePendingBuffer(BOOL markConsumed) {
    os_unfair_lock_lock(&pendingLock);
    double t = clockNow();
    CVPixelBufferRef pb = NULL;
    if (pendingBuffer && t <= pendingExpires && (pendingConsumedUntil <= 0 || t <= pendingConsumedUntil)) {
        pb = (CVPixelBufferRef)CFRetain(pendingBuffer);
        if (markConsumed && pendingConsumedUntil <= 0)
            pendingConsumedUntil = t + 2.0;
    }
    os_unfair_lock_unlock(&pendingLock);
    return pb;
}

static void armPendingMedia(UIImage *image, CVPixelBufferRef buffer) {
    os_unfair_lock_lock(&pendingLock);
    pendingImage = image;
    if (pendingBuffer) CFRelease(pendingBuffer);
    pendingBuffer = buffer ? (CVPixelBufferRef)CFRetain(buffer) : NULL;
    pendingExpires = image ? (clockNow() + 12.0) : 0;
    pendingConsumedUntil = 0;
    os_unfair_lock_unlock(&pendingLock);
}

static void clearPendingMedia(void) {
    armPendingMedia(nil, NULL);
}

static UIImage *normalizeImage(UIImage *source) {
    if (!source) return nil;
    if (source.imageOrientation == UIImageOrientationUp && source.CGImage) return source;
    CGSize size = source.size;
    if (size.width <= 0 || size.height <= 0) return source;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = source.scale > 0 ? source.scale : 1.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [source drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];
}

static UIImage *renderSquareCrop(UIImage *upright, RSQSRect crop, int targetPx) {
    if (!upright || !upright.CGImage || crop.size <= 0 || targetPx <= 0) return nil;
    CGImageRef cg = upright.CGImage;
    double pxW = (double)CGImageGetWidth(cg);
    double pxH = (double)CGImageGetHeight(cg);
    double sx = pxW / MAX(1.0, upright.size.width);
    double sy = pxH / MAX(1.0, upright.size.height);
    CGRect pixelRect = CGRectIntegral(CGRectMake(crop.x * sx, crop.y * sy, crop.size * sx, crop.size * sy));
    pixelRect = CGRectIntersection(pixelRect, CGRectMake(0, 0, pxW, pxH));
    if (CGRectIsEmpty(pixelRect)) return nil;
    CGImageRef sliced = CGImageCreateWithImageInRect(cg, pixelRect);
    if (!sliced) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, targetPx, targetPx, 8, (size_t)targetPx * 4, cs,
        kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) { CGImageRelease(sliced); return nil; }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextSetRGBFillColor(ctx, 0, 0, 0, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, targetPx, targetPx));
    CGContextDrawImage(ctx, CGRectMake(0, 0, targetPx, targetPx), sliced);
    CGImageRef scaled = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGImageRelease(sliced);
    if (!scaled) return nil;
    UIImage *result = [UIImage imageWithCGImage:scaled scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(scaled);
    return result;
}

static CVPixelBufferRef createPixelBufferFromImage(UIImage *image) {
    CGImageRef cg = image.CGImage;
    if (!cg) return NULL;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w == 0 || h == 0) return NULL;
    NSDictionary *attrs = @{
        (id)kCVPixelBufferCGImageCompatibilityKey: @YES,
        (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES,
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    };
    CVPixelBufferRef pb = NULL;
    if (CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA,
            (__bridge CFDictionaryRef)attrs, &pb) != kCVReturnSuccess || !pb)
        return NULL;
    CVPixelBufferLockBaseAddress(pb, 0);
    void *base = CVPixelBufferGetBaseAddress(pb);
    size_t bpr = CVPixelBufferGetBytesPerRow(pb);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(base, w, h, 8, bpr, cs,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cg);
        CGContextRelease(ctx);
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}

static UIBezierPath *quicksnapMaskPath(CGFloat side) {
    Class squoval = objc_getClass("MSGQuicksnapSquovalPath");
    if (squoval) {
        BOOL useSquircle = RKMatch(squoval, "useInstantsSquircleShapeEnabled", "B16@0:8") &&
            ((BOOL(*)(id, SEL))objc_msgSend)(squoval, sel_registerName("useInstantsSquircleShapeEnabled"));
        const char *selName = useSquircle ? "instantsSquirclePathMaskWithSize:" : "curvedSquarePathMaskWithSize:";
        if (class_getClassMethod(squoval, sel_registerName(selName))) {
            id path = ((id(*)(id, SEL, double))objc_msgSend)(squoval, sel_registerName(selName), (double)side);
            if ([path isKindOfClass:UIBezierPath.class]) return path;
        }
    }
    Class provider = objc_getClass("_TtC24MSGQuicksnapHelpersSwift28MSGQuicksnapSquircleProvider");
    if (provider && class_getClassMethod(provider, sel_registerName("squareImageMaskPathForSize:"))) {
        id path = ((id(*)(id, SEL, double))objc_msgSend)(provider, sel_registerName("squareImageMaskPathForSize:"), (double)side);
        if ([path isKindOfClass:UIBezierPath.class]) return path;
    }
    return [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:side * 0.24];
}

static int resolveTargetSize(UIViewController *creationVC) {
    int64_t serverSize = 0;
    Class gating = objc_getClass("_TtC18MSGQuicksnapGating18MSGQuicksnapGating");
    if (gating && class_getClassMethod(gating, sel_registerName("consumptionImageSizeWithMailbox:"))) {
        Ivar mbIvar = creationVC ? class_getInstanceVariable(object_getClass(creationVC), "mailbox") : NULL;
        id mailbox = nil;
        if (mbIvar) {
            ptrdiff_t off = ivar_getOffset(mbIvar);
            if (off >= 8 && off <= 0x40 && (off % sizeof(void *)) == 0) {
                void **slot = (void **)((uint8_t *)(__bridge void *)creationVC + off);
                mailbox = (__bridge id)(*slot);
            }
        }
        if (mailbox) {
            serverSize = ((int64_t(*)(id, SEL, id))objc_msgSend)(
                gating, sel_registerName("consumptionImageSizeWithMailbox:"), mailbox);
        }
    }
    return RSQuicksnapTargetSize(serverSize);
}

static void injectLastPixelBuffer(UIViewController *vc, CVPixelBufferRef pb) {
    if (!vc || !pb) return;
    Class cls = object_getClass(vc);
    Ivar iv = class_getInstanceVariable(cls, "lastPixelBuffer");
    if (!iv) return;
    ptrdiff_t off = ivar_getOffset(iv);
    if (off < 8 || off > 0x400 || (off % sizeof(void *)) != 0) return;
    // Confirm the slot is 8 bytes wide on this build before writing.
    Ivar nextA = class_getInstanceVariable(cls, "lastPixelBufferDevicePosition");
    Ivar nextB = class_getInstanceVariable(cls, "isCameraReady");
    ptrdiff_t nextOff = nextA ? ivar_getOffset(nextA) : (nextB ? ivar_getOffset(nextB) : 0);
    if (nextOff != off + (ptrdiff_t)sizeof(void *)) return;
    void **slot = (void **)((uint8_t *)(__bridge void *)vc + off);
    void *old = *slot;
    if (old && CFGetTypeID((CFTypeRef)old) == CVPixelBufferGetTypeID())
        CFRelease((CFTypeRef)old);
    *slot = (void *)CFRetain(pb);
}

static void disableSecureFieldsInView(UIView *view, int depth) {
    if (!view || depth > 4) return;
    if ([view isKindOfClass:UITextField.class]) {
        UITextField *tf = (UITextField *)view;
        if (tf.isSecureTextEntry) tf.secureTextEntry = NO;
    }
    for (UIView *sub in view.subviews) disableSecureFieldsInView(sub, depth + 1);
}

static BOOL qsProtectEnabled(id cls, SEL cmd, id mailbox) {
    if (RSOn(@"qsAllowScreenshot")) return NO;
    return oldProtectEnabled && ((BOOL(*)(id, SEL, id))oldProtectEnabled)(cls, cmd, mailbox);
}
static BOOL qsProtectForced(id cls, SEL cmd, id mailbox) {
    if (RSOn(@"qsAllowScreenshot")) return NO;
    return oldProtectForced && ((BOOL(*)(id, SEL, id))oldProtectForced)(cls, cmd, mailbox);
}
static BOOL qsIsProtected(id self, SEL cmd) {
    if (RSOn(@"qsAllowScreenshot")) return NO;
    return oldIsProtected && ((BOOL(*)(id, SEL))oldIsProtected)(self, cmd);
}
static void qsProtectedLayout(UIView *self, SEL cmd) {
    if (oldProtectedLayout) ((void(*)(id, SEL))oldProtectedLayout)(self, cmd);
    if (!RSOn(@"qsAllowScreenshot")) return;
    Ivar tfIvar = class_getInstanceVariable(object_getClass(self), "secureTextField");
    if (tfIvar) {
        ptrdiff_t off = ivar_getOffset(tfIvar);
        if (off >= 8 && off <= 0x100 && (off % sizeof(void *)) == 0) {
            void *raw = *(void **)((uint8_t *)(__bridge void *)self + off);
            id candidate = (__bridge id)raw;
            if ([candidate isKindOfClass:UITextField.class] && ((UITextField *)candidate).isSecureTextEntry)
                ((UITextField *)candidate).secureTextEntry = NO;
        }
    }
    disableSecureFieldsInView(self, 0);
}

static void qsOpticTakePhoto(id self, SEL cmd, void (^completion)(id result, NSError *error)) {
    if (!activePendingImage(NO) || !completion) {
        if (oldOpticTakePhoto) ((void(*)(id, SEL, id))oldOpticTakePhoto)(self, cmd, completion);
        return;
    }
    void (^wrapped)(id, NSError *) = ^(id result, NSError *error) {
        if (result) {
            activePendingImage(YES);
            completion(result, nil);
        } else {
            completion(nil, error);
        }
    };
    if (oldOpticTakePhoto) ((void(*)(id, SEL, id))oldOpticTakePhoto)(self, cmd, wrapped);
}
static void qsWrapperTakePhoto(id self, SEL cmd, void (^completion)(id result, NSError *error)) {
    if (!activePendingImage(NO) || !completion) {
        if (oldWrapperTakePhoto) ((void(*)(id, SEL, id))oldWrapperTakePhoto)(self, cmd, completion);
        return;
    }
    void (^wrapped)(id, NSError *) = ^(id result, NSError *error) {
        if (result) {
            activePendingImage(YES);
            completion(result, nil);
        } else {
            completion(nil, error);
        }
    };
    if (oldWrapperTakePhoto) ((void(*)(id, SEL, id))oldWrapperTakePhoto)(self, cmd, wrapped);
}
static void qsOpticNextFrame(id self, SEL cmd, NSString *deviceID, void (^completion)(id sample)) {
    CVPixelBufferRef pb = copyActivePendingBuffer(YES);
    Class sampleCls = objc_getClass("_TtC14MSGCameraOptic20IGCameraSampleBuffer");
    if (pb && completion && sampleCls &&
        class_getInstanceMethod(sampleCls, sel_registerName("initWithImageBuffer:"))) {
        id sample = ((id(*)(id, SEL, CVPixelBufferRef))objc_msgSend)(
            [sampleCls alloc], sel_registerName("initWithImageBuffer:"), pb);
        CFRelease(pb);
        if (sample) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(sample); });
            return;
        }
    }
    if (pb) CFRelease(pb);
    if (oldOpticNextFrame) ((void(*)(id, SEL, id, id))oldOpticNextFrame)(self, cmd, deviceID, completion);
}
static void qsWrapperNextFrame(id self, SEL cmd, id deviceID, void (^completion)(id sample)) {
    CVPixelBufferRef pb = copyActivePendingBuffer(YES);
    Class sampleCls = objc_getClass("_TtC14MSGCameraOptic20IGCameraSampleBuffer");
    if (pb && completion && sampleCls &&
        class_getInstanceMethod(sampleCls, sel_registerName("initWithImageBuffer:"))) {
        id sample = ((id(*)(id, SEL, CVPixelBufferRef))objc_msgSend)(
            [sampleCls alloc], sel_registerName("initWithImageBuffer:"), pb);
        CFRelease(pb);
        if (sample) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(sample); });
            return;
        }
    }
    if (pb) CFRelease(pb);
    if (oldWrapperNextFrame) ((void(*)(id, SEL, id, id))oldWrapperNextFrame)(self, cmd, deviceID, completion);
}
static id qsPhotoResultImage(id self, SEL cmd) {
    UIImage *img = activePendingImage(YES);
    if (img) return img;
    return oldPhotoResultImage ? ((id(*)(id, SEL))oldPhotoResultImage)(self, cmd) : nil;
}
static id qsSampleBufferImage(id self, SEL cmd) {
    UIImage *img = activePendingImage(YES);
    if (img) return img;
    return oldSampleBufferImage ? ((id(*)(id, SEL))oldSampleBufferImage)(self, cmd) : nil;
}

@interface RSQuicksnapCropViewController : UIViewController <UIScrollViewDelegate>
@property(nonatomic,strong) UIImage *sourceImage;
@property(nonatomic) int targetSize;
@property(nonatomic,copy) void (^onUseImage)(UIImage *cropped);
@property(nonatomic,strong) UIScrollView *scrollView;
@property(nonatomic,strong) UIImageView *imageView;
@property(nonatomic,strong) CAShapeLayer *dimMask;
@property(nonatomic,strong) CAShapeLayer *outlineLayer;
@property(nonatomic) CGFloat frameSide;
@end
@implementation RSQuicksnapCropViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.scrollView = [UIScrollView new];
    self.scrollView.delegate = self;
    self.scrollView.showsHorizontalScrollIndicator = NO;
    self.scrollView.showsVerticalScrollIndicator = NO;
    self.scrollView.bouncesZoom = YES;
    self.scrollView.alwaysBounceHorizontal = YES;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.view addSubview:self.scrollView];
    self.imageView = [[UIImageView alloc] initWithImage:self.sourceImage];
    self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [self.scrollView addSubview:self.imageView];

    UIView *overlay = [UIView new];
    overlay.userInteractionEnabled = NO;
    overlay.tag = 9001;
    [self.view addSubview:overlay];
    self.dimMask = [CAShapeLayer layer];
    self.dimMask.fillRule = kCAFillRuleEvenOdd;
    self.dimMask.fillColor = [UIColor colorWithWhite:0 alpha:0.62].CGColor;
    [overlay.layer addSublayer:self.dimMask];
    self.outlineLayer = [CAShapeLayer layer];
    self.outlineLayer.fillColor = UIColor.clearColor.CGColor;
    self.outlineLayer.strokeColor = [UIColor colorWithWhite:1 alpha:0.75].CGColor;
    self.outlineLayer.lineWidth = 1.5;
    [overlay.layer addSublayer:self.outlineLayer];

    UILabel *hint = [UILabel new];
    hint.text = @"Căn khung Quicksnap (1:1)";
    hint.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    hint.textColor = UIColor.whiteColor;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:hint];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    [cancel setTitle:@"Hủy" forState:UIControlStateNormal];
    [cancel setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    cancel.translatesAutoresizingMaskIntoConstraints = NO;
    [cancel addTarget:self action:@selector(cancelTap) forControlEvents:UIControlEventTouchUpInside];

    UIButtonConfiguration *useCfg = [UIButtonConfiguration filledButtonConfiguration];
    useCfg.title = @"Dùng ảnh";
    useCfg.baseBackgroundColor = [UIColor colorWithRed:.094 green:.467 blue:.949 alpha:1];
    useCfg.baseForegroundColor = UIColor.whiteColor;
    useCfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    useCfg.contentInsets = NSDirectionalEdgeInsetsMake(10, 22, 10, 22);
    useCfg.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *incoming) {
        NSMutableDictionary *d = [incoming mutableCopy];
        d[NSFontAttributeName] = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        return d;
    };
    UIButton *use = [UIButton buttonWithConfiguration:useCfg primaryAction:nil];
    use.translatesAutoresizingMaskIntoConstraints = NO;
    [use addTarget:self action:@selector(useTap) forControlEvents:UIControlEventTouchUpInside];

    [self.view addSubview:cancel];
    [self.view addSubview:use];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [hint.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        [hint.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [cancel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:22],
        [cancel.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-20],
        [use.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-22],
        [use.centerYAnchor constraintEqualToAnchor:cancel.centerYAnchor]]];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.frameSide > 0) return;
    CGSize bounds = self.view.bounds.size;
    CGFloat side = floor(MIN(bounds.width - 36.0, bounds.height - 220.0));
    side = MAX(180.0, side);
    self.frameSide = side;
    CGRect box = CGRectMake(floor((bounds.width - side) * 0.5), floor((bounds.height - side) * 0.5), side, side);
    self.scrollView.frame = box;
    self.scrollView.clipsToBounds = NO;
    CGSize imgSz = self.sourceImage.size;
    RSQSRect sq = RSQuicksnapSquareRect(imgSz.width, imgSz.height);
    CGFloat minScale = side / MAX(1.0, sq.size);
    self.imageView.frame = CGRectMake(0, 0, imgSz.width, imgSz.height);
    self.scrollView.contentSize = imgSz;
    self.scrollView.minimumZoomScale = minScale;
    self.scrollView.maximumZoomScale = minScale * 5.0;
    self.scrollView.zoomScale = minScale;
    CGFloat cx = (imgSz.width * minScale - side) * 0.5;
    CGFloat cy = (imgSz.height * minScale - side) * 0.5;
    self.scrollView.contentOffset = CGPointMake(MAX(0, cx), MAX(0, cy));

    UIView *overlay = [self.view viewWithTag:9001];
    overlay.frame = self.view.bounds;
    UIBezierPath *outer = [UIBezierPath bezierPathWithRect:self.view.bounds];
    UIBezierPath *hole = quicksnapMaskPath(side);
    [hole applyTransform:CGAffineTransformMakeTranslation(box.origin.x, box.origin.y)];
    [outer appendPath:hole];
    self.dimMask.path = outer.CGPath;
    self.outlineLayer.path = hole.CGPath;
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return self.imageView; }
- (void)cancelTap { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)useTap {
    CGSize imgSz = self.sourceImage.size;
    CGFloat zoom = MAX(0.001, self.scrollView.zoomScale);
    CGPoint offset = self.scrollView.contentOffset;
    double rawSide = self.frameSide / zoom;
    double baseSide = MIN(imgSz.width, imgSz.height);
    double relZoom = baseSide / MAX(1.0, rawSide);
    double slackX = MAX(0.0, imgSz.width - (baseSide / MAX(1.0, relZoom)));
    double slackY = MAX(0.0, imgSz.height - (baseSide / MAX(1.0, relZoom)));
    double ox = slackX > 0.001 ? ((offset.x / zoom) - slackX * 0.5) / (slackX * 0.5) : 0.0;
    double oy = slackY > 0.001 ? ((offset.y / zoom) - slackY * 0.5) / (slackY * 0.5) : 0.0;
    RSQSRect crop = RSQuicksnapCropRect(imgSz.width, imgSz.height, relZoom, ox, oy);
    UIImage *src = self.sourceImage;
    int px = self.targetSize > 0 ? self.targetSize : RSQuicksnapTargetSize(0);
    void (^callback)(UIImage *) = self.onUseImage;
    [self dismissViewControllerAnimated:YES completion:^{
        if (callback) {
            UIImage *out = renderSquareCrop(src, crop, px);
            callback(out);
        }
    }];
}
@end

@interface RSQuicksnapPickerBridge : NSObject <PHPickerViewControllerDelegate>
@property(nonatomic,weak) UIViewController *creationVC;
@end
@implementation RSQuicksnapPickerBridge
- (void)openPicker:(UIButton *)sender {
    UIViewController *vc = self.creationVC;
    if (!vc || !vc.viewIfLoaded.window || vc.presentedViewController) return;
    PHPickerConfiguration *cfg = [PHPickerConfiguration new];
    cfg.selectionLimit = 1;
    cfg.filter = PHPickerFilter.imagesFilter;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    picker.delegate = self;
    [vc presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    __weak UIViewController *weakVC = self.creationVC;
    PHPickerResult *first = results.firstObject;
    [picker dismissViewControllerAnimated:YES completion:^{
        UIViewController *vc = weakVC;
        if (!first || !vc) return;
        NSItemProvider *provider = first.itemProvider;
        if (![provider canLoadObjectOfClass:UIImage.class]) {
            RSNotice(@"Không đọc được định dạng ảnh này.");
            return;
        }
        [provider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIImage *raw = [obj isKindOfClass:UIImage.class] ? (UIImage *)obj : nil;
                UIImage *upright = normalizeImage(raw);
                if (!upright || !weakVC) {
                    RSNotice(@"Không mở được ảnh đã chọn.");
                    return;
                }
                RSQuicksnapCropViewController *cropVC = [RSQuicksnapCropViewController new];
                cropVC.sourceImage = upright;
                cropVC.targetSize = resolveTargetSize(weakVC);
                cropVC.modalPresentationStyle = UIModalPresentationFullScreen;
                cropVC.onUseImage = ^(UIImage *cropped) {
                    UIViewController *host = weakVC;
                    if (!cropped || !host) {
                        RSNotice(@"Cắt ảnh Quicksnap thất bại.");
                        return;
                    }
                    CVPixelBufferRef pb = createPixelBufferFromImage(cropped);
                    if (!pb) {
                        RSNotice(@"Không tạo được bộ đệm ảnh Quicksnap.");
                        return;
                    }
                    armPendingMedia(cropped, pb);
                    injectLastPixelBuffer(host, pb);
                    CFRelease(pb);
                    if (RKMatch(host, "handleUpdatedLayoutCaptureButtonTap", "v16@0:8")) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                            ((void(*)(id, SEL))objc_msgSend)(host, sel_registerName("handleUpdatedLayoutCaptureButtonTap"));
                        });
                    } else {
                        clearPendingMedia();
                        RSNotice(@"Phiên bản Facebook này chưa hỗ trợ kích hoạt chụp tự động.");
                    }
                };
                [weakVC presentViewController:cropVC animated:YES completion:nil];
            });
        }];
    }];
}
@end

static void syncGalleryButton(UIViewController *vc) {
    UIView *view = vc.viewIfLoaded;
    if (!view) return;
    UIButton *existing = objc_getAssociatedObject(vc, &qsButtonKey);
    if (!RSOn(@"qsGallery")) {
        [existing removeFromSuperview];
        objc_setAssociatedObject(vc, &qsButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (existing) {
        [view bringSubviewToFront:existing];
        return;
    }
    RSQuicksnapPickerBridge *bridge = [RSQuicksnapPickerBridge new];
    bridge.creationVC = vc;
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
    [btn setImage:[UIImage systemImageNamed:@"photo.on.rectangle" withConfiguration:cfg] forState:UIControlStateNormal];
    btn.tintColor = UIColor.whiteColor;
    btn.backgroundColor = [UIColor colorWithWhite:0 alpha:0.48];
    btn.layer.cornerRadius = 21;
    btn.accessibilityLabel = @"Tải ảnh từ thư viện lên Quicksnap";
    objc_setAssociatedObject(btn, &qsButtonKey, bridge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [btn addTarget:bridge action:@selector(openPicker:) forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:btn];
    UILayoutGuide *safe = view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [btn.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [btn.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-36],
        [btn.widthAnchor constraintEqualToConstant:42],
        [btn.heightAnchor constraintEqualToConstant:42]]];
    objc_setAssociatedObject(vc, &qsButtonKey, btn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void qsCreationAppear(UIViewController *vc, SEL cmd, BOOL animated) {
    if (oldCreationAppear) ((void(*)(id, SEL, BOOL))oldCreationAppear)(vc, cmd, animated);
    syncGalleryButton(vc);
}
static void qsCreationLayout(UIViewController *vc, SEL cmd) {
    if (oldCreationLayout) ((void(*)(id, SEL))oldCreationLayout)(vc, cmd);
    UIButton *btn = objc_getAssociatedObject(vc, &qsButtonKey);
    if (btn && vc.viewIfLoaded) [vc.viewIfLoaded bringSubviewToFront:btn];
}

static void installQuicksnapHooksIfNeeded(void) {
    if (atomic_load(&qsHooksInstalled)) return;
    Class gating = objc_getClass("_TtC18MSGQuicksnapGating18MSGQuicksnapGating");
    if (!gating) {
        atomic_store(&qsLoadQueued, false);
        return;
    }
    atomic_store(&qsHooksInstalled, true);
    Class gatingMeta = object_getClass(gating);
    RKReplace(gatingMeta, "isScreenCaptureProtectionEnabledWithMailbox:", "B24@0:8@16",
        (IMP)qsProtectEnabled, &oldProtectEnabled);
    RKReplace(gatingMeta, "isScreenCaptureProtectionForcedForInternalBuildsWithMailbox:", "B24@0:8@16",
        (IMP)qsProtectForced, &oldProtectForced);
    Class protectedView = objc_getClass("_TtC35MSGQuicksnapScreenCaptureProtection38MSGQuicksnapScreenCaptureProtectedView");
    RKReplace(protectedView, "isProtectionActive", "B16@0:8", (IMP)qsIsProtected, &oldIsProtected);
    RKReplace(protectedView, "layoutSubviews", "v16@0:8", (IMP)qsProtectedLayout, &oldProtectedLayout);

    Class creationVC = objc_getClass("_TtC28MSGQuicksnapCreationKitSwift39MSGQuicksnapCreationViewControllerSwift");
    RKReplace(creationVC, "viewDidAppear:", "v20@0:8B16", (IMP)qsCreationAppear, &oldCreationAppear);
    RKReplace(creationVC, "viewDidLayoutSubviews", "v16@0:8", (IMP)qsCreationLayout, &oldCreationLayout);

    Class optic = objc_getClass("_TtC14MSGCameraOptic14MSGCameraOptic");
    RKReplace(optic, "takePhotoOpticOptimizedWithCompletionHandler:",
        "v24@0:8@?<v@?@\"_TtC14MSGCameraOptic19MSGOpticPhotoResult\"@\"NSError\">16",
        (IMP)qsOpticTakePhoto, &oldOpticTakePhoto);
    RKReplace(optic, "requestNextFrameForDeviceID:completionHandler:",
        "v32@0:8@\"NSString\"16@?<v@?@\"_TtC14MSGCameraOptic20IGCameraSampleBuffer\">24",
        (IMP)qsOpticNextFrame, &oldOpticNextFrame);

    Class wrapper = objc_getClass("_TtC14MSGCameraOptic27MSGCameraOpticPluginWrapper");
    RKReplace(wrapper, "takePhotoOpticOptimizedWithCompletionHandler:", "v24@0:8@?16",
        (IMP)qsWrapperTakePhoto, &oldWrapperTakePhoto);
    RKReplace(wrapper, "requestNextFrameForDeviceID:completionHandler:", "v32@0:8@16@?24",
        (IMP)qsWrapperNextFrame, &oldWrapperNextFrame);

    Class photoResult = objc_getClass("_TtC14MSGCameraOptic19MSGOpticPhotoResult");
    RKReplace(photoResult, "image", "@16@0:8", (IMP)qsPhotoResultImage, &oldPhotoResultImage);
    Class sampleBuf = objc_getClass("_TtC14MSGCameraOptic20IGCameraSampleBuffer");
    RKReplace(sampleBuf, "image", "@16@0:8", (IMP)qsSampleBufferImage, &oldSampleBufferImage);
}

static void onImageAdded(const struct mach_header *mh, intptr_t slide) {
    if (atomic_load(&qsHooksInstalled)) return;
    Dl_info info;
    if (dladdr(mh, &info) && info.dli_fname && strstr(info.dli_fname, "FBCameraFramework")) {
        if (!atomic_exchange(&qsLoadQueued, true)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                installQuicksnapHooksIfNeeded();
            });
        }
    }
}

void RSInstallQuicksnap(void) {
    if (objc_getClass("_TtC18MSGQuicksnapGating18MSGQuicksnapGating")) {
        installQuicksnapHooksIfNeeded();
        return;
    }
    if (!dyldRegistered) {
        dyldRegistered = YES;
        _dyld_register_func_for_add_image(onImageAdded);
    }
}
