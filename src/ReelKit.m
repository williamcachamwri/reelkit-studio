#import "Studio.h"
#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>

void RKInstallMini(Class player);
void RKInstallRefresh(void);
void RKMiniAppear(UIViewController *vc);
void RKMiniWillDisappear(UIViewController *vc);
void RKMiniDisappear(UIViewController *vc);
static NSString *const preferences=@"ReelKit579.filters";
static char buttonKey,dlButtonKey,cfgButtonKey,splitButtonKey;
static IMP appear,willDisappearIMP,disappear;
static BOOL yesValue(id obj, SEL cmd) { return YES; }
static BOOL noValue(id obj, SEL cmd) { return NO; }
static BOOL renderFix(id obj,SEL cmd,id provider,id admin) { return YES; }
static BOOL flag(id obj,const char *name) {
    return RKMatch(obj,name,"B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(obj,sel_registerName(name));
}
static id readObject(id obj,const char *name) {
    if (!RKMatch(obj,name,"@16@0:8")) return nil;
    return ((id(*)(id,SEL))objc_msgSend)(obj,sel_registerName(name));
}
static id manager(void) {
    return readObject(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),"shared");
}
static void notifyUser(UIView *view, NSString *message) {
    UIView *host=view.window ?: view;
    if (!host) return;
    UILabel *l=[UILabel new];
    l.text=message; l.numberOfLines=0; l.textColor=UIColor.whiteColor; l.textAlignment=NSTextAlignmentCenter;
    l.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    l.backgroundColor=[UIColor colorWithWhite:0 alpha:0.88]; l.layer.cornerRadius=12; l.clipsToBounds=YES;
    CGFloat w=MIN(320,host.bounds.size.width-32);
    CGFloat h=[l sizeThatFits:CGSizeMake(w-20,CGFLOAT_MAX)].height+24;
    l.frame=CGRectMake((host.bounds.size.width-w)*.5,host.safeAreaInsets.top+120,w,h);
    [host addSubview:l]; UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
    [UIView animateWithDuration:0.25 delay:2.4 options:0 animations:^{l.alpha=0;} completion:^(BOOL done){[l removeFromSuperview];}];
}
@interface RKFallbackPiP : NSObject <AVPictureInPictureControllerDelegate>
@property(nonatomic,strong) UIView *hostView;
@property(nonatomic,strong) AVPlayer *player;
@property(nonatomic,strong) AVPlayerLayer *layer;
@property(nonatomic,strong) AVPictureInPictureController *pip;
@property(nonatomic,strong) NSTimer *poll;
@property(nonatomic,copy) NSArray<NSURL *> *urls;
@property(nonatomic,copy) NSString *clip;
@property(nonatomic,weak) id fbPlayer;
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic) NSUInteger urlIndex;
@property(nonatomic) double startTime,startedAt;
@property(nonatomic) BOOL active,starting,seeking,restoringUI;
+ (instancetype)shared;
- (BOOL)startInWindow:(UIWindow *)window urls:(NSArray<NSURL *> *)urls clip:(NSString *)clip time:(double)seconds fbPlayer:(id)fbPlayer;
- (void)stop;
@end
@implementation RKFallbackPiP
+ (instancetype)shared {
    static RKFallbackPiP *instance;
    static dispatch_once_t once;
    dispatch_once(&once,^{ instance=[RKFallbackPiP new]; });
    return instance;
}
- (void)cleanup {
    [self.poll invalidate]; self.poll=nil;
    [self.player pause];
    self.pip.delegate=nil; self.pip=nil;
    self.layer.player=nil;
    [self.layer removeFromSuperlayer]; self.layer=nil;
    [self.hostView removeFromSuperview]; self.hostView=nil;
    self.player=nil;
    self.active=NO; self.starting=NO; self.seeking=NO; self.restoringUI=NO;
}
- (void)stop {
    RSGraceAfterPiP();
    if (self.pip && self.pip.isPictureInPictureActive) {
        [self.pip stopPictureInPicture];
    } else {
        [self cleanup];
    }
}
- (void)loadNextURL {
    if (self.urlIndex>=self.urls.count) {
        UIWindow *w=self.window;
        [self cleanup];
        notifyUser(w,@"Không thể mở PiP cho Reel này.");
        return;
    }
    self.seeking=NO;
    self.startedAt=NSProcessInfo.processInfo.systemUptime;
    [self.player pause];
    NSURL *url=self.urls[self.urlIndex++];
    self.player=[AVPlayer playerWithURL:url];
    self.player.muted=NO;
    self.layer.player=self.player;
    self.pip.delegate=nil; self.pip=nil;
    if ([AVPictureInPictureController isPictureInPictureSupported]) {
        self.pip=[[AVPictureInPictureController alloc] initWithPlayerLayer:self.layer];
        self.pip.delegate=self;
    }
}
- (BOOL)startInWindow:(UIWindow *)window urls:(NSArray<NSURL *> *)urls clip:(NSString *)clip time:(double)seconds fbPlayer:(id)fbPlayer {
    if (![AVPictureInPictureController isPictureInPictureSupported] || !window || !urls.count) return NO;
    [self cleanup];
    AVAudioSession *session=AVAudioSession.sharedInstance;
    [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeMoviePlayback options:0 error:nil];
    [session setActive:YES error:nil];
    self.window=window; self.urls=urls; self.clip=clip; self.fbPlayer=fbPlayer;
    self.urlIndex=0; self.startTime=isfinite(seconds)&&seconds>=0?seconds:0;
    self.starting=YES; self.active=NO;
    UIView *host=[[UIView alloc] initWithFrame:CGRectMake(window.bounds.size.width-18,window.safeAreaInsets.top+4,16,9)];
    host.alpha=0.01;
    host.userInteractionEnabled=NO;
    [window addSubview:host];
    AVPlayerLayer *layer=[AVPlayerLayer layer];
    layer.frame=host.bounds;
    layer.videoGravity=AVLayerVideoGravityResizeAspect;
    [host.layer addSublayer:layer];
    self.hostView=host; self.layer=layer;
    [self loadNextURL];
    __weak typeof(self) weak=self;
    self.poll=[NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t){
        RKFallbackPiP *s=weak;
        if (!s || !s.starting) { [t invalidate]; return; }
        AVPlayerItem *item=s.player.currentItem;
        double elapsed=NSProcessInfo.processInfo.systemUptime-s.startedAt;
        if (item.status==AVPlayerItemStatusFailed || s.player.status==AVPlayerStatusFailed || elapsed>6.0) {
            [s loadNextURL];
            return;
        }
        if (item.status!=AVPlayerItemStatusReadyToPlay) return;
        if (!s.seeking) {
            s.seeking=YES;
            double target=s.startTime;
            double dur=CMTimeGetSeconds(item.duration);
            if (isfinite(dur) && dur>1 && target>=dur) target=0;
            [s.player seekToTime:CMTimeMakeWithSeconds(target,600) toleranceBefore:CMTimeMake(1,10) toleranceAfter:CMTimeMake(1,10) completionHandler:^(BOOL ok){
                if (!s.starting) return;
                [s.player play];
            }];
            return;
        }
        if (s.pip.isPictureInPicturePossible) {
            [t invalidate]; s.poll=nil;
            [s.player play];
            [s.pip startPictureInPicture];
        }
    }];
    return YES;
}
- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)controller {
    self.active=YES; self.starting=NO;
    id fb=self.fbPlayer;
    if (fb && RKMatch(fb,"pauseFromCallsite:","v24@0:8@16"))
        ((void(*)(id,SEL,id))objc_msgSend)(fb,sel_registerName("pauseFromCallsite:"),@"ReelKitPiP");
}
- (void)pictureInPictureController:(AVPictureInPictureController *)controller failedToStartPictureInPictureWithError:(NSError *)error {
    UIWindow *w=self.window;
    [self cleanup];
    notifyUser(w,@"Không mở được PiP trên Reel này.");
}
- (void)pictureInPictureController:(AVPictureInPictureController *)controller restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))completionHandler {
    RSGraceAfterPiP();
    self.restoringUI=YES;
    double t=CMTimeGetSeconds(self.player.currentTime);
    id fb=self.fbPlayer;
    if (fb && isfinite(t) && t>=0 && RKMatch(fb,"scrubToPlaybackTime:","v24@0:8d16")) {
        id item=readObject(fb,"currentVideoPlaybackItem");
        id vid=readObject(item,"videoID");
        if ([vid isKindOfClass:NSNumber.class]) vid=[vid stringValue];
        if (!self.clip.length || [self.clip isEqual:vid])
            ((void(*)(id,SEL,double))objc_msgSend)(fb,sel_registerName("scrubToPlaybackTime:"),t);
    }
    completionHandler(YES);
}
- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)controller {
    RSGraceAfterPiP();
    id fb=self.fbPlayer;
    if (self.restoringUI && fb && RKMatch(fb,"playFromCallsite:","v24@0:8@16"))
        ((void(*)(id,SEL,id))objc_msgSend)(fb,sel_registerName("playFromCallsite:"),@"ReelKitPiP");
    [self cleanup];
}
@end
BOOL RKFallbackPiPIsActive(void) {
    RKFallbackPiP *p=RKFallbackPiP.shared;
    return p.active || p.starting || (p.pip && p.pip.isPictureInPictureActive);
}

@interface RK579Button : UIButton
- (void)reloadMenu;
@end
@implementation RK579Button
- (void)reloadMenu {
    NSArray *labels=@[@"Reels",@"Bảng tin",@"Watch",@"Tin"];
    NSMutableArray *actions=[NSMutableArray array];
    __weak RK579Button *weakSelf=self;
    for (unsigned i=0;i<labels.count;i++) {
        unsigned bit=1u<<i;
        UIAction *a=[UIAction actionWithTitle:labels[i] image:nil identifier:nil handler:^(UIAction *action){
            unsigned mask=0;
            for (unsigned f=1;f<=RKStories;f<<=1) if (RKOn(f)) mask|=f;
            mask^=bit;
            RKSet(mask);
            [NSUserDefaults.standardUserDefaults setInteger:mask forKey:preferences];
            [weakSelf reloadMenu];
            notifyUser(weakSelf.superview,@"Đã lưu. Thay đổi áp dụng cho nội dung tải tiếp theo.");
        }];
        a.state=RKOn(bit)?UIMenuElementStateOn:UIMenuElementStateOff; [actions addObject:a];
    }
    UIAction *mini=[UIAction actionWithTitle:@"Thu nhỏ khi đổi tab" image:[UIImage systemImageNamed:@"pip.enter"] identifier:nil handler:^(UIAction *action){
        RSSet(@"mini",@(!RSOn(@"mini")));
        [weakSelf reloadMenu];
    }];
    mini.state=RSOn(@"mini")?UIMenuElementStateOn:UIMenuElementStateOff;
    UIAction *settings=[UIAction actionWithTitle:@"Cài đặt ReelKit…" image:[UIImage systemImageNamed:@"gearshape"] identifier:nil handler:^(UIAction *action){
        RSPresent(weakSelf.window.rootViewController);
    }];
    UIAction *split=[UIAction actionWithTitle:@"Chia đôi Home & Reels" image:[UIImage systemImageNamed:@"rectangle.split.1x2"] identifier:nil handler:^(UIAction *action){
        RSPresentSplit();
    }];
    self.menu=[UIMenu menuWithTitle:@"ReelKit" children:@[settings,split,mini,[UIMenu menuWithTitle:@"Ẩn quảng cáo" children:actions]]];
}
- (void)startFallbackPiP:(UIWindow *)window {
    NSString *clip=nil; NSArray<NSURL *> *urls=nil; double pos=0; id fb=nil; UIWindow *w=nil;
    if (!RKCurrentReelInfo(&clip,&urls,&pos,&fb,&w) || !urls.count) {
        notifyUser(window,@"Chưa có video để mở PiP. Hãy phát Reel rồi chạm lại.");
        return;
    }
    if (![RKFallbackPiP.shared startInWindow:(window?:w) urls:urls clip:clip time:pos fbPlayer:fb]) {
        notifyUser(window,@"Không thể khởi tạo PiP hệ thống cho Reel này.");
        return;
    }
    notifyUser(window,@"Đang mở PiP…");
}
- (void)toggle {
    UIView *host=self.window ?: self.superview;
    if (!host || !self.enabled) return;
    if (![AVPictureInPictureController isPictureInPictureSupported]) {
        notifyUser(host,@"Thiết bị không hỗ trợ PiP."); return;
    }
    if (RKFallbackPiPIsActive()) {
        [RKFallbackPiP.shared stop];
        self.selected=NO;
        return;
    }
    id m=manager();
    BOOL active=flag(m,"isPictureInPictureActive");
    if (active) {
        const char *stop="stopPictureInPicture";
        if (RKMatch(m,stop,"v16@0:8")) ((void(*)(id,SEL))objc_msgSend)(m,sel_registerName(stop));
        self.selected=NO;
        return;
    }
    if (flag(m,"isPictureInPictureCommitting")) return;
    NSString *clip=nil; NSArray<NSURL *> *urls=nil; double pos=0; id fb=nil; UIWindow *w=nil;
    RKCurrentReelInfo(&clip,&urls,&pos,&fb,&w);
    if (m && fb && !readObject(m,"videoPlayer") && RKMatch(m,"setPiPCandidatePlayer:eligible:reason:","v36@0:8@16B24@28")) {
        ((void(*)(id,SEL,id,BOOL,id))objc_msgSend)(m,sel_registerName("setPiPCandidatePlayer:eligible:reason:"),fb,YES,@"ReelKit");
    }
    const char *enable="enablePictureInPicture:isUserInitiated:";
    if (m && RKMatch(m,enable,"v24@0:8B16B20"))
        ((void(*)(id,SEL,BOOL,BOOL))objc_msgSend)(m,sel_registerName(enable),YES,YES);
    if (!m || !flag(m,"pictureInPictureSupported") || !flag(m,"pictureInPictureEnabled") || !readObject(m,"videoPlayer") || flag(m,"isAdBreakActive")) {
        [self startFallbackPiP:(self.window?:w)];
        return;
    }
    const char *action="forceStartPictureInPicture";
    if (!RKMatch(m,action,"v16@0:8")) {
        [self startFallbackPiP:(self.window?:w)];
        return;
    }
    self.enabled=NO;
    ((void(*)(id,SEL))objc_msgSend)(m,sel_registerName(action));
    __weak RK579Button *weakSelf=self;
    UIWindow *savedWindow=self.window ?: w;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,850*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        weakSelf.enabled=YES;
        BOOL now=flag(manager(),"isPictureInPictureActive");
        weakSelf.selected=now;
        if (!now) [weakSelf startFallbackPiP:(weakSelf.window ?: savedWindow)];
    });
}
@end

@interface RS579OverlayActions:NSObject
+ (void)openSettings:(UIButton *)sender;
+ (void)downloadReel:(UIButton *)sender;
+ (void)openSplit:(UIButton *)sender;
@end
@implementation RS579OverlayActions
+ (UIViewController *)ownerOf:(UIView *)view {
    UIResponder *r=view.nextResponder;
    while (r) {
        if ([r isKindOfClass:UIViewController.class]) return (UIViewController *)r;
        r=r.nextResponder;
    }
    return view.window.rootViewController;
}
+ (void)openSettings:(UIButton *)sender {
    RSPresent([self ownerOf:sender]);
}
+ (void)downloadReel:(UIButton *)sender {
    UIViewController *vc=[self ownerOf:sender];
    if (vc) RSDownloadCurrent(vc);
}
+ (void)openSplit:(UIButton *)sender {
    RSPresentSplit();
}
@end
static UIButton *overlayButton(NSString *symbol,NSString *label,SEL action) {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    b.translatesAutoresizingMaskIntoConstraints=NO;
    [b setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    b.tintColor=UIColor.whiteColor;
    b.backgroundColor=[UIColor colorWithWhite:0 alpha:.6];
    b.layer.cornerRadius=22;
    b.accessibilityLabel=label;
    [b addTarget:RS579OverlayActions.class action:action forControlEvents:UIControlEventTouchUpInside];
    [NSLayoutConstraint activateConstraints:@[
        [b.widthAnchor constraintEqualToConstant:44],
        [b.heightAnchor constraintEqualToConstant:44]]];
    return b;
}
static void didAppear(UIViewController *vc,SEL cmd,BOOL animated) {
    ((void(*)(id,SEL,BOOL))appear)(vc,cmd,animated);
    RKMiniAppear(vc);
    if (!RKIsHistoryMiniPinnedFor(vc)) {
        RSPlayerShown(vc);
        RSAppear(vc);
    }
    UIView *view=vc.viewIfLoaded;
    if (!view || objc_getAssociatedObject(vc,&buttonKey)) return;
    RK579Button *button=[[RK579Button alloc] initWithFrame:CGRectZero];
    button.translatesAutoresizingMaskIntoConstraints=NO;
    [button setImage:AVPictureInPictureController.pictureInPictureButtonStartImage forState:UIControlStateNormal];
    [button setImage:AVPictureInPictureController.pictureInPictureButtonStopImage forState:UIControlStateSelected];
    button.selected=flag(manager(),"isPictureInPictureActive") || RKFallbackPiPIsActive();
    button.tintColor=UIColor.whiteColor;
    button.backgroundColor=[UIColor colorWithWhite:0 alpha:.6];
    button.layer.cornerRadius=22;
    button.accessibilityLabel=@"Picture in Picture";
    button.accessibilityHint=@"Chạm để mở hoặc đóng PiP. Nhấn giữ để mở menu ReelKit.";
    [button addTarget:button action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [button reloadMenu];
    [view addSubview:button];
    UILayoutGuide *safe=view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [button.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [button.topAnchor constraintEqualToAnchor:safe.topAnchor constant:58],
        [button.widthAnchor constraintEqualToConstant:44],
        [button.heightAnchor constraintEqualToConstant:44]]];
    objc_setAssociatedObject(vc,&buttonKey,button,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *anchor=button;
    if (RSOn(@"downloads")) {
        UIButton *dl=overlayButton(@"arrow.down.to.line",@"Tải video",@selector(downloadReel:));
        [view addSubview:dl];
        [NSLayoutConstraint activateConstraints:@[
            [dl.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
            [dl.topAnchor constraintEqualToAnchor:anchor.bottomAnchor constant:10]]];
        objc_setAssociatedObject(vc,&dlButtonKey,dl,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        anchor=dl;
    }
    UIButton *cfg=overlayButton(@"gearshape.fill",@"Cài đặt ReelKit",@selector(openSettings:));
    [view addSubview:cfg];
    [NSLayoutConstraint activateConstraints:@[
        [cfg.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [cfg.topAnchor constraintEqualToAnchor:anchor.bottomAnchor constant:10]]];
    objc_setAssociatedObject(vc,&cfgButtonKey,cfg,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (RSOn(@"splitButton") && !RSSplitIsActive()) {
        UIButton *sp=overlayButton(@"rectangle.split.1x2",@"Chia đôi Home và Reels",@selector(openSplit:));
        [view addSubview:sp];
        [NSLayoutConstraint activateConstraints:@[
            [sp.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
            [sp.topAnchor constraintEqualToAnchor:cfg.bottomAnchor constant:10]]];
        objc_setAssociatedObject(vc,&splitButtonKey,sp,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void willDisappear(UIViewController *vc,SEL cmd,BOOL animated) {
    RSPlayerSaveBeforeHide(vc);
    RKMiniWillDisappear(vc);
    if (willDisappearIMP) ((void(*)(id,SEL,BOOL))willDisappearIMP)(vc,cmd,animated);
}
static void didDisappear(UIViewController *vc,SEL cmd,BOOL animated) {
    RSPlayerHidden(vc);
    RSDisappear(vc);
    RKMiniDisappear(vc);
    [objc_getAssociatedObject(vc,&buttonKey) removeFromSuperview];
    [objc_getAssociatedObject(vc,&dlButtonKey) removeFromSuperview];
    [objc_getAssociatedObject(vc,&cfgButtonKey) removeFromSuperview];
    [objc_getAssociatedObject(vc,&splitButtonKey) removeFromSuperview];
    objc_setAssociatedObject(vc,&buttonKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc,&dlButtonKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc,&cfgButtonKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc,&splitButtonKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void(*)(id,SEL,BOOL))disappear)(vc,cmd,animated);
}
__attribute__((constructor)) static void installReelKit(void) {
    @autoreleasepool {
        NSDictionary *info=NSBundle.mainBundle.infoDictionary;
        NSString *shortVer=info[@"CFBundleShortVersionString"];
        NSString *buildVer=info[@"CFBundleVersion"];
        BOOL supported=([shortVer isEqual:@"579.0.0"] && [buildVer isEqual:@"1068430959"]) ||
                       ([shortVer isEqual:@"590.1.0"] && [buildVer isEqual:@"1136033637"]);
        if (![info[@"CFBundleExecutable"] isEqual:@"Facebook"] || !supported) return;
        RSInitialize();
        NSNumber *mask=[NSUserDefaults.standardUserDefaults objectForKey:preferences];
        if ([mask isKindOfClass:NSNumber.class]) RKSet(mask.unsignedIntValue);
        RKInstall();
        Class config=objc_getClass("_TtC11FBUddConfig11FBUddConfig");
        const char *flags[]={"enablePictureInPicture","enableLongPressPipOption","enablePipStuckPlaceholderFix",
                             "enablePiPSkipControls"};
        for (unsigned i=0;i<sizeof(flags)/sizeof(*flags);i++)
            RKReplace(config,flags[i],"B16@0:8",(IMP)yesValue,NULL);
        RKReplace(config,"pictureInPictureDefaultOff","B16@0:8",(IMP)noValue,NULL);
        RKReplace(config,"enablePipInertWhenDisabled","B16@0:8",(IMP)noValue,NULL);
        RKReplace(object_getClass(objc_getClass("FNFExperimentSurfaceHelper")),
            "enablePiPRenderingFixForLoggingProvider:adminMc:","B32@0:8@16@24",(IMP)renderFix,NULL);
        Class player=objc_getClass("FBVideoHomeUnifiedPlayerViewController");
        RKInstallMini(player);
        RKInstallRefresh();
        RSInstallPlayback();
        RSInstallFeed();
        RSInstallAppearance();
        RSInstallDownloads();
        RSInstallLinks();
        RSInstallSettings();
        RSInstallQuicksnap();
        RSInstallSplit();
        RKReplace(player,"viewDidAppear:","v20@0:8B16",(IMP)didAppear,&appear);
        RKReplace(player,"viewWillDisappear:","v20@0:8B16",(IMP)willDisappear,&willDisappearIMP);
        RKReplace(player,"viewDidDisappear:","v20@0:8B16",(IMP)didDisappear,&disappear);
    }
}
