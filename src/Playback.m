// Facebook 579. All state transitions for a visible Reel run on the main queue.
#import "Studio.h"
#import "PlaybackRules.h"
#import <objc/message.h>
#import <AVFoundation/AVFoundation.h>

static NSString *const savedKey=@"ReelKit579.lastReel";
static NSString *const historyKey=@"ReelKit579.history";
static const NSUInteger maxHistory=50;
static char stateKey;
static IMP finishedIMP,loopIMP,edgeIMP,jumpIMP,minIMP,minRemIMP,likeIMP,waitAnimIMP,delayTapIMP,zoneIMP;
static IMP multiTapIMP,determineDirIMP,withinRemIMP;
static _Thread_local NSInteger rsForcedEdgeDir=-1;
static NSTimer *sleepTimer;
static NSDate *deadline;
static NSHashTable *sessions;
static NSDictionary *previousLaunch,*requested;
static double requestExpires;
static double resumeGraceUntil;
static BOOL pipWasActive;
static double clockNow(void){return NSProcessInfo.processInfo.systemUptime;}
static BOOL isPiPActive(void){
    id m=RKMatch(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),"shared","@16@0:8") ?
        ((id(*)(id,SEL))objc_msgSend)(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),sel_registerName("shared")) : nil;
    return RKMatch(m,"isPictureInPictureActive","B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(m,sel_registerName("isPictureInPictureActive"));
}
static BOOL inResumeGrace(void){
    BOOL active=isPiPActive() || RKFallbackPiPIsActive();
    if (pipWasActive && !active) resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
    pipWasActive=active;
    return active || clockNow()<resumeGraceUntil;
}
void RSGraceAfterPiP(void){
    resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
}
static id obj(id o,const char *s){
    return RKMatch(o,s,"@16@0:8") ? ((id(*)(id,SEL))objc_msgSend)(o,sel_registerName(s)) : nil;
}
static BOOL yes(id o,const char *s){
    return RKMatch(o,s,"B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(o,sel_registerName(s));
}
static double number(id o,const char *s){
    return RKMatch(o,s,"d16@0:8") ? ((double(*)(id,SEL))objc_msgSend)(o,sel_registerName(s)) : NAN;
}
static NSString *keyFor(id p){
    id value=obj(obj(p,"currentVideoPlaybackItem"),"videoID");
    if ([value isKindOfClass:NSNumber.class]) value=[value stringValue];
    if (![value isKindOfClass:NSString.class] || ![value length] || [value length]>32) return nil;
    return [value rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location==NSNotFound?value:nil;
}
static BOOL canChange(id p){
    id m=obj(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),"shared");
    return !yes(m,"isAdBreakActive") && !yes(obj(p,"currentVideoPlaybackItem"),"isLiveStreaming");
}
static void changeBackground(id p,BOOL value){
    if (RKMatch(p,"setEnablePlayInBackground:","v20@0:8B16"))
        ((void(*)(id,SEL,BOOL))objc_msgSend)(p,sel_registerName("setEnablePlayInBackground:"),value);
}
static void changeRate(id p,double speed){
    if (RKMatch(p,"setRate:callsite:","v32@0:8d16@24"))
        ((void(*)(id,SEL,double,id))objc_msgSend)(p,sel_registerName("setRate:callsite:"),speed,@"ReelKit");
}

@interface RSPlaybackSession:NSObject
@property(nonatomic,weak) UIViewController *owner;
@property(nonatomic,weak) id player;
@property(nonatomic,copy) NSString *clip;
@property(nonatomic) double lastTime,updatedAt,lastWrite,lastAdvance,lastRate,lastRateSet;
@property(nonatomic) double pinnedOffsetY;
@property(nonatomic) BOOL hasPinnedOffset;
@property(nonatomic) BOOL bgChanged,oldBackground,visible,returning,advancePending;
- (void)configure;
- (void)releaseBackground;
- (void)save;
- (void)advance:(id)player;
- (BOOL)matches;
@end
static RSPlaybackSession *state(UIViewController *vc){
    return objc_getAssociatedObject(vc,&stateKey);
}
@implementation RSPlaybackSession
- (BOOL)matches {
    return self.visible && self.owner && self.player && [self.clip isEqual:keyFor(self.player)];
}
- (void)releaseBackground {
    if (self.bgChanged) changeBackground(self.player,self.oldBackground);
    self.bgChanged=NO;
}
- (void)configure {
    id p=self.player;
    if (![self matches] || !canChange(p)) return;
    if (RSOn(@"background")) {
        if (!self.bgChanged) {self.oldBackground=yes(p,"allowPlayInBackground");self.bgChanged=YES;}
        if (!yes(p,"allowPlayInBackground")) changeBackground(p,YES);
    } else [self releaseBackground];
    double speed=rsSpeed(RSNumber(@"speed"));
    if (!yes(p,"isPlaying")) return;
    double actual=number(p,"rate");
    BOOL changed=self.lastRate!=speed;
    if ((changed || (speed!=1 && clockNow()-self.lastRateSet>2)) &&
        (speed!=1 || self.lastRate>0) && (!isfinite(actual) || fabs(speed-actual)>.01)) {
        self.lastRateSet=clockNow();self.lastRate=speed;
        changeRate(p,speed);
    } else if (changed) self.lastRate=speed;
}
static NSArray<NSString *> *urlStringsFromURLs(NSArray<NSURL *> *urls) {
    NSMutableArray<NSString *> *out=[NSMutableArray array];
    for (NSURL *u in urls) {
        if ([u isKindOfClass:NSURL.class] && [u.scheme.lowercaseString isEqual:@"https"] && u.absoluteString.length) {
            if (![out containsObject:u.absoluteString]) [out addObject:u.absoluteString];
            if (out.count>=4) break;
        }
    }
    return out;
}
static NSArray<NSURL *> *urlsFromEntry(NSDictionary *entry) {
    NSArray *raw=entry[@"urls"];
    NSMutableArray<NSURL *> *out=[NSMutableArray array];
    if (![raw isKindOfClass:NSArray.class]) return out;
    for (id item in raw) {
        if (![item isKindOfClass:NSString.class]) continue;
        NSURL *u=[NSURL URLWithString:item];
        if (u && [u.scheme.lowercaseString isEqual:@"https"] && u.host.length) [out addObject:u];
    }
    return out;
}
static void updateHistoryEntry(NSString *clip, double seconds, NSArray<NSURL *> *freshURLs) {
    if (!clip.length || !isfinite(seconds) || seconds<0) return;
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    NSArray *existing=[defaults arrayForKey:historyKey];
    NSArray<NSString *> *savedURLs=urlStringsFromURLs(freshURLs);
    if (!savedURLs.count && [existing isKindOfClass:NSArray.class]) {
        for (NSDictionary *item in existing) {
            if ([item isKindOfClass:NSDictionary.class] && [item[@"id"] isEqual:clip]) {
                NSArray *old=item[@"urls"];
                if ([old isKindOfClass:NSArray.class] && old.count) savedURLs=old;
                break;
            }
        }
    }
    NSMutableDictionary *entry=[@{@"id":clip,@"seconds":@(seconds),@"at":@((long long)NSDate.date.timeIntervalSince1970)} mutableCopy];
    if (savedURLs.count) entry[@"urls"]=savedURLs;
    NSMutableArray *updated=[NSMutableArray arrayWithCapacity:maxHistory];
    [updated addObject:entry];
    if ([existing isKindOfClass:NSArray.class]) {
        for (NSDictionary *item in existing) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSString *itemID=item[@"id"];
            if (![itemID isKindOfClass:NSString.class] || [itemID isEqual:clip]) continue;
            [updated addObject:item];
            if (updated.count>=maxHistory) break;
        }
    }
    [defaults setObject:updated forKey:historyKey];
}
- (void)save {
    if (![self matches] || !RSOn(@"resume") || !canChange(self.player)) return;
    double t=number(self.player,"currentVideoTime");
    if (!isfinite(t) || t<1 || self.returning) return;
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    [defaults setObject:@{@"id":self.clip,@"seconds":@(t)} forKey:savedKey];
    updateHistoryEntry(self.clip,t,RKExtractReelURLs(self.player));
    self.lastWrite=clockNow();
}
- (void)advance:(id)p {
    if (!RSOn(@"auto") || inResumeGrace() || self.advancePending || p!=self.player || ![self matches] ||
        clockNow()-self.lastAdvance<1 || !canChange(p)) return;
    UIScrollView *scroll=obj(self.owner,"mainScrollView");
    if (![scroll isKindOfClass:UIScrollView.class] || !scroll.window) return;
    if (scroll.window.windowScene.activationState!=UISceneActivationStateForegroundActive) return;
    CGFloat initial=scroll.contentOffset.y;
    NSString *key=self.clip;
    self.advancePending=YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,130*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        self.advancePending=NO;
        if (![self matches] || inResumeGrace() || p!=self.player || ![self.clip isEqual:key] || !RSOn(@"auto") ||
            self.owner.presentedViewController || !scroll.window || scroll.isDragging || scroll.isTracking ||
            scroll.isDecelerating || fabs(scroll.contentOffset.y-initial)>2 ||
            scroll.window.windowScene.activationState!=UISceneActivationStateForegroundActive) return;
        double y;
        CGFloat maxY=scroll.contentSize.height-scroll.bounds.size.height+scroll.adjustedContentInset.bottom;
        if (!rsNextPage(initial,scroll.bounds.size.height,maxY,&y)) return;
        self.lastAdvance=clockNow();
        [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,y) animated:YES];
    });
}
@end

static void restorePosition(RSPlaybackSession *s,NSDictionary *entry){
    if (![s matches] || !entry || !RSOn(@"resume") || !canChange(s.player)) return;
    double t=[entry[@"seconds"] doubleValue];
    if (!rsSeekable([entry[@"id"] isEqual:s.clip],t,number(s.player,"duration"))) return;
    if (!RKMatch(s.player,"scrubToPlaybackTime:","v24@0:8d16")) return;
    if ([previousLaunch[@"id"] isEqual:s.clip]) previousLaunch=nil;
    if ([requested[@"id"] isEqual:s.clip]) requested=nil;
    s.returning=YES;
    ((void(*)(id,SEL,double))objc_msgSend)(s.player,sel_registerName("scrubToPlaybackTime:"),t);
    s.returning=NO;
    s.lastWrite=clockNow();
}
void RSOpenReel(NSString *videoID, double seconds) {
    if (![videoID isKindOfClass:NSString.class] || !videoID.length || videoID.length>32 ||
        [videoID rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location!=NSNotFound) {
        RSNotice(@"ID Reel không hợp lệ.");return;
    }
    double t=(isfinite(seconds) && seconds>=0)?seconds:0;
    NSDictionary *entry=@{@"id":videoID,@"seconds":@(t)};
    for (RSPlaybackSession *s in sessions.allObjects) {
        if ([s matches] && [s.clip isEqual:videoID]) {restorePosition(s,entry);return;}
    }
    UIApplication *app=UIApplication.sharedApplication;
    id delegate=app.delegate;
    SEL open=sel_registerName("application:openURL:options:");
    NSURL *url=[NSURL URLWithString:[@"fb://shorts?id=" stringByAppendingString:videoID]];
    requested=entry;requestExpires=clockNow()+20;
    if (!RKMatch(delegate,"application:openURL:options:","B40@0:8@16@24@32") ||
        !((BOOL(*)(id,SEL,id,id,id))objc_msgSend)(delegate,open,app,url,@{})) {
        requested=nil;
        RSNotice(@"Facebook không mở được Reel này.");
    }
}
static void openHistoryReel(NSString *videoID, double seconds) {
    RKMarkHistoryLaunch(videoID);
    RSOpenReel(videoID,seconds);
}

@interface RSHistoryPlayerViewController : UIViewController
@property(nonatomic,copy) NSString *clip;
@property(nonatomic,copy) NSArray<NSURL *> *urls;
@property(nonatomic) double startTime;
@property(nonatomic) BOOL startMuted;
@property(nonatomic,strong) AVPlayer *player;
@property(nonatomic,strong) AVPlayerLayer *playerLayer;
@property(nonatomic,strong) UIView *controlsOverlay;
@property(nonatomic,strong) UIActivityIndicatorView *spinner;
@property(nonatomic,strong) UIButton *playPauseBtn;
@property(nonatomic,strong) UIButton *muteBtn;
@property(nonatomic,strong) UISlider *scrubber;
@property(nonatomic,strong) UILabel *timeLabel;
@property(nonatomic,strong) UILabel *errorLabel;
@property(nonatomic,strong) UIButton *openFBButton;
@property(nonatomic,strong) NSTimer *tickTimer;
@property(nonatomic,strong) NSTimer *hideTimer;
@property(nonatomic) NSUInteger urlIndex;
@property(nonatomic) double position;
@property(nonatomic) double startedAt;
@property(nonatomic) BOOL ready,seeking,pausedByUser,muted,controlsVisible,scrubbing,failedAll,handedToMini;
@end
@implementation RSHistoryPlayerViewController
- (void)dealloc {
    [self.tickTimer invalidate];
    [self.hideTimer invalidate];
    [self.player pause];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=UIColor.blackColor;
    self.muted=self.startMuted;
    self.position=MAX(0,self.startTime);

    AVAudioSession *audio=AVAudioSession.sharedInstance;
    [audio setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeMoviePlayback options:0 error:nil];
    [audio setActive:YES error:nil];

    self.playerLayer=[AVPlayerLayer layer];
    self.playerLayer.videoGravity=AVLayerVideoGravityResizeAspect;
    self.playerLayer.frame=self.view.bounds;
    [self.view.layer addSublayer:self.playerLayer];

    self.spinner=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.spinner.color=UIColor.whiteColor;
    self.spinner.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:self.spinner];

    self.controlsOverlay=[UIView new];
    self.controlsOverlay.backgroundColor=[UIColor colorWithWhite:0 alpha:0.28];
    self.controlsOverlay.translatesAutoresizingMaskIntoConstraints=NO;
    self.controlsOverlay.alpha=0;
    [self.view addSubview:self.controlsOverlay];

    UIImageSymbolConfiguration *topCfg=[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
    UIButton *back=[UIButton buttonWithType:UIButtonTypeSystem];
    [back setImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:topCfg] forState:UIControlStateNormal];
    back.tintColor=UIColor.whiteColor;
    back.backgroundColor=[UIColor colorWithWhite:0 alpha:0.48];
    back.layer.cornerRadius=20;
    back.accessibilityLabel=@"Quay lại";
    back.translatesAutoresizingMaskIntoConstraints=NO;
    [back addTarget:self action:@selector(closeToMini) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:back];

    UIButton *menuBtn=[UIButton buttonWithType:UIButtonTypeSystem];
    [menuBtn setImage:[UIImage systemImageNamed:@"ellipsis" withConfiguration:topCfg] forState:UIControlStateNormal];
    menuBtn.tintColor=UIColor.whiteColor;
    menuBtn.backgroundColor=[UIColor colorWithWhite:0 alpha:0.48];
    menuBtn.layer.cornerRadius=20;
    menuBtn.accessibilityLabel=@"Tùy chọn";
    menuBtn.showsMenuAsPrimaryAction=YES;
    menuBtn.translatesAutoresizingMaskIntoConstraints=NO;
    __weak typeof(self) weakSelf=self;
    UIAction *openInFB=[UIAction actionWithTitle:@"Mở trong Facebook" image:[UIImage systemImageNamed:@"arrow.up.right.square"] identifier:nil handler:^(UIAction *a){
        [weakSelf openInFacebook];
    }];
    UIAction *miniNow=[UIAction actionWithTitle:@"Thu nhỏ ngay" image:[UIImage systemImageNamed:@"pip.enter"] identifier:nil handler:^(UIAction *a){
        [weakSelf closeToMini];
    }];
    menuBtn.menu=[UIMenu menuWithTitle:[NSString stringWithFormat:@"Reel %@",self.clip] children:@[miniNow,openInFB]];
    [self.view addSubview:menuBtn];

    UIButton *titleBadge=[UIButton buttonWithType:UIButtonTypeCustom];
    [titleBadge setTitle:@"Lịch sử Reel" forState:UIControlStateNormal];
    [titleBadge setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    titleBadge.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    titleBadge.userInteractionEnabled=NO;
    titleBadge.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:titleBadge];

    self.playPauseBtn=[self roundControl:@"pause.fill" size:58 action:@selector(togglePlay)];
    UIButton *rewind=[self roundControl:@"gobackward.10" size:46 action:@selector(seekBack10)];
    UIButton *forward=[self roundControl:@"goforward.10" size:46 action:@selector(seekForward10)];
    [self.controlsOverlay addSubview:rewind];
    [self.controlsOverlay addSubview:self.playPauseBtn];
    [self.controlsOverlay addSubview:forward];

    self.muteBtn=[self roundControl:self.muted?@"speaker.slash.fill":@"speaker.wave.2.fill" size:38 action:@selector(toggleMute)];
    [self.controlsOverlay addSubview:self.muteBtn];

    self.timeLabel=[UILabel new];
    self.timeLabel.font=[UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.timeLabel.textColor=UIColor.whiteColor;
    self.timeLabel.text=@"0:00 / 0:00";
    self.timeLabel.translatesAutoresizingMaskIntoConstraints=NO;
    [self.controlsOverlay addSubview:self.timeLabel];

    self.scrubber=[UISlider new];
    self.scrubber.minimumTrackTintColor=UIColor.whiteColor;
    self.scrubber.maximumTrackTintColor=[UIColor colorWithWhite:1 alpha:0.35];
    self.scrubber.translatesAutoresizingMaskIntoConstraints=NO;
    [self.scrubber addTarget:self action:@selector(scrubBegin) forControlEvents:UIControlEventTouchDown];
    [self.scrubber addTarget:self action:@selector(scrubChanged) forControlEvents:UIControlEventValueChanged];
    [self.scrubber addTarget:self action:@selector(scrubEnd) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    [self.controlsOverlay addSubview:self.scrubber];

    self.errorLabel=[UILabel new];
    self.errorLabel.text=@"Liên kết video lịch sử đã hết hạn.\nBạn có thể mở lại trực tiếp trong Facebook.";
    self.errorLabel.numberOfLines=0;
    self.errorLabel.textAlignment=NSTextAlignmentCenter;
    self.errorLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.errorLabel.textColor=UIColor.whiteColor;
    self.errorLabel.hidden=YES;
    self.errorLabel.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:self.errorLabel];

    UIButtonConfiguration *fbCfg=[UIButtonConfiguration filledButtonConfiguration];
    fbCfg.title=@"Mở trong Facebook";
    fbCfg.baseBackgroundColor=[UIColor colorWithRed:.094 green:.467 blue:.949 alpha:1];
    fbCfg.baseForegroundColor=UIColor.whiteColor;
    fbCfg.cornerStyle=UIButtonConfigurationCornerStyleCapsule;
    fbCfg.contentInsets=NSDirectionalEdgeInsetsMake(10,20,10,20);
    self.openFBButton=[UIButton buttonWithConfiguration:fbCfg primaryAction:nil];
    self.openFBButton.hidden=YES;
    self.openFBButton.translatesAutoresizingMaskIntoConstraints=NO;
    [self.openFBButton addTarget:self action:@selector(openInFacebook) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.openFBButton];

    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [self.controlsOverlay.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.controlsOverlay.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.controlsOverlay.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.controlsOverlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [back.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [back.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [back.widthAnchor constraintEqualToConstant:40],
        [back.heightAnchor constraintEqualToConstant:40],
        [menuBtn.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [menuBtn.centerYAnchor constraintEqualToAnchor:back.centerYAnchor],
        [menuBtn.widthAnchor constraintEqualToConstant:40],
        [menuBtn.heightAnchor constraintEqualToConstant:40],
        [titleBadge.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [titleBadge.centerYAnchor constraintEqualToAnchor:back.centerYAnchor],
        [self.playPauseBtn.centerXAnchor constraintEqualToAnchor:self.controlsOverlay.centerXAnchor],
        [self.playPauseBtn.centerYAnchor constraintEqualToAnchor:self.controlsOverlay.centerYAnchor],
        [rewind.trailingAnchor constraintEqualToAnchor:self.playPauseBtn.leadingAnchor constant:-28],
        [rewind.centerYAnchor constraintEqualToAnchor:self.playPauseBtn.centerYAnchor],
        [forward.leadingAnchor constraintEqualToAnchor:self.playPauseBtn.trailingAnchor constant:28],
        [forward.centerYAnchor constraintEqualToAnchor:self.playPauseBtn.centerYAnchor],
        [self.muteBtn.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-18],
        [self.muteBtn.bottomAnchor constraintEqualToAnchor:self.scrubber.topAnchor constant:-14],
        [self.timeLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:18],
        [self.timeLabel.centerYAnchor constraintEqualToAnchor:self.muteBtn.centerYAnchor],
        [self.scrubber.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:18],
        [self.scrubber.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-18],
        [self.scrubber.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-20],
        [self.errorLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.errorLabel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-24],
        [self.errorLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:28],
        [self.errorLabel.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-28],
        [self.openFBButton.topAnchor constraintEqualToAnchor:self.errorLabel.bottomAnchor constant:16],
        [self.openFBButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor]]];

    UITapGestureRecognizer *dbl=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDoubleTap:)];
    dbl.numberOfTapsRequired=2;
    [self.view addGestureRecognizer:dbl];
    UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleControls)];
    tap.numberOfTapsRequired=1;
    [tap requireGestureRecognizerToFail:dbl];
    [self.view addGestureRecognizer:tap];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(didEnd:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [self loadNextURL];
    self.tickTimer=[NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t){ [weakSelf tick]; }];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.playerLayer.frame=self.view.bounds;
}
- (UIButton *)roundControl:(NSString *)icon size:(CGFloat)size action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:size*0.42 weight:UIImageSymbolWeightMedium];
    [b setImage:[UIImage systemImageNamed:icon withConfiguration:cfg] forState:UIControlStateNormal];
    b.tintColor=UIColor.whiteColor;
    b.backgroundColor=[UIColor colorWithWhite:0 alpha:0.5];
    b.layer.cornerRadius=size*0.5;
    b.translatesAutoresizingMaskIntoConstraints=NO;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [NSLayoutConstraint activateConstraints:@[
        [b.widthAnchor constraintEqualToConstant:size],
        [b.heightAnchor constraintEqualToConstant:size]]];
    return b;
}
- (void)loadNextURL {
    if (self.urlIndex>=self.urls.count) {
        [self.spinner stopAnimating];
        self.failedAll=YES;
        self.errorLabel.hidden=NO;
        self.openFBButton.hidden=NO;
        return;
    }
    self.ready=NO;
    self.seeking=NO;
    self.startedAt=clockNow();
    [self.spinner startAnimating];
    [self.player pause];
    self.player=[AVPlayer playerWithURL:self.urls[self.urlIndex++]];
    self.player.muted=self.muted;
    self.playerLayer.player=self.player;
}
- (void)tick {
    AVPlayer *p=self.player;
    AVPlayerItem *item=p.currentItem;
    if (!p || !item || self.failedAll) return;
    if (item.status==AVPlayerItemStatusFailed || p.status==AVPlayerStatusFailed ||
        (!self.ready && clockNow()-self.startedAt>7.5)) {
        [self loadNextURL];
        return;
    }
    if (item.status!=AVPlayerItemStatusReadyToPlay) return;
    double len=CMTimeGetSeconds(item.duration);
    if (!self.ready && !self.seeking) {
        self.seeking=YES;
        double target=self.position;
        if (isfinite(len) && len>0.5 && target>=len) target=0;
        __weak typeof(self) weak=self;
        [p seekToTime:CMTimeMakeWithSeconds(target,600) toleranceBefore:CMTimeMake(1,10) toleranceAfter:CMTimeMake(1,10) completionHandler:^(BOOL ok){
            if (!weak || weak.player!=p) return;
            weak.seeking=NO;
            weak.ready=YES;
            [weak.spinner stopAnimating];
            double speed=rsSpeed(RSNumber(@"speed"));
            if (!weak.pausedByUser) [p playImmediatelyAtRate:(float)speed];
        }];
        return;
    }
    if (self.ready && !self.scrubbing) {
        double cur=CMTimeGetSeconds(p.currentTime);
        if (isfinite(cur) && cur>=0) self.position=cur;
        if (isfinite(len) && len>0) {
            self.scrubber.value=(float)(self.position/len);
            int cs=(int)llround(self.position),ls=(int)llround(len);
            self.timeLabel.text=[NSString stringWithFormat:@"%d:%02d / %d:%02d",cs/60,cs%60,ls/60,ls%60];
        }
    }
}
- (void)didEnd:(NSNotification *)note {
    AVPlayer *p=self.player;
    if (!p || note.object!=p.currentItem || self.pausedByUser) return;
    __weak typeof(self) weak=self;
    [p seekToTime:kCMTimeZero completionHandler:^(BOOL ok){
        if (ok && weak && weak.player==p && !weak.pausedByUser)
            [p playImmediatelyAtRate:(float)rsSpeed(RSNumber(@"speed"))];
    }];
}
- (void)scheduleHide {
    [self.hideTimer invalidate];
    __weak typeof(self) weak=self;
    self.hideTimer=[NSTimer scheduledTimerWithTimeInterval:3.0 repeats:NO block:^(NSTimer *t){
        [weak setControlsShown:NO];
    }];
}
- (void)setControlsShown:(BOOL)shown {
    self.controlsVisible=shown;
    [self.hideTimer invalidate];
    self.hideTimer=nil;
    if (shown) [self scheduleHide];
    [UIView animateWithDuration:0.18 animations:^{ self.controlsOverlay.alpha=shown?1:0; }];
}
- (void)toggleControls { [self setControlsShown:!self.controlsVisible]; }
- (void)togglePlay {
    self.pausedByUser=!self.pausedByUser;
    if (self.pausedByUser) [self.player pause];
    else [self.player playImmediatelyAtRate:(float)rsSpeed(RSNumber(@"speed"))];
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightMedium];
    [self.playPauseBtn setImage:[UIImage systemImageNamed:self.pausedByUser?@"play.fill":@"pause.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    [self scheduleHide];
}
- (void)toggleMute {
    self.muted=!self.muted;
    self.player.muted=self.muted;
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightMedium];
    [self.muteBtn setImage:[UIImage systemImageNamed:self.muted?@"speaker.slash.fill":@"speaker.wave.2.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    [self scheduleHide];
}
- (void)seekBy:(double)delta {
    AVPlayer *p=self.player;
    double len=CMTimeGetSeconds(p.currentItem.duration);
    if (!p || !isfinite(len) || len<=0) return;
    double target=MAX(0,MIN(MAX(0,len-0.3),self.position+delta));
    self.position=target;
    self.scrubber.value=(float)(target/len);
    [p seekToTime:CMTimeMakeWithSeconds(target,600) toleranceBefore:CMTimeMake(1,10) toleranceAfter:CMTimeMake(1,10)];
    if (self.controlsVisible) [self scheduleHide];
}
- (void)seekBack10 { [self seekBy:-10.0]; }
- (void)seekForward10 { [self seekBy:10.0]; }
- (void)handleDoubleTap:(UITapGestureRecognizer *)g {
    CGFloat w=self.view.bounds.size.width;
    if (w<120) return;
    CGFloat ratio=[g locationInView:self.view].x/w;
    if (ratio<0.30) [self seekBack10];
    else if (ratio>0.70) [self seekForward10];
    else [self togglePlay];
}
- (void)scrubBegin { self.scrubbing=YES; [self.hideTimer invalidate]; }
- (void)scrubChanged {
    double len=CMTimeGetSeconds(self.player.currentItem.duration);
    if (!isfinite(len) || len<=0) return;
    double target=self.scrubber.value*len;
    int cs=(int)llround(target),ls=(int)llround(len);
    self.timeLabel.text=[NSString stringWithFormat:@"%d:%02d / %d:%02d",cs/60,cs%60,ls/60,ls%60];
}
- (void)scrubEnd {
    double len=CMTimeGetSeconds(self.player.currentItem.duration);
    if (isfinite(len) && len>0) {
        double target=self.scrubber.value*len;
        self.position=target;
        [self.player seekToTime:CMTimeMakeWithSeconds(target,600) toleranceBefore:CMTimeMake(1,10) toleranceAfter:CMTimeMake(1,10)];
    }
    self.scrubbing=NO;
    if (self.controlsVisible) [self scheduleHide];
}
- (void)saveProgress {
    if (RSOn(@"resume") && self.clip.length && self.position>=1)
        updateHistoryEntry(self.clip,self.position,self.urls);
}
- (void)openInFacebook {
    [self saveProgress];
    [self.tickTimer invalidate];
    [self.hideTimer invalidate];
    [self.player pause];
    NSString *clip=self.clip;
    double pos=self.position;
    [self dismissViewControllerAnimated:YES completion:^{
        openHistoryReel(clip,pos);
    }];
}
- (void)closeToMini {
    if (self.handedToMini) return;
    self.handedToMini=YES;
    [self saveProgress];
    [self.tickTimer invalidate];
    [self.hideTimer invalidate];
    [self.player pause];
    NSString *clip=self.clip;
    NSArray<NSURL *> *urls=self.urls;
    double pos=self.position;
    BOOL muted=self.muted;
    BOOL floatMini=!self.failedAll && RSOn(@"mini") && urls.count>0;
    [self dismissViewControllerAnimated:YES completion:^{
        if (floatMini) RKStartHistoryMiniPlayer(clip,urls,pos,muted);
    }];
}
@end

static UIViewController *topPresenter(void) {
    UIWindow *w=nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState==UISceneActivationStateForegroundActive && [scene isKindOfClass:UIWindowScene.class]) {
            for (UIWindow *cand in ((UIWindowScene *)scene).windows) {
                if (cand.isKeyWindow && cand.windowLevel==UIWindowLevelNormal) { w=cand; break; }
            }
        }
        if (w) break;
    }
    UIViewController *vc=w.rootViewController;
    while (vc.presentedViewController) vc=vc.presentedViewController;
    return vc;
}
void RSReopenHistoryEntry(NSString *clip, NSArray<NSURL *> *urls, double seconds, BOOL muted) {
    if (!clip.length || !urls.count) return;
    UIViewController *host=topPresenter();
    if (!host || !host.viewIfLoaded.window) return;
    RSHistoryPlayerViewController *vc=[RSHistoryPlayerViewController new];
    vc.clip=clip;
    vc.urls=urls;
    vc.startTime=seconds;
    vc.startMuted=muted;
    vc.modalPresentationStyle=UIModalPresentationFullScreen;
    [host presentViewController:vc animated:YES completion:nil];
}
void RSOpenLast(void) {
    if (!RSOn(@"resume")) {RSNotice(@"Hãy bật Ghi nhớ Reel trước.");return;}
    NSDictionary *entry=previousLaunch ?: [NSUserDefaults.standardUserDefaults dictionaryForKey:savedKey];
    NSString *key=entry[@"id"];
    if (![key isKindOfClass:NSString.class] || !key.length || key.length>32 ||
        [key rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location!=NSNotFound) {
        RSNotice(@"Chưa có Reel đã lưu. Hãy xem một Reel vài giây.");return;
    }
    RSOpenReel(key,[entry[@"seconds"] doubleValue]);
}

@interface RSHistoryRowCell : UITableViewCell
@property(nonatomic,strong) UIImageView *iconView;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UILabel *subtitleLabel;
@end
@implementation RSHistoryRowCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self=[super initWithStyle:style reuseIdentifier:rid])) {
        self.backgroundColor=RSFBSurface();
        self.contentView.backgroundColor=RSFBSurface();
        UIView *sel=[UIView new];
        sel.backgroundColor=[RSFBDivider() colorWithAlphaComponent:.45];
        self.selectedBackgroundView=sel;
        _iconView=[UIImageView new];
        _iconView.contentMode=UIViewContentModeScaleAspectFit;
        _iconView.tintColor=RSFBText();
        _iconView.translatesAutoresizingMaskIntoConstraints=NO;
        _titleLabel=[UILabel new];
        _titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        _titleLabel.textColor=RSFBText();
        _titleLabel.translatesAutoresizingMaskIntoConstraints=NO;
        _subtitleLabel=[UILabel new];
        _subtitleLabel.font=[UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        _subtitleLabel.textColor=RSFBSubtext();
        _subtitleLabel.translatesAutoresizingMaskIntoConstraints=NO;
        UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel,_subtitleLabel]];
        stack.axis=UILayoutConstraintAxisVertical;
        stack.spacing=2;
        stack.translatesAutoresizingMaskIntoConstraints=NO;
        [self.contentView addSubview:_iconView];
        [self.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [_iconView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:26],
            [_iconView.heightAnchor constraintEqualToConstant:26],
            [stack.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:14],
            [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:12],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-12]]];
    }
    return self;
}
@end

@interface RSHistoryViewController : UITableViewController
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *items;
@end
@implementation RSHistoryViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Lịch sử Reels";
    RSApplyFBTableStyle(self.tableView);
    RSApplyFBNavStyle(self,self,@selector(goBack));
    UIBarButtonItem *clear=[[UIBarButtonItem alloc] initWithTitle:@"Xóa hết"
        style:UIBarButtonItemStylePlain target:self action:@selector(clearAll)];
    clear.tintColor=RSFBText();
    [clear setTitleTextAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:15 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
    self.navigationItem.rightBarButtonItem=clear;
}
- (void)goBack {[self.navigationController popViewControllerAnimated:YES];}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    RSApplyFBNavStyle(self,self,@selector(goBack));
    self.tableView.backgroundColor=RSFBSurface();
    NSArray *saved=[NSUserDefaults.standardUserDefaults arrayForKey:historyKey];
    self.items=[NSMutableArray array];
    if ([saved isKindOfClass:NSArray.class]) {
        for (id item in saved) if ([item isKindOfClass:NSDictionary.class] && [item[@"id"] isKindOfClass:NSString.class]) [self.items addObject:item];
    }
    [self.tableView reloadData];
}
- (void)clearAll {
    if (!self.items.count) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Xóa lịch sử Reels?"
        message:@"Toàn bộ danh sách gần đây sẽ bị xóa khỏi thiết bị." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Xóa" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){
        [self.items removeAllObjects];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:historyKey];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section { return self.items.count; }
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)section {
    NSString *sub=!self.items.count
        ? (RSOn(@"resume") ? @"Chưa có Reel nào được ghi lại. Hãy xem vài giây để lưu tự động." : @"Bật \"Ghi nhớ vị trí Reel\" trong ReelKit để tự động ghi lịch sử.")
        : @"Chạm để mở lại đúng thời điểm đã xem. Vuốt sang trái để xóa từng mục (tối đa 50 Reel gần nhất).";
    return RSFBSectionHeader(@"Đã xem gần đây",sub,YES);
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)section { return UITableViewAutomaticDimension; }
- (CGFloat)tableView:(UITableView *)tv estimatedHeightForHeaderInSection:(NSInteger)section { return 72; }
- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)section { return CGFLOAT_MIN; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    RSHistoryRowCell *cell=[tv dequeueReusableCellWithIdentifier:@"RSHist"] ?:
        [[RSHistoryRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RSHist"];
    cell.backgroundColor=RSFBSurface();
    cell.contentView.backgroundColor=RSFBSurface();
    NSDictionary *entry=self.items[ip.row];
    NSString *vid=entry[@"id"];
    int sec=MAX(0,(int)llround([entry[@"seconds"] doubleValue]));
    NSString *timeText=[NSString stringWithFormat:@"%d:%02d",sec/60,sec%60];
    double at=[entry[@"at"] doubleValue];
    NSString *whenText=at>0 ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:at]
        dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle] : @"";
    BOOL hasDirect=urlsFromEntry(entry).count>0;
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    cell.iconView.image=[UIImage systemImageNamed:hasDirect?@"play.rectangle":@"arrow.up.right.square" withConfiguration:cfg];
    cell.iconView.tintColor=RSFBText();
    cell.titleLabel.text=[NSString stringWithFormat:@"Reel %@",vid];
    cell.titleLabel.textColor=RSFBText();
    NSString *modeText=hasDirect ? @"Phát riêng" : @"Mở FB";
    cell.subtitleLabel.text=whenText.length ? [NSString stringWithFormat:@"%@  •  %@  •  %@",timeText,whenText,modeText] : [NSString stringWithFormat:@"Đã xem đến %@  •  %@",timeText,modeText];
    cell.subtitleLabel.textColor=RSFBSubtext();
    cell.accessoryType=UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *entry=self.items[ip.row];
    NSString *vid=entry[@"id"];
    double seconds=[entry[@"seconds"] doubleValue];
    NSArray<NSURL *> *urls=urlsFromEntry(entry);
    [self dismissViewControllerAnimated:YES completion:^{
        if (urls.count) {
            RSReopenHistoryEntry(vid,urls,seconds,NO);
        } else {
            RSNotice(@"Mục cũ chưa lưu liên kết phát riêng. Xem lại vài giây để lưu đầy đủ.");
            openHistoryReel(vid,seconds);
        }
    }];
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style!=UITableViewCellEditingStyleDelete) return;
    [self.items removeObjectAtIndex:ip.row];
    [NSUserDefaults.standardUserDefaults setObject:self.items forKey:historyKey];
    [tv deleteRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
}
@end
UIViewController *RSHistoryController(void) {
    return [[RSHistoryViewController alloc] initWithStyle:UITableViewStyleGrouped];
}
void RSPlayerShown(UIViewController *vc) {
    if (!vc || !NSThread.isMainThread) return;
    RSPlaybackSession *s=state(vc);
    if (!s) {
        s=[RSPlaybackSession new];s.owner=vc;
        objc_setAssociatedObject(vc,&stateKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sessions addObject:s];
    }
    s.visible=YES;
}
void RSPlayerHidden(UIViewController *vc) {
    RSPlaybackSession *s=state(vc);
    [s save];[s releaseBackground];
    s.visible=NO;s.player=nil;s.clip=nil;
}
void RSPlayback(UIViewController *vc,id p,NSString *videoID,BOOL started) {
    if (!NSThread.isMainThread || !p || !vc) return;
    RSPlaybackSession *s=state(vc);
    if (!s.visible || s.returning) return;
    NSString *key=keyFor(p);
    if (!key || (videoID.length && ![videoID isEqual:key]) || !canChange(p)) return;
    double current=number(p,"currentVideoTime");
    if (s.player!=p || ![s.clip isEqual:key]) {
        [s releaseBackground];
        s.clip=key;s.player=p;s.lastRate=0;s.lastWrite=0;s.updatedAt=0;s.lastTime=0;
    } else if (!started && RSOn(@"auto") && !inResumeGrace() &&
               rsLooped(s.lastTime,current,number(p,"duration"),clockNow()-s.updatedAt)) {
        [s advance:p];
    }
    s.updatedAt=clockNow();s.lastTime=current;
    if (requested && clockNow()>requestExpires) requested=nil;
    if (requested || previousLaunch) restorePosition(s,requested ?: previousLaunch);
    [s configure];
    if (clockNow()-s.lastWrite>=2) [s save];
}

static void onEnd(UIViewController *vc,SEL cmd,id clip,id context,id p) {
    ((void(*)(id,SEL,id,id,id))finishedIMP)(vc,cmd,clip,context,p);
    if (NSThread.isMainThread) [state(vc) advance:p];
}
static void onLoop(UIViewController *vc,SEL cmd,id key,NSInteger index,id p) {
    ((void(*)(id,SEL,id,NSInteger,id))loopIMP)(vc,cmd,key,index,p);
    if (NSThread.isMainThread && [state(vc).clip isEqual:key]) [state(vc) advance:p];
}
// Facebook 579 TapScreenEdgeDirection enum (verified from FBSharedFramework):
//   0 = Forward (+10s, right edge)
//   1 = Rewind  (-10s, left edge)
//   2 = None    (center -> native double-tap-to-like!)
static void onMultiTap(id ctrl,SEL cmd,id arg1,UIGestureRecognizer *gesture) {
    NSInteger prior=rsForcedEdgeDir;
    if (RSOn(@"seek") && [gesture isKindOfClass:UIGestureRecognizer.class]) {
        UIView *v=gesture.view;
        if (v && v.bounds.size.width>=120) {
            CGFloat ratio=[gesture locationInView:v].x/v.bounds.size.width;
            if (ratio<0.30) rsForcedEdgeDir=1;      // Left 30% -> Rewind -10s
            else if (ratio>0.70) rsForcedEdgeDir=0; // Right 30% -> Forward +10s
            else rsForcedEdgeDir=2;                 // Center 40% -> Double-tap Like
        }
    }
    @try {
        if (multiTapIMP) ((void(*)(id,SEL,id,id))multiTapIMP)(ctrl,cmd,arg1,gesture);
    } @finally {
        rsForcedEdgeDir=prior;
    }
}
static NSInteger onDetermineDirection(id ctrl,SEL cmd,CGPoint location,BOOL isSponsored,BOOL isDoubleTap) {
    if (RSOn(@"seek") && rsForcedEdgeDir!=-1) {
        if (!isDoubleTap) return 2;
        if (!isSponsored) return rsForcedEdgeDir;
    }
    return determineDirIMP ? ((NSInteger(*)(id,SEL,CGPoint,BOOL,BOOL))determineDirIMP)(ctrl,cmd,location,isSponsored,isDoubleTap) : 2;
}
static BOOL onWithinRemaining(id ctrl,SEL cmd,NSInteger direction) {
    if (RSOn(@"seek") && (rsForcedEdgeDir==0 || rsForcedEdgeDir==1)) return NO;
    return withinRemIMP && ((BOOL(*)(id,SEL,NSInteger))withinRemIMP)(ctrl,cmd,direction);
}
static BOOL edge(id cls,SEL cmd,id session,id ads,BOOL live,BOOL sponsored){
    if (RSOn(@"seek") && !live && !sponsored) return YES;
    return ((BOOL(*)(id,SEL,id,id,BOOL,BOOL))edgeIMP)(cls,cmd,session,ads,live,sponsored);
}
static double jump(id cls,SEL cmd,double duration,id session){
    return RSOn(@"seek") ? 10.0 : ((double(*)(id,SEL,double,id))jumpIMP)(cls,cmd,duration,session);
}
static double minimum(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? 0.0 : ((double(*)(id,SEL,id))minIMP)(cls,cmd,session);
}
static double minimumRemaining(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? 0.0 : ((double(*)(id,SEL,id))minRemIMP)(cls,cmd,session);
}
static BOOL noWaitAnim(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? NO : (waitAnimIMP && ((BOOL(*)(id,SEL,id))waitAnimIMP)(cls,cmd,session));
}
static double noTapDelay(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? 0.0 : (delayTapIMP ? ((double(*)(id,SEL,id))delayTapIMP)(cls,cmd,session) : 0.0);
}
static BOOL edgeZone(id cls,SEL cmd,id session,CGPoint loc,id renderLoc,NSUInteger launchLoc,BOOL disableChaining){
    if (RSOn(@"seek") && rsForcedEdgeDir==2) return NO;
    if (RSOn(@"seek") && (rsForcedEdgeDir==0 || rsForcedEdgeDir==1)) return YES;
    return zoneIMP && ((BOOL(*)(id,SEL,id,CGPoint,id,NSUInteger,BOOL))zoneIMP)(cls,cmd,session,loc,renderLoc,launchLoc,disableChaining);
}
static BOOL noLike(id cls,SEL cmd,id session,id ads){
    // Never disable double-tap-to-like in the center! Left/right 30% seek and return early before like runs.
    if (RSOn(@"seek")) return NO;
    return ((BOOL(*)(id,SEL,id,id))likeIMP)(cls,cmd,session,ads);
}

static void pauseActiveSessions(void) {
    for (RSPlaybackSession *s in sessions.allObjects) {
        id p=s.player;
        if (!p) continue;
        if (RKMatch(p,"pauseFromCallsite:","v24@0:8@16"))
            ((void(*)(id,SEL,id))objc_msgSend)(p,sel_registerName("pauseFromCallsite:"),@"ReelKitSleepTimer");
    }
}
void RSSleepReset(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(),^{RSSleepReset();});
        return;
    }
    [sleepTimer invalidate]; sleepTimer=nil; deadline=nil;
    double minutes=RSNumber(@"timer");
    if (!isfinite(minutes) || minutes<=0) return;
    deadline=[NSDate dateWithTimeIntervalSinceNow:minutes*60.0];
    sleepTimer=[NSTimer scheduledTimerWithTimeInterval:minutes*60.0 repeats:NO block:^(NSTimer *t){
        sleepTimer=nil; deadline=nil;
        RSSet(@"timer",@0);
        pauseActiveSessions();
        [NSNotificationCenter.defaultCenter postNotificationName:@"RSSleepFired" object:nil];
        RSNotice(@"Hẹn giờ dừng đã hết. Đã tạm dừng video.");
    }];
    sleepTimer.tolerance=1.0;
}
static IMP fgUnifiedIMP;
static void restorePinnedIfNeeded(RSPlaybackSession *s,int attemptsLeft) {
    if (!s || !s.hasPinnedOffset || !s.visible || !RSOn(@"keepReels")) return;
    UIScrollView *scroll=obj(s.owner,"mainScrollView");
    if (![scroll isKindOfClass:UIScrollView.class] || !scroll.window) return;
    if (scroll.isDragging || scroll.isTracking || scroll.isDecelerating) {
        s.hasPinnedOffset=NO;
        return;
    }
    CGFloat maxY=MAX(0,scroll.contentSize.height-scroll.bounds.size.height+scroll.adjustedContentInset.bottom);
    CGFloat target=MAX(-scroll.adjustedContentInset.top,MIN(maxY,s.pinnedOffsetY));
    if (fabs(scroll.contentOffset.y-target)>scroll.bounds.size.height*0.35) {
        [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,target) animated:NO];
    }
    if (attemptsLeft>0) {
        __weak RSPlaybackSession *weak=s;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            restorePinnedIfNeeded(weak,attemptsLeft-1);
        });
    } else {
        s.hasPinnedOffset=NO;
    }
}
static void onUnifiedForeground(UIViewController *vc,SEL cmd) {
    RSPlaybackSession *s=state(vc);
    resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
    if (s && s.visible && RSOn(@"keepReels")) {
        UIScrollView *scroll=obj(vc,"mainScrollView");
        if ([scroll isKindOfClass:UIScrollView.class]) {
            if (!s.hasPinnedOffset) {
                s.pinnedOffsetY=scroll.contentOffset.y;
                s.hasPinnedOffset=YES;
            }
            restorePinnedIfNeeded(s,6);
        }
    }
    if (fgUnifiedIMP && !RSOn(@"keepReels")) ((void(*)(id,SEL))fgUnifiedIMP)(vc,cmd);
}
void RSInstallPlayback(void) {
    sessions=NSHashTable.weakObjectsHashTable;
    if (RSOn(@"resume")) {
        NSDictionary *saved=[NSUserDefaults.standardUserDefaults dictionaryForKey:savedKey];
        if ([saved isKindOfClass:NSDictionary.class]) previousLaunch=saved;
    }
    Class player=objc_getClass("FBVideoHomeUnifiedPlayerViewController");
    RKReplace(player,"didFinishPlaybackVideo:analyticsContext:playbackController:",
        "v40@0:8@16@24@32",(IMP)onEnd,&finishedIMP);
    RKReplace(player,"didBeginVideoOnLoopAutoplayWithVideoID:position:playbackController:",
        "v40@0:8@16q24@32",(IMP)onLoop,&loopIMP);
    RKReplace(player,"_willEnterForeground","v16@0:8",(IMP)onUnifiedForeground,&fgUnifiedIMP);
    Class shortsCtrl=objc_getClass("FBShortsViewerVideoPlayerComponentController");
    RKReplace(shortsCtrl,"handleMultiTap:tapGesture:",
        "v32@0:8@16@24",(IMP)onMultiTap,&multiTapIMP);
    RKReplace(shortsCtrl,"_determineTapScreenEdgeDirection:isSponsored:isDoubleTap:",
        "q40@0:8{CGPoint=dd}16B32B36",(IMP)onDetermineDirection,&determineDirIMP);
    RKReplace(shortsCtrl,"_screenEdgeTapIsWithinTimeRemaining:",
        "B24@0:8q16",(IMP)onWithinRemaining,&withinRemIMP);
    Class edgeMeta=object_getClass(objc_getClass("_TtC25FBShortsScreenEdgeHelpers25FBShortsTapScreenEdgeUtil"));
    RKReplace(edgeMeta,"doubleTapToForwardOrRewindEnabledWithSession:adsFragment:isLiveVideo:isSponsored:",
        "B40@0:8@16@24B32B36",(IMP)edge,&edgeIMP);
    RKReplace(edgeMeta,"getJumpDurationInSecondsWithDuration:session:",
        "d32@0:8d16@24",(IMP)jump,&jumpIMP);
    RKReplace(edgeMeta,"tapScreenEdgeMinimumVideoDurationWithSession:",
        "d24@0:8@16",(IMP)minimum,&minIMP);
    RKReplace(edgeMeta,"tapToForwardMinimumVideoTimeRemainingWithSession:",
        "d24@0:8@16",(IMP)minimumRemaining,&minRemIMP);
    RKReplace(edgeMeta,"tapScreenEdgeWaitForAnimationToCompleteWithSession:",
        "B24@0:8@16",(IMP)noWaitAnim,&waitAnimIMP);
    RKReplace(edgeMeta,"tapScreenEdgeDelaySubsequentTapSecondsWithSession:",
        "d24@0:8@16",(IMP)noTapDelay,&delayTapIMP);
    RKReplace(edgeMeta,"inTapScreenEdgeEligibilityZoneWithSession:location:renderLocation:launchLocation:disableChaining:",
        "B60@0:8@16{CGPoint=dd}24@40Q48B56",(IMP)edgeZone,&zoneIMP);
    RKReplace(edgeMeta,"tapScreenEdgeDisableDoubleTapLikeActionWithSession:adsFragment:",
        "B32@0:8@16@24",(IMP)noLike,&likeIMP);
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    void (^pinAndGuard)(NSNotification *)=^(NSNotification *note){
        resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
        BOOL becoming=[note.name isEqual:UIApplicationDidBecomeActiveNotification] ||
                      [note.name isEqual:UIApplicationWillEnterForegroundNotification];
        for (RSPlaybackSession *s in sessions.allObjects) {
            if (!s.visible) continue;
            UIScrollView *scroll=obj(s.owner,"mainScrollView");
            if (![scroll isKindOfClass:UIScrollView.class]) continue;
            if (!becoming) {
                s.pinnedOffsetY=scroll.contentOffset.y;
                s.hasPinnedOffset=YES;
            } else if (RSOn(@"keepReels") && s.hasPinnedOffset) {
                restorePinnedIfNeeded(s,6);
            }
        }
    };
    for (NSString *n in @[UIApplicationWillResignActiveNotification,UIApplicationDidEnterBackgroundNotification,
                          UIApplicationWillEnterForegroundNotification,UIApplicationDidBecomeActiveNotification]) {
        [nc addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:pinAndGuard];
    }
    [nc addObserverForName:RSChanged object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note){
        NSString *key=note.object;
        if ([@[@"speed",@"background",@"resume"] containsObject:key]) {
            for (RSPlaybackSession *s in sessions.allObjects) [s configure];
        }
    }];
}
