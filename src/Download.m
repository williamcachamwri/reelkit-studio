// ReelKit Studio 579.0.0: explicit save of visible media. No private session access.
#import "Studio.h"
#import "DownloadPolicy.h"
#import <objc/message.h>
#import <AVFoundation/AVFoundation.h>

static IMP storyShown,storyGone,containerLayout;
static char playbackKey,storyButtonKey,gestureKey;
static id getObject(id obj,const char *name) {
    return RKMatch(obj,name,"@16@0:8")?((id(*)(id,SEL))objc_msgSend)(obj,sel_registerName(name)):nil;
}
static BOOL getFlag(id obj,const char *name) {
    return RKMatch(obj,name,"B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(obj,sel_registerName(name));
}
static UIViewController *presenter(UIWindow *w) {
    UIViewController *p=w.rootViewController;
    while (p.presentedViewController && !p.presentedViewController.isBeingDismissed) p=p.presentedViewController;
    return p.viewIfLoaded.window==w && !p.isBeingDismissed && ![p isKindOfClass:UIAlertController.class] ? p:nil;
}
static void anchor(UIViewController *sheet,UIView *view) {
    sheet.popoverPresentationController.sourceView=view;
    sheet.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(view.bounds),CGRectGetMidY(view.bounds),1,1);
    sheet.popoverPresentationController.permittedArrowDirections=0;
}

// The temporary file exists only for the system activity sheet. No writes to Photos
// until the user has chosen where to save the item.
@interface RS579Transfer : NSObject<NSURLSessionDownloadDelegate>
@property(nonatomic,weak) UIWindow *host;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) UIButton *status;
@property(nonatomic,strong) NSURL *file;
@property(nonatomic,copy) NSString *failure;
@property(nonatomic) BOOL cancelled;
@end

static RS579Transfer *running;
static const int64_t maxBytes=512LL*1024*1024;
@implementation RS579Transfer
- (void)cancel {
    self.cancelled=YES;
    [self.status removeFromSuperview]; [self.session invalidateAndCancel];
}
- (void)begin:(NSURL *)url inWindow:(UIWindow *)host {
    if (running || !host || !RSFileURL(url)) return;
    running=self; self.host=host;
    UIButton *b=[UIButton buttonWithType:UIButtonTypeCustom];
    self.status=b;
    b.backgroundColor=[UIColor colorWithWhite:.10 alpha:.92]; b.layer.cornerRadius=18;
    b.titleLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [b setTitle:@"Đang tải…   •   Hủy" forState:UIControlStateNormal];
    [b addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];
    b.translatesAutoresizingMaskIntoConstraints=NO;
    [host addSubview:b];
    [NSLayoutConstraint activateConstraints:@[
        [b.centerXAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.centerXAnchor],
        [b.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor constant:10],
        [b.widthAnchor constraintEqualToConstant:196],[b.heightAnchor constraintEqualToConstant:42]]];
    NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.HTTPShouldSetCookies=NO; cfg.HTTPCookieStorage=nil;cfg.URLCredentialStorage=nil;cfg.URLCache=nil;
    cfg.timeoutIntervalForResource=300;
    self.session=[NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:NSOperationQueue.mainQueue];
    [[self.session downloadTaskWithURL:url] resume];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completion {
    completion(RSFileURL(request.URL) ? request : nil);
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t
 didWriteData:(int64_t)n totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)length {
    if (length>maxBytes || total>maxBytes) { self.failure=@"Tệp vượt quá 512 MB."; [t cancel];return; }
    if (!self.host) {[self cancel];return;}
    NSString *text=length>0?[NSString stringWithFormat:@"Đang tải %lld%%   •   Hủy",100*total/length]:
        [NSString stringWithFormat:@"%.1f MB   •   Hủy",total/(1024.*1024.)];
    [self.status setTitle:text forState:UIControlStateNormal];
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t
 didFinishDownloadingToURL:(NSURL *)temp {
    NSHTTPURLResponse *r=(NSHTTPURLResponse *)t.response;
    if (self.cancelled || self.failure || ![r isKindOfClass:NSHTTPURLResponse.class] ||
        r.statusCode!=200 || !RSFileURL(r.URL)) return;
    NSNumber *bytes=nil;[temp getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
    if (!bytes || bytes.longLongValue>maxBytes) return;
    NSFileHandle *handle=[NSFileHandle fileHandleForReadingFromURL:temp error:nil];
    NSData *prefix=[handle readDataUpToLength:32 error:nil];[handle closeAndReturnError:nil];
    NSString *extension=RSFileType(prefix);if (!extension) return;
    NSString *name=[NSString stringWithFormat:@"ReelKit-%@.%@",NSUUID.UUID.UUIDString,extension];
    NSURL *file=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    if ([NSFileManager.defaultManager moveItemAtURL:temp toURL:file error:nil]) self.file=file;
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)error {
    [s finishTasksAndInvalidate]; self.session=nil;
    [self.status removeFromSuperview]; running=nil;
    NSURL *file=self.file;
    UIViewController *vc=presenter(self.host);
    if (error || !file || self.cancelled || !vc || self.host.windowScene.activationState!=UISceneActivationStateForegroundActive) {
        if (file) [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        if (!self.cancelled) RSNotice(self.failure?:@"Không thể lưu tệp. Hãy mở lại video hoặc thử chất lượng khác.");
        return;
    }
    UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    anchor(sheet,vc.view);
    sheet.completionWithItemsHandler=^(UIActivityType type,BOOL completed,NSArray *items,NSError *err){
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        if (err) RSNotice(@"Không lưu được tệp.");
    };
    [vc presentViewController:sheet animated:YES completion:nil];
}
@end

// Media references are weak. Re-read the active item at the moment of the tap.
@interface RS579MediaRef:NSObject
@property(nonatomic,weak) id playback;
@end
@implementation RS579MediaRef
@end
void RSRememberMedia(UIViewController *vc,id playback) {
    if (!vc || ![NSThread isMainThread]) return;
    RS579MediaRef *r=objc_getAssociatedObject(vc,&playbackKey);
    if (!r) {
        r=[RS579MediaRef new];
        objc_setAssociatedObject(vc,&playbackKey,r,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    r.playback=playback;
}
static BOOL visible(UIView *view, UIView *root) {
    if (!view.window || view.window!=root.window || ![view isDescendantOfView:root]) return NO;
    for (UIView *v=view;v;v=v.superview) if (v.hidden || v.alpha<.05) return NO;
    CGRect f=[view convertRect:view.bounds toView:root];
    CGRect overlap=CGRectIntersection(f,root.bounds);
    return !CGRectIsEmpty(overlap) && overlap.size.width>=96 && overlap.size.height>=64;
}
static id visiblePlayback(UIView *v,UIView *root, int *remaining) {
    if (--*remaining<0 || v.hidden || v.alpha<.05) return nil;
    if ([v isKindOfClass:objc_getClass("FBVideoPlaybackContainerView")] && visible(v,root)) {
        id p=getObject(v,"delegate");
        if (getFlag(p,"isPlaying") && getObject(p,"currentVideoPlaybackItem")) return p;
    }
    for (UIView *sub in v.subviews.reverseObjectEnumerator) {
        id found=visiblePlayback(sub,root,remaining);
        if (found || *remaining<=0) return found;
    }
    return nil;
}
static void choose(UIViewController *vc,id p,NSURL *image) {
    if (!RSOn(@"downloads")) {RSNotice(@"Bật chức năng tải trong ReelKit.");return;}
    if (running) {RSNotice(@"Có một lượt tải đang chạy.");return;}
    UIWindow *host=vc.viewIfLoaded.window;
    UIViewController *parent=presenter(host);
    if (!host || !parent) return;
    NSMutableArray<NSURL *> *urls=[NSMutableArray array];
    NSMutableArray<NSString *> *labels=[NSMutableArray array];
    void (^add)(NSString *,id)=^(NSString *label,id raw) {
        NSURL *url=RSFileURL(raw);
        if (url && ![urls containsObject:url]) { [urls addObject:url];[labels addObject:label]; }
    };
    if (image) add(@"Ảnh trong Tin",image);
    else if (p && !getFlag(p,"playbackRestricted")) {
        id item=getObject(p,"currentVideoPlaybackItem");
        add(@"Video HD",getObject(item,"HDPlaybackURL"));
        add(@"Video SD",getObject(item,"SDPlaybackURL"));
        if (!urls.count) {
            add(@"Video đang phát",getObject(p,"playableURL"));
            AVPlayerLayer *layer=getObject(p,"playerLayer");
            if (!urls.count && [layer isKindOfClass:AVPlayerLayer.class]) {
                AVAsset *asset=layer.player.currentItem.asset;
                if ([asset isKindOfClass:AVURLAsset.class] && !asset.hasProtectedContent)
                    add(@"Video đang phát",[(AVURLAsset *)asset URL]);
            }
        }
    }
    if (!urls.count) {RSNotice(@"Không có tệp trực tiếp cho nội dung này.");return;}
    if (RSOn(@"quickHD")) {
        [[RS579Transfer new] begin:urls.firstObject inWindow:host];
        return;
    }
    UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"Tải về"
        message:@"Chọn tệp rồi lưu vào Ảnh hoặc Tệp. Chỉ lưu nội dung bạn có quyền sử dụng."
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSUInteger i=0;i<urls.count;i++) {
        [sheet addAction:[UIAlertAction actionWithTitle:labels[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [[RS579Transfer new] begin:urls[i] inWindow:host];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    anchor(sheet,parent.view); [parent presentViewController:sheet animated:YES completion:nil];
}
static UIImage *largestVisibleImage(UIView *v,UIView *root,int *remaining,CGFloat *bestArea) {
    if (--*remaining<0 || v.hidden || v.alpha<.05) return nil;
    UIImage *best=nil;
    if ([v isKindOfClass:UIImageView.class] && visible(v,root)) {
        UIImageView *iv=(UIImageView *)v;
        CGRect f=[v convertRect:v.bounds toView:root];
        CGFloat area=f.size.width*f.size.height;
        if (iv.image && f.size.width>=200 && f.size.height>=260 && area>*bestArea) {
            *bestArea=area;
            best=iv.image;
        }
    }
    for (UIView *sub in v.subviews.reverseObjectEnumerator) {
        UIImage *cand=largestVisibleImage(sub,root,remaining,bestArea);
        if (cand) best=cand;
        if (*remaining<=0) break;
    }
    return best;
}
static void shareImage(UIViewController *vc,UIImage *image) {
    if (!RSOn(@"downloads")) {RSNotice(@"Bật chức năng tải trong ReelKit.");return;}
    UIWindow *host=vc.viewIfLoaded.window;
    UIViewController *parent=presenter(host);
    if (!host || !parent || !image) return;
    NSData *data=UIImageJPEGRepresentation(image,0.95);
    if (!data.length) {RSNotice(@"Không thể xuất ảnh.");return;}
    NSString *name=[NSString stringWithFormat:@"ReelKit-%@.jpg",NSUUID.UUID.UUIDString];
    NSURL *file=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    if (![data writeToURL:file atomically:YES]) {RSNotice(@"Không lưu được tệp tạm.");return;}
    UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    anchor(sheet,parent.view);
    sheet.completionWithItemsHandler=^(UIActivityType type,BOOL completed,NSArray *items,NSError *err){
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        if (err) RSNotice(@"Không lưu được ảnh.");
    };
    [parent presentViewController:sheet animated:YES completion:nil];
}
void RSDownloadCurrent(UIViewController *vc) {
    if (!vc.viewIfLoaded.window) return;
    RS579MediaRef *ref=objc_getAssociatedObject(vc,&playbackKey);
    id p=ref.playback;
    UIView *v=getObject(p,"videoView");
    if ([v isKindOfClass:UIView.class] && !visible(v,vc.view)) p=nil;
    if (!p) {int limit=1200; p=visiblePlayback(vc.view,vc.view,&limit);}
    if (!p && [vc isKindOfClass:objc_getClass("FBSnacksViewerViewController")]) {
        int limit=1200; CGFloat area=0;
        UIImage *img=largestVisibleImage(vc.view,vc.view,&limit,&area);
        if (img) { shareImage(vc,img); return; }
    }
    choose(vc,p,nil);
}

static UIViewController *owningController(UIView *view) {
    UIResponder *r=view.nextResponder;
    while (r) {
        if ([r isKindOfClass:UIViewController.class]) return (UIViewController *)r;
        r=r.nextResponder;
    }
    return view.window.rootViewController;
}
@interface RS579DownloadTarget:NSObject
+ (void)storyTapped:(UIButton *)sender;
+ (void)videoHeld:(UILongPressGestureRecognizer *)gesture;
@end
@implementation RS579DownloadTarget
+ (void)storyTapped:(UIButton *)sender {
    UIViewController *vc=owningController(sender);
    if (vc) RSDownloadCurrent(vc);
}
+ (void)videoHeld:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state!=UIGestureRecognizerStateBegan || !RSOn(@"downloads")) return;
    UIView *v=gesture.view;
    if (!v.window) return;
    id p=getObject(v,"delegate");
    UIViewController *vc=owningController(v);
    if (vc && p && [p isKindOfClass:objc_getClass("FBVideoPlaybackController")]) choose(vc,p,nil);
    else if (vc) RSDownloadCurrent(vc);
}
@end
static void onStoryAppear(UIViewController *vc,SEL cmd,BOOL animated) {
    ((void(*)(id,SEL,BOOL))storyShown)(vc,cmd,animated);
    UIView *view=vc.viewIfLoaded;
    if (!view || !RSOn(@"downloads") || objc_getAssociatedObject(vc,&storyButtonKey)) return;
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.translatesAutoresizingMaskIntoConstraints=NO;
    [b setImage:[UIImage systemImageNamed:@"arrow.down.to.line"] forState:UIControlStateNormal];
    b.tintColor=UIColor.whiteColor;
    b.backgroundColor=[UIColor colorWithWhite:0 alpha:.55];
    b.layer.cornerRadius=20;
    b.accessibilityLabel=@"Tải Tin";
    [b addTarget:RS579DownloadTarget.class action:@selector(storyTapped:) forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:b];
    UILayoutGuide *safe=view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [b.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [b.topAnchor constraintEqualToAnchor:safe.topAnchor constant:62],
        [b.widthAnchor constraintEqualToConstant:40],
        [b.heightAnchor constraintEqualToConstant:40]]];
    objc_setAssociatedObject(vc,&storyButtonKey,b,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void onStoryDisappear(UIViewController *vc,SEL cmd,BOOL animated) {
    [objc_getAssociatedObject(vc,&storyButtonKey) removeFromSuperview];
    objc_setAssociatedObject(vc,&storyButtonKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void(*)(id,SEL,BOOL))storyGone)(vc,cmd,animated);
}
static void onContainerLayout(UIView *view,SEL cmd) {
    ((void(*)(id,SEL))containerLayout)(view,cmd);
    if (!objc_getAssociatedObject(view,&gestureKey)) {
        UILongPressGestureRecognizer *g=[[UILongPressGestureRecognizer alloc]
            initWithTarget:RS579DownloadTarget.class action:@selector(videoHeld:)];
        g.numberOfTouchesRequired=2;
        g.minimumPressDuration=.65;
        g.cancelsTouchesInView=NO;
        [view addGestureRecognizer:g];
        objc_setAssociatedObject(view,&gestureKey,g,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
void RSInstallDownloads(void) {
    Class story=objc_getClass("FBSnacksViewerViewController");
    RKReplace(story,"viewDidAppear:","v20@0:8B16",(IMP)onStoryAppear,&storyShown);
    RKReplace(story,"viewDidDisappear:","v20@0:8B16",(IMP)onStoryDisappear,&storyGone);
    Class container=objc_getClass("FBVideoPlaybackContainerView");
    RKReplace(container,"layoutSubviews","v16@0:8",(IMP)onContainerLayout,&containerLayout);
}
