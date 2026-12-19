#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import "Studio.h"
#import "MiniPolicy.h"

static IMP oldProgress,oldStart,oldPull;
static NSMapTable<Class,NSValue *> *oldSelectMap,*oldPointMap,*oldTapMap;
static char sessionKey, ownerKey, pendingKey, historyOwnedKey;
static const char *pointMethod="_selectTabBarItemAtPointIfPossible:";
static const char *pointEncoding="v32@0:8{CGPoint=dd}16";
static NSArray<NSString *> *tabBarClassNames(void) {
    return @[@"FBTabBar",@"FBFloatingTabBar",@"FBNativeTabBar"];
}
static UIWindow *activeKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            UIWindowScene *ws=(UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) if (w.isKeyWindow && w.windowLevel==UIWindowLevelNormal) return w;
            for (UIWindow *w in ws.windows) if (w.windowLevel==UIWindowLevelNormal && !w.hidden) return w;
        }
    }
    return nil;
}
static BOOL isTabBarObject(id obj) {
    if (!obj) return NO;
    for (NSString *name in tabBarClassNames()) {
        Class c=objc_getClass(name.UTF8String);
        if (c && [obj isKindOfClass:c]) return YES;
    }
    return NO;
}
static IMP lookupIMP(NSMapTable<Class,NSValue *> *map,id obj) {
    Class c=object_getClass(obj);
    while (c) {
        NSValue *v=[map objectForKey:c];
        if (v) return (IMP)v.pointerValue;
        c=class_getSuperclass(c);
    }
    return NULL;
}
static double now(void) {return NSProcessInfo.processInfo.systemUptime;}
static id field(id obj,const char *name) {
    return RKMatch(obj,name,"@16@0:8")?((id(*)(id,SEL))objc_msgSend)(obj,sel_registerName(name)):nil;
}
static BOOL boolean(id obj,const char *name) {
    return RKMatch(obj,name,"B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(obj,sel_registerName(name));
}
static NSString *videoID(id value) {
    if ([value isKindOfClass:NSNumber.class]) value=[value stringValue];
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}
static BOOL sameTab(id a,id b) {
    if (!a || !b) return NO;
    if (a==b) return YES;
    id x=field(a,"identifier"), y=field(b,"identifier");
    return x && y && [x isEqual:y];
}
static BOOL hasPiP(void) {
    if (RKFallbackPiPIsActive()) return YES;
    id m=field(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),"shared");
    return boolean(m,"isPictureInPictureActive") || boolean(m,"isPictureInPictureCommitting") || boolean(m,"isAdBreakActive");
}
static NSURL *mediaURL(id value) {
    if ([value isKindOfClass:NSString.class]) value=[NSURL URLWithString:value];
    if (![value isKindOfClass:NSURL.class]) return nil;
    NSURL *url=value;
    return [url.scheme.lowercaseString isEqual:@"https"] && url.host.length ? url : nil;
}
static NSArray<NSURL *> *sources(id playback,id item) {
    NSMutableArray *urls=[NSMutableArray array];
    for (const char **p=(const char *[]){"SDPlaybackURL","HDPlaybackURL","HLSPlaybackURL",NULL}; *p;p++) {
        NSURL *url=mediaURL(field(item,*p));
        if (url && ![urls containsObject:url]) [urls addObject:url];
    }
    NSURL *url=mediaURL(field(playback,"playableURL"));
    if (url && ![urls containsObject:url] && ![url.pathExtension.lowercaseString isEqual:@"mpd"]) [urls addObject:url];
    AVPlayerLayer *layer=field(playback,"playerLayer");
    if ([layer isKindOfClass:AVPlayerLayer.class]) {
        AVURLAsset *asset=(AVURLAsset *)layer.player.currentItem.asset;
        if ([asset isKindOfClass:AVURLAsset.class] && (url=mediaURL(asset.URL)) && ![urls containsObject:url])
            [urls addObject:url];
    }
    return urls;
}

@interface RKMiniTile:UIView
@property(nonatomic,strong) UIActivityIndicatorView *spinner;
@property(nonatomic,strong) UIView *controlsOverlay;
@property(nonatomic,strong) UIButton *closeBtn;
@property(nonatomic,strong) UIButton *sound;
@property(nonatomic,strong) UIButton *playPause;
@property(nonatomic,strong) UIButton *seekBack;
@property(nonatomic,strong) UIButton *seekForward;
@property(nonatomic,strong) UIProgressView *progress;
@property(nonatomic,strong) UIView *scrubZone;
@end
@implementation RKMiniTile
+ (Class)layerClass {return AVPlayerLayer.class;}
@end

@interface RKMiniSession:NSObject
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic,weak) UIView *bar;
@property(nonatomic,weak) UIViewController *owner;
@property(nonatomic,weak) UIViewController *pushedOwner;
@property(nonatomic,weak) UIViewController *historyPoppingOwner;
@property(nonatomic,weak) UIViewController *historyUnderlyingVC;
@property(nonatomic,weak) id playback;
@property(nonatomic,strong) id origin;
@property(nonatomic,copy) NSString *clip,*resumeID;
@property(nonatomic,copy) NSArray<NSURL *> *urls;
@property(nonatomic,strong) AVPlayer *player;
@property(nonatomic,strong) RKMiniTile *tile;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSTimer *controlsTimer;
@property(nonatomic) NSUInteger index,generation;
@property(nonatomic) double seen,position,resumeTime,resumeAt,started,refreshUntil,leftAt,historyGuardUntil;
@property(nonatomic,copy) NSString *historyLaunchClip;
@property(nonatomic) double historyLaunchExpires;
@property(nonatomic) BOOL playing,muted,pausedByUser,controlsVisible,manual,restoring,visible,away,waiting,startedMini,poppedBack,historyPinned,standaloneHistory;
@property(nonatomic) CGFloat customWidth;
@property(nonatomic) CGPoint customCenter;
@property(nonatomic) BOOL hasCustomLayout;
- (void)restore;
- (void)clear;
- (void)finishReturn;
@end

static void clearHistoryPin(RKMiniSession *s) {
    s.historyPinned=NO;
    s.historyPoppingOwner=nil;
    s.historyUnderlyingVC=nil;
    s.historyGuardUntil=0;
}
void RKMiniAppear(UIViewController *vc);
static BOOL isHistoryOwned(UIViewController *vc, RKMiniSession *s) {
    if (!vc || !s) return NO;
    return objc_getAssociatedObject(vc,&historyOwnedKey)!=nil ||
           (s.historyLaunchClip.length && now()<=s.historyLaunchExpires && [s.historyLaunchClip isEqual:s.clip]);
}
static NSHashTable *mutedByHistory;
static void setMutedForHistory(id p, BOOL muted) {
    if (!p || !RKMatch(p, "setMuted:callsite:reason:", "v36@0:8B16@20@28")) return;
    ((void(*)(id,SEL,BOOL,id,id))objc_msgSend)(
        p, sel_registerName("setMuted:callsite:reason:"), muted, @"ReelKitHistoryMini", @"history_mini");
}
static void restoreHistoryMutedPlayers(void) {
    if (!mutedByHistory) return;
    NSArray *list;
    @synchronized(mutedByHistory) {
        list = mutedByHistory.allObjects;
        [mutedByHistory removeAllObjects];
    }
    for (id p in list) setMutedForHistory(p, NO);
}
static void silenceControllerForHistory(id p) {
    if (!p) return;
    if (!mutedByHistory) mutedByHistory = NSHashTable.weakObjectsHashTable;
    @synchronized(mutedByHistory) {
        [mutedByHistory addObject:p];
    }
    setMutedForHistory(p, YES);
    if (RKMatch(p, "pauseFromCallsite:", "v24@0:8@16"))
        ((void(*)(id,SEL,id))objc_msgSend)(p, sel_registerName("pauseFromCallsite:"), @"ReelKitHistoryMini");
}
static void pauseUnderlyingVideo(UIViewController *vc) {
    if (!vc) return;
    id p=field(vc,"videoPlaybackController");
    if (!p) {
        @try { p=[vc valueForKey:@"_videoPlaybackController"]; }
        @catch (NSException *exc) { p=nil; }
    }
    silenceControllerForHistory(p);
    id prior=nil;
    @try { prior=[vc valueForKey:@"_playbackControllerPlayingAtWillDisappear"]; }
    @catch (NSException *exc) { prior=nil; }
    if (prior && prior!=p) silenceControllerForHistory(prior);
}
static RKMiniSession *session(UIWindow *window,BOOL create) {
    if (!window) return nil;
    RKMiniSession *s=objc_getAssociatedObject(window,&sessionKey);
    if (!s && create) {
        s=[RKMiniSession new];s.window=window;
        objc_setAssociatedObject(window,&sessionKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return s;
}
static UIButton *button(UIView *view, NSString *icon,NSString *title,id target,SEL action) {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeCustom];
    b.accessibilityLabel=title;
    if (icon) {
        [b setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
        b.tintColor=UIColor.whiteColor; b.backgroundColor=[UIColor colorWithWhite:0 alpha:.52];
        b.layer.cornerRadius=17;
    }
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:b];return b;
}
@implementation RKMiniSession
- (instancetype)init {
    if ((self=[super init])) {
        NSNotificationCenter *n=NSNotificationCenter.defaultCenter;
        [n addObserver:self selector:@selector(pause:) name:UIApplicationWillResignActiveNotification object:nil];
        [n addObserver:self selector:@selector(resume:) name:UIApplicationDidBecomeActiveNotification object:nil];
        [n addObserver:self selector:@selector(loop:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
        [n addObserver:self selector:@selector(resetTile:) name:@"RSResetTile" object:nil];
        [n addObserver:self selector:@selector(sleepFired:) name:@"RSSleepFired" object:nil];
        NSDictionary *saved=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"ReelKit579.tile"];
        if ([saved isKindOfClass:NSDictionary.class] && [saved[@"w"] doubleValue]>0) {
            _customWidth=[saved[@"w"] doubleValue];
            _customCenter=CGPointMake([saved[@"x"] doubleValue],[saved[@"y"] doubleValue]);
            _hasCustomLayout=YES;
        }
    }
    return self;
}
- (void)resetTile:(NSNotification *)note {
    self.hasCustomLayout=NO;
    self.customWidth=0;
    self.customCenter=CGPointZero;
    [self layout];
}
- (void)sleepFired:(NSNotification *)note {
    if (!self.player) return;
    self.pausedByUser=YES;
    [self.player pause];
    [self updatePlayIcon];
}
- (void)saveTile {
    if (!self.hasCustomLayout) return;
    [NSUserDefaults.standardUserDefaults setObject:@{
        @"w":@(self.customWidth),@"x":@(self.customCenter.x),@"y":@(self.customCenter.y)
    } forKey:@"ReelKit579.tile"];
}
- (void)dealloc {[_timer invalidate];[_controlsTimer invalidate];[_player pause];[NSNotificationCenter.defaultCenter removeObserver:self];}
- (void)pause:(NSNotification *)note {[self.player pause]; self.tile.hidden=YES;}
- (void)resume:(NSNotification *)note {
    if (self.tile && self.away) {self.tile.hidden=NO; if (self.startedMini && !self.pausedByUser) [self.player play];}
}
- (void)loop:(NSNotification *)note {
    AVPlayer *p=self.player;
    if (!p || note.object!=p.currentItem) return;
    __weak typeof(self) weak=self;
    [p seekToTime:kCMTimeZero completionHandler:^(BOOL ok){
        if (ok && weak.player==p && !weak.tile.hidden && !weak.pausedByUser) [p play];
    }];
}
- (void)clear {
    self.generation++;
    [self.timer invalidate];self.timer=nil;
    [self.controlsTimer invalidate];self.controlsTimer=nil;
    [self.player pause];[(AVPlayerLayer *)self.tile.layer setPlayer:nil];
    [self.player replaceCurrentItemWithPlayerItem:nil];self.player=nil;
    [self.tile removeFromSuperview];self.tile=nil;
    self.waiting=NO;self.startedMini=NO;self.pausedByUser=NO;self.controlsVisible=NO;
}
- (void)close {
    UIViewController *under=self.historyUnderlyingVC;
    BOOL wasPinned=self.historyPinned;
    clearHistoryPin(self);
    restoreHistoryMutedPlayers();
    self.standaloneHistory=NO;
    self.historyLaunchClip=nil;
    self.away=NO;
    [self clear]; self.urls=nil;self.playing=NO;self.resumeID=nil;
    if (wasPinned && under && self.owner!=under) {
        self.owner=nil;
        if (under.viewIfLoaded.window) RKMiniAppear(under);
    }
}
- (void)scheduleHideControls {
    [self.controlsTimer invalidate];
    __weak typeof(self) weak=self;
    self.controlsTimer=[NSTimer scheduledTimerWithTimeInterval:3.0 repeats:NO block:^(NSTimer *t){
        [weak setControlsShown:NO animated:YES];
    }];
}
- (void)setControlsShown:(BOOL)shown animated:(BOOL)animated {
    self.controlsVisible=shown;
    [self.controlsTimer invalidate];
    self.controlsTimer=nil;
    UIView *overlay=self.tile.controlsOverlay;
    if (!overlay) return;
    if (shown) {
        overlay.hidden=NO;
        overlay.userInteractionEnabled=YES;
        [self scheduleHideControls];
    }
    void (^apply)(void)=^{ overlay.alpha=shown?1.0:0.0; };
    void (^done)(BOOL)=^(BOOL finished){
        if (!self.controlsVisible) {
            overlay.hidden=YES;
            overlay.userInteractionEnabled=NO;
        }
    };
    if (animated) [UIView animateWithDuration:0.18 animations:apply completion:done];
    else { apply(); done(YES); }
}
- (void)toggleControls {
    [self setControlsShown:!self.controlsVisible animated:YES];
}
- (void)mute {
    self.muted=!self.muted;self.player.muted=self.muted;
    [self updateIcon];
    if (self.controlsVisible) [self scheduleHideControls];
}
- (void)togglePlay {
    AVPlayer *p=self.player;
    if (!p || !self.startedMini) return;
    self.pausedByUser=!self.pausedByUser;
    if (self.pausedByUser) [p pause];
    else [p play];
    [self updatePlayIcon];
    if (self.controlsVisible) [self scheduleHideControls];
}
- (void)seekBy:(double)delta {
    AVPlayer *p=self.player;
    if (!p || !self.startedMini) return;
    double length=CMTimeGetSeconds(p.currentItem.duration);
    if (!isfinite(length) || length<=0) return;
    double current=RKTime(CMTimeGetSeconds(p.currentTime),self.position);
    double target=MAX(0,MIN(MAX(0,length-0.3),current+delta));
    self.position=target;
    self.tile.progress.progress=target/length;
    [p seekToTime:CMTimeMakeWithSeconds(target,600) toleranceBefore:CMTimeMake(1,10) toleranceAfter:CMTimeMake(1,10)];
    if (self.controlsVisible) [self scheduleHideControls];
}
- (void)seekBack10 { [self seekBy:-10.0]; }
- (void)seekForward10 { [self seekBy:10.0]; }
- (void)updatePlayIcon {
    [self.tile.playPause setImage:[UIImage systemImageNamed:self.pausedByUser?@"play.fill":@"pause.fill"]
                         forState:UIControlStateNormal];
    self.tile.playPause.accessibilityLabel=self.pausedByUser?@"Phát":@"Tạm dừng";
}
- (void)handlePan:(UIPanGestureRecognizer *)g {
    UIWindow *w=self.window; RKMiniTile *tile=self.tile;
    if (!w || !tile) return;
    CGPoint t=[g translationInView:w];
    [g setTranslation:CGPointZero inView:w];
    if (!self.hasCustomLayout) {
        self.customWidth=tile.bounds.size.width;
        self.customCenter=tile.center;
        self.hasCustomLayout=YES;
    }
    self.customCenter=CGPointMake(self.customCenter.x+t.x,self.customCenter.y+t.y);
    [self layout];
    if (g.state==UIGestureRecognizerStateEnded || g.state==UIGestureRecognizerStateCancelled) [self saveTile];
}
- (void)handlePinch:(UIPinchGestureRecognizer *)g {
    UIWindow *w=self.window; RKMiniTile *tile=self.tile;
    if (!w || !tile) return;
    if (!self.hasCustomLayout) {
        self.customWidth=tile.bounds.size.width;
        self.customCenter=tile.center;
        self.hasCustomLayout=YES;
    }
    self.customWidth=MAX(92,MIN(260,self.customWidth*g.scale));
    g.scale=1;
    [self layout];
    if (g.state==UIGestureRecognizerStateEnded || g.state==UIGestureRecognizerStateCancelled) [self saveTile];
}
- (void)handleScrub:(UIGestureRecognizer *)g {
    AVPlayer *p=self.player;
    UIView *z=self.tile.scrubZone;
    if (!p || !z || !self.startedMini) return;
    double length=CMTimeGetSeconds(p.currentItem.duration);
    if (!isfinite(length) || length<=0) return;
    CGFloat x=MAX(0,MIN(z.bounds.size.width,[g locationInView:z].x));
    double target=(x/MAX(1,z.bounds.size.width))*length;
    self.position=target;
    self.tile.progress.progress=target/length;
    [p seekToTime:CMTimeMakeWithSeconds(target,600) toleranceBefore:CMTimeMake(1,10) toleranceAfter:CMTimeMake(1,10)];
}
- (void)updateIcon {
    [self.tile.sound setImage:[UIImage systemImageNamed:self.muted?@"speaker.slash.fill":@"speaker.wave.2.fill"]
                      forState:UIControlStateNormal];
    self.tile.sound.accessibilityLabel=self.muted?@"Bật tiếng":@"Tắt tiếng";
}
- (void)layout {
    UIWindow *w=self.window; RKMiniTile *tile=self.tile;
    if (!w || !tile) return;
    CGRect safe=UIEdgeInsetsInsetRect(w.bounds,w.safeAreaInsets);
    CGFloat bottom=CGRectGetMaxY(safe)-54;
    if (self.bar.window==w && !self.bar.hidden) {
        CGRect frame=[self.bar convertRect:self.bar.bounds toView:w];
        if (CGRectGetMinY(frame)>CGRectGetMidY(safe) && CGRectGetMinY(frame)<=CGRectGetMaxY(safe))
            bottom=CGRectGetMinY(frame);
    }
    CGFloat maxW=MIN(260,MIN(safe.size.width*0.62,(bottom-safe.origin.y-16)*9/16));
    CGFloat width=floor(MIN(158,MIN(safe.size.width*0.36,(bottom-safe.origin.y-24)*9/16)));
    if (self.hasCustomLayout && self.customWidth>0) width=floor(MIN(maxW,self.customWidth));
    width=MAX(92,width);
    CGFloat height=floor(width*16/9);
    CGFloat x=CGRectGetMaxX(safe)-width-12;
    CGFloat y=bottom-height-10;
    if (self.hasCustomLayout) {
        x=MAX(safe.origin.x+6,MIN(CGRectGetMaxX(safe)-width-6,self.customCenter.x-width/2));
        y=MAX(safe.origin.y+6,MIN(bottom-height-6,self.customCenter.y-height/2));
        self.customCenter=CGPointMake(x+width/2,y+height/2);
        self.customWidth=width;
    }
    tile.frame=CGRectMake(x,y,width,height);
    tile.spinner.center=CGPointMake(width/2,height/2);
    tile.progress.frame=CGRectMake(0,height-5,width,4);
    tile.scrubZone.frame=CGRectMake(0,height-24,width,24);
    tile.controlsOverlay.frame=tile.bounds;
    CGFloat btn=MAX(26,MIN(34,floor((width-24)/3.2)));
    CGFloat centerBtn=MIN(42,btn+6);
    CGFloat gap=MAX(4,MIN(10,floor((width-btn*2-centerBtn)/4)));
    CGFloat cy=floor(height*0.5);
    tile.playPause.frame=CGRectMake(floor((width-centerBtn)/2),floor(cy-centerBtn/2),centerBtn,centerBtn);
    tile.playPause.layer.cornerRadius=centerBtn/2;
    tile.seekBack.frame=CGRectMake(CGRectGetMinX(tile.playPause.frame)-gap-btn,floor(cy-btn/2),btn,btn);
    tile.seekBack.layer.cornerRadius=btn/2;
    tile.seekForward.frame=CGRectMake(CGRectGetMaxX(tile.playPause.frame)+gap,floor(cy-btn/2),btn,btn);
    tile.seekForward.layer.cornerRadius=btn/2;
    tile.closeBtn.frame=CGRectMake(width-36,6,30,30);
    tile.closeBtn.layer.cornerRadius=15;
    tile.sound.frame=CGRectMake(6,6,30,30);
    tile.sound.layer.cornerRadius=15;
}
- (void)next {
    if (self.index>=self.urls.count) {
        [self.tile.spinner stopAnimating];
        self.startedMini=NO;self.waiting=NO;
        [self.player pause];self.player=nil;
        [(AVPlayerLayer *)self.tile.layer setPlayer:nil];
        UILabel *message=[UILabel new];message.text=@"Chạm để trở lại\nReel đang xem";
        message.font=[UIFont systemFontOfSize:13 weight:UIFontWeightMedium];message.numberOfLines=2;
        message.textColor=UIColor.whiteColor;message.textAlignment=NSTextAlignmentCenter;
        message.frame=self.tile.bounds;message.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        [self.tile addSubview:message];return;
    }
    self.waiting=NO; self.startedMini=NO; self.started=now();
    [self.tile.spinner startAnimating];
    [self.player pause];
    self.player=[AVPlayer playerWithURL:self.urls[self.index++]];
    self.player.muted=self.muted;
    ((AVPlayerLayer *)self.tile.layer).player=self.player;
}
- (void)tick {
    if (!self.window || !self.away || hasPiP()) {[self clear];return;}
    if (self.tile.hidden) { self.started=now();return; }
    [self layout];
    if (!self.player) return;
    AVPlayer *p=self.player; AVPlayerItem *item=p.currentItem;
    if (item.status==AVPlayerItemStatusFailed || p.status==AVPlayerStatusFailed ||
        (!self.startedMini && now()-self.started>7)) { [self next]; return; }
    if (item.status!=AVPlayerItemStatusReadyToPlay) return;
    double length=CMTimeGetSeconds(item.duration);
    if (!self.startedMini && !self.waiting) {
        double t=self.position;
        if (isfinite(length) && length>0 && t>=length) t=fmod(t,length);
        self.waiting=YES;
        __weak typeof(self) weak=self;
        [p seekToTime:CMTimeMakeWithSeconds(t,600) toleranceBefore:CMTimeMake(1,10)
          toleranceAfter:CMTimeMake(1,10) completionHandler:^(BOOL ok){
            RKMiniSession *s=weak;if (!s || s.player!=p) return;
            if (!ok) { [s next];return; }
            s.waiting=NO;s.startedMini=YES;
            if (!s.tile.hidden) [p play];
        }];
    }
    if (self.startedMini && ((AVPlayerLayer *)self.tile.layer).readyForDisplay) {
        [self.tile.spinner stopAnimating];
        self.position=RKTime(CMTimeGetSeconds(p.currentTime),self.position);
        if (isfinite(length) && length>0) self.tile.progress.progress=self.position/length;
    }
}
- (void)show {
    if (RSSplitIsActive()) return;
    UIWindow *w=self.window ?: activeKeyWindow();
    if (!self.away || self.tile || !w || w.windowScene.activationState!=UISceneActivationStateForegroundActive) return;
    self.window=w;
    if (!self.poppedBack && !self.pushedOwner && self.bar && sameTab(field(self.bar,"selectedItem"),self.origin)) return;
    BOOL enabled=RSOn(@"mini");
    if (!RKCanFloat(self.playing,hasPiP(),enabled,self.clip.length>0,now()-self.seen)) return;
    RKMiniTile *v=[RKMiniTile new];self.tile=v;
    v.backgroundColor=[UIColor colorWithWhite:.07 alpha:1];v.layer.cornerRadius=15;
    v.layer.masksToBounds=YES;v.layer.borderColor=[UIColor colorWithWhite:1 alpha:.24].CGColor;v.layer.borderWidth=1;
    ((AVPlayerLayer *)v.layer).videoGravity=AVLayerVideoGravityResizeAspect;
    v.spinner=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    v.spinner.color=UIColor.whiteColor;[v addSubview:v.spinner];
    v.progress=[UIProgressView new];v.progress.progressTintColor=UIColor.whiteColor;[v addSubview:v.progress];
    v.scrubZone=[UIView new];v.scrubZone.backgroundColor=UIColor.clearColor;[v addSubview:v.scrubZone];
    UITapGestureRecognizer *scrubTap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleScrub:)];
    [v.scrubZone addGestureRecognizer:scrubTap];
    UIPanGestureRecognizer *scrubPan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleScrub:)];
    [v.scrubZone addGestureRecognizer:scrubPan];
    v.controlsOverlay=[[UIView alloc] initWithFrame:v.bounds];
    v.controlsOverlay.backgroundColor=[UIColor colorWithWhite:0 alpha:.36];
    v.controlsOverlay.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    v.controlsOverlay.alpha=0;
    v.controlsOverlay.hidden=YES;
    v.controlsOverlay.userInteractionEnabled=NO;
    [v addSubview:v.controlsOverlay];
    v.closeBtn=button(v.controlsOverlay,@"xmark",@"Đóng trình phát nhỏ",self,@selector(close));
    v.sound=button(v.controlsOverlay,@"speaker.slash.fill",@"Âm thanh",self,@selector(mute));
    v.seekBack=button(v.controlsOverlay,@"gobackward.10",@"Tua lùi 10 giây",self,@selector(seekBack10));
    v.playPause=button(v.controlsOverlay,@"pause.fill",@"Tạm dừng",self,@selector(togglePlay));
    v.seekForward=button(v.controlsOverlay,@"goforward.10",@"Tua tới 10 giây",self,@selector(seekForward10));
    v.userInteractionEnabled=YES;
    [w addSubview:v];[self layout];
    [v bringSubviewToFront:v.controlsOverlay];
    [v bringSubviewToFront:v.progress];
    [v bringSubviewToFront:v.scrubZone];
    // Double-tap anywhere on Mini Player returns to the Reel; single-tap toggles controls!
    UITapGestureRecognizer *doubleTap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(restore)];
    doubleTap.numberOfTapsRequired=2;
    [v addGestureRecognizer:doubleTap];
    UITapGestureRecognizer *singleTap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleControls)];
    singleTap.numberOfTapsRequired=1;
    [singleTap requireGestureRecognizerToFail:doubleTap];
    [v addGestureRecognizer:singleTap];
    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [v addGestureRecognizer:pan];
    UIPinchGestureRecognizer *pinch=[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handlePinch:)];
    [v addGestureRecognizer:pinch];
    if (self.historyPinned && self.historyUnderlyingVC) pauseUnderlyingVideo(self.historyUnderlyingVC);
    [self updateIcon]; [self updatePlayIcon]; self.index=0;
    __weak typeof(self) weak=self;
    self.timer=[NSTimer scheduledTimerWithTimeInterval:.24 repeats:YES block:^(NSTimer *t){[weak tick];}];
    [self next];
    v.alpha=0;[UIView animateWithDuration:.18 animations:^{v.alpha=1;}];
}
- (void)restore {
    // 0. Standalone History Reel mini player reopens our isolated History player!
    if (self.standaloneHistory && self.clip.length && self.urls.count) {
        NSString *clip=self.clip;
        NSArray<NSURL *> *urls=self.urls;
        double pos=self.startedMini?RKTime(CMTimeGetSeconds(self.player.currentTime),self.position):self.position;
        BOOL muted=self.muted;
        clearHistoryPin(self);
        restoreHistoryMutedPlayers();
        self.standaloneHistory=NO;
        self.away=NO;
        [self clear];
        self.urls=nil;
        self.playing=NO;
        RSReopenHistoryEntry(clip,urls,pos,muted);
        return;
    }
    // 1. If we pushed a Profile or sub-screen on top of the Reel VC, pop right back to it!
    UIViewController *pushed=self.pushedOwner;
    if (pushed && pushed.navigationController && [pushed.navigationController.viewControllers containsObject:pushed]) {
        self.resumeID=self.clip;
        self.resumeTime=self.startedMini?RKTime(CMTimeGetSeconds(self.player.currentTime),self.position):self.position;
        self.resumeAt=now();
        self.pushedOwner=nil;
        [self clear];
        [pushed.navigationController popToViewController:pushed animated:YES];
        return;
    }
    // 2. If we left via tab switch, restore the originating tab on whichever tab bar class is active.
    UIView *bar=self.bar;
    if (!self.poppedBack && bar.window && self.origin) {
        id target=nil;
        NSArray *items=field(bar,"items");
        if ([items isKindOfClass:NSArray.class]) {
            for (id it in items) if (sameTab(it,self.origin)) {target=it;break;}
        }
        if (target && RKMatch(bar,pointMethod,pointEncoding) &&
            RKMatch(bar,"viewOfTabBarItem:","@24@0:8@16") &&
            RKMatch(bar,"tabBarItemAtPoint:","@32@0:8{CGPoint=dd}16")) {
            UIView *v=((id(*)(id,SEL,id))objc_msgSend)(bar,sel_registerName("viewOfTabBarItem:"),target);
            if ([v isKindOfClass:UIView.class] && v.window==bar.window) {
                CGPoint pt=[v convertPoint:CGPointMake(CGRectGetMidX(v.bounds),CGRectGetMidY(v.bounds)) toView:bar];
                id hit=((id(*)(id,SEL,CGPoint))objc_msgSend)(bar,sel_registerName("tabBarItemAtPoint:"),pt);
                if (sameTab(hit,target)) {
                    self.restoring=YES;
                    @try { ((void(*)(id,SEL,CGPoint))objc_msgSend)(bar,sel_registerName(pointMethod),pt); }
                    @finally {self.restoring=NO;}
                    return;
                }
            }
        }
        if (target && RKMatch(bar,"setSelectedItem:fromInternalSource:","v28@0:8@16B24")) {
            self.restoring=YES;
            @try {
                ((void(*)(id,SEL,id,BOOL))objc_msgSend)(bar,sel_registerName("setSelectedItem:fromInternalSource:"),target,NO);
            } @finally {self.restoring=NO;}
            return;
        }
    }
    // 3. Fallback (Saved Reels Back, History Reels Back, or unhookable tab bar): reopen via deep link.
    if (self.clip.length) {
        NSString *clip=self.clip;
        BOOL wasHistory=self.historyPinned;
        self.resumeID=clip;
        clearHistoryPin(self);
        self.historyLaunchClip=wasHistory?clip:nil;
        self.historyLaunchExpires=wasHistory?(now()+20.0):0;
        self.resumeTime=self.startedMini?RKTime(CMTimeGetSeconds(self.player.currentTime),self.position):self.position;
        self.resumeAt=now();
        UIApplication *app=UIApplication.sharedApplication;
        id delegate=app.delegate;
        SEL open=sel_registerName("application:openURL:options:");
        NSURL *url=[NSURL URLWithString:[@"fb://shorts?id=" stringByAppendingString:clip]];
        if (RKMatch(delegate,"application:openURL:options:","B40@0:8@16@24@32")) {
            ((BOOL(*)(id,SEL,id,id,id))objc_msgSend)(delegate,open,app,url,@{});
            [self clear];
        }
    }
}
- (void)finishReturn {
    if (!self.visible || self.away || !self.owner.viewIfLoaded.window) return;
    if (self.refreshUntil>now()) {
        self.refreshUntil=0;self.resumeID=nil;
        const char *pull="performPullToRefresh";
        if (RKMatch(self.owner,pull,"v16@0:8"))
            ((void(*)(id,SEL))objc_msgSend)(self.owner,sel_registerName(pull));
        return;
    }
    if (!self.resumeID || !self.playback) return;
    id item=field(self.playback,"currentVideoPlaybackItem");
    NSString *actual=videoID(field(item,"videoID"));
    BOOL same=[self.resumeID isEqual:actual] && [self.clip isEqual:actual];
    if (!RKMayResume(same,self.resumeTime,now()-self.resumeAt)) {
        if (now()-self.resumeAt>=7) self.resumeID=nil;
        return;
    }
    if (RKMatch(self.playback,"scrubToPlaybackTime:","v24@0:8d16")) {
        self.resumeID=nil;
        ((void(*)(id,SEL,double))objc_msgSend)(self.playback,sel_registerName("scrubToPlaybackTime:"),self.resumeTime);
    }
}
- (void)record:(id)playback identifier:(id)identifier {
    if (self.away || !playback || !self.visible) return;
    id item=field(playback,"currentVideoPlaybackItem");
    NSString *key=videoID(field(item,"videoID")) ?: videoID(identifier);
    if (!key || (videoID(identifier) && ![videoID(identifier) isEqual:key])) return;
    BOOL different=![self.clip isEqual:key] || self.playback!=playback;
    if (different || !self.urls.count) {
        self.urls=sources(playback,item);
        self.position=0;
    }
    self.clip=key; self.playback=playback;
    self.seen=now();self.playing=YES;self.muted=boolean(playback,"mute");
    if (RKMatch(playback,"currentVideoTime","d16@0:8"))
        self.position=RKTime(((double(*)(id,SEL))objc_msgSend)(playback,sel_registerName("currentVideoTime")),self.position);
    if (self.historyLaunchClip.length && now()<=self.historyLaunchExpires && [self.historyLaunchClip isEqual:key] && self.owner) {
        objc_setAssociatedObject(self.owner,&historyOwnedKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.historyLaunchClip=nil;
    }
    if (self.resumeID) [self finishReturn];
}
- (void)leave {
    self.away=YES;self.leftAt=now();self.refreshUntil=0;self.resumeID=nil;
    id p=self.playback;
    if (p && [self.clip isEqual:videoID(field(field(p,"currentVideoPlaybackItem"),"videoID"))]) {
        if (RKMatch(p,"currentVideoTime","d16@0:8"))
            self.position=RKTime(((double(*)(id,SEL))objc_msgSend)(p,sel_registerName("currentVideoTime")),self.position);
        if (boolean(p,"isPlaying")) { self.seen=now();self.playing=YES; }
        else if (now()-self.seen>1) self.playing=NO;
        if (!self.urls.count) self.urls=sources(p,field(p,"currentVideoPlaybackItem"));
        self.muted=boolean(p,"mute");
    } else if (p && field(p,"currentVideoPlaybackItem")) {
        self.playing=NO;self.clip=nil;
    }
    NSUInteger token=++self.generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (token==self.generation && self.away && !sameTab(field(self.bar,"selectedItem"),self.origin)
            && (!self.visible || !self.owner.viewIfLoaded.window)) [self show];
    });
}
- (void)back:(BOOL)reload {
    if (!self.away) return;
    self.away=NO;
    self.poppedBack=NO;
    self.pushedOwner=nil;
    clearHistoryPin(self);
    if (!reload && self.clip && self.tile) {
        self.resumeID=self.clip;self.resumeAt=now();
        self.resumeTime=self.startedMini?RKTime(CMTimeGetSeconds(self.player.currentTime),self.position):self.position;
    } else self.resumeID=nil;
    self.refreshUntil=reload?now()+3:0;
    [self clear];self.urls=nil;self.playing=NO;
    self.playback=nil;
    if (self.visible) dispatch_async(dispatch_get_main_queue(),^{[self finishReturn];});
}
@end

static UIView *findBar(UIView *v,int depth) {
    if (!v || depth>32 || v.hidden || v.alpha<.01) return nil;
    if (isTabBarObject(v) && field(v,"selectedItem")) return v;
    for (UIView *sub in v.subviews.reverseObjectEnumerator) {
        UIView *result=findBar(sub,depth+1);
        if (result) return result;
    }
    return nil;
}
static __weak RKMiniSession *lastSession;
BOOL RKCurrentReelInfo(NSString **clipOut, NSArray<NSURL *> **urlsOut, double *posOut, id *playbackOut, UIWindow **windowOut) {
    RKMiniSession *s=lastSession ?: session(activeKeyWindow(),NO);
    if (!s || (!s.urls.count && !s.playback)) return NO;
    id p=s.playback;
    if (p) {
        id item=field(p,"currentVideoPlaybackItem");
        if (item) {
            NSArray<NSURL *> *fresh=sources(p,item);
            if (fresh.count) s.urls=fresh;
        }
        if (RKMatch(p,"currentVideoTime","d16@0:8"))
            s.position=RKTime(((double(*)(id,SEL))objc_msgSend)(p,sel_registerName("currentVideoTime")),s.position);
    }
    if (clipOut) *clipOut=s.clip;
    if (urlsOut) *urlsOut=s.urls;
    if (posOut) *posOut=s.position;
    if (playbackOut) *playbackOut=p;
    if (windowOut) *windowOut=s.window ?: activeKeyWindow();
    return s.urls.count>0;
}
NSArray<NSURL *> *RKExtractReelURLs(id playback) {
    if (!playback) return @[];
    id item=field(playback,"currentVideoPlaybackItem");
    return sources(playback,item);
}
void RKStartHistoryMiniPlayer(NSString *clip, NSArray<NSURL *> *urls, double seconds, BOOL muted) {
    if (!clip.length || !urls.count || !RSOn(@"mini")) return;
    UIWindow *w=activeKeyWindow();
    if (!w) return;
    RKMiniSession *s=session(w,YES);
    if (!s) return;
    lastSession=s;
    UIViewController *priorOwner=s.owner;
    id priorPlayback=s.playback;
    if (priorPlayback) silenceControllerForHistory(priorPlayback);
    if (priorOwner) {
        s.historyUnderlyingVC=priorOwner;
        pauseUnderlyingVideo(priorOwner);
    }
    [s clear];
    s.window=w;
    s.owner=nil;
    s.visible=NO;
    s.playback=nil;
    s.clip=clip;
    s.urls=urls;
    s.position=isfinite(seconds)&&seconds>=0?seconds:0;
    s.muted=muted;
    s.playing=YES;
    s.seen=now();
    s.away=YES;
    s.poppedBack=YES;
    s.pushedOwner=nil;
    s.historyPinned=YES;
    s.standaloneHistory=YES;
    s.historyLaunchClip=nil;
    [s show];
}
void RKMarkHistoryLaunch(NSString *videoID) {
    if (!videoID.length) return;
    RKMiniSession *s=lastSession ?: session(activeKeyWindow(),YES);
    if (!s) return;
    s.historyLaunchClip=videoID;
    s.historyLaunchExpires=now()+20.0;
}
BOOL RKIsHistoryMiniPinnedFor(UIViewController *vc) {
    if (!vc) return NO;
    UIWindow *w=vc.viewIfLoaded.window ?: activeKeyWindow();
    RKMiniSession *s=session(w,NO) ?: lastSession;
    if (!s) return NO;
    if (s.standaloneHistory && s.historyPinned && (s.away || s.tile)) return YES;
    if (s.owner==vc) return NO;
    return (s.historyPinned && (s.away || s.tile)) ||
           (s.historyPoppingOwner && s.historyPoppingOwner!=vc && s.historyGuardUntil>now());
}
static RKMiniSession *ownerSession(UIViewController *vc);
void RKMiniWillDisappear(UIViewController *vc) {
    if (RSSplitIsActive()) return;
    RKMiniSession *s=ownerSession(vc);
    if (!s || vc.presentedViewController || !RSOn(@"mini") || hasPiP()) return;
    if (!isHistoryOwned(vc,s)) return;
    if (!vc.isMovingFromParentViewController && !vc.isBeingDismissed) return;
    id p=s.playback;
    if (p) {
        id item=field(p,"currentVideoPlaybackItem");
        NSString *liveID=videoID(field(item,"videoID"));
        if (!liveID || [s.clip isEqual:liveID]) {
            if (RKMatch(p,"currentVideoTime","d16@0:8"))
                s.position=RKTime(((double(*)(id,SEL))objc_msgSend)(p,sel_registerName("currentVideoTime")),s.position);
            if (item) {
                NSArray<NSURL *> *fresh=sources(p,item);
                if (fresh.count) s.urls=fresh;
            }
            s.muted=boolean(p,"mute");
        }
    }
    if (!s.clip.length || !s.urls.count) return;
    s.historyPoppingOwner=vc;
    s.historyGuardUntil=now()+2.0;
    s.seen=now();
    s.playing=YES;
    id<UIViewControllerTransitionCoordinator> coord=vc.transitionCoordinator;
    if (coord) {
        __weak typeof(s) weakS=s;
        __weak UIViewController *weakVC=vc;
        [coord notifyWhenInteractionChangesUsingBlock:^(id<UIViewControllerTransitionCoordinatorContext> ctx){
            if (ctx.isCancelled && weakS && weakS.historyPoppingOwner==weakVC) {
                weakS.historyPoppingOwner=nil;
                weakS.historyGuardUntil=0;
            }
        }];
    }
}
void RKMiniAppear(UIViewController *vc) {
    if (RSSplitIsActive()) return;
    UIWindow *w=vc.viewIfLoaded.window ?: activeKeyWindow();
    RKMiniSession *s=session(w,YES);
    if (!s) return;
    lastSession=s;
    // Cancelled interactive pop back to the History Reel itself.
    if (s.historyPoppingOwner==vc) {
        s.historyPoppingOwner=nil;
        s.historyGuardUntil=0;
    }
    // Backing out of a History Reel exposes the underlying Reels tab or News Feed.
    // Keep the pinned History Mini Player alive and silence the underlying player.
    if ((s.standaloneHistory || s.owner!=vc) && ((s.historyPinned && (s.away || s.tile)) ||
                        (s.historyPoppingOwner && s.historyGuardUntil>now()))) {
        s.historyUnderlyingVC=vc;
        pauseUnderlyingVideo(vc);
        if (s.tile) [w bringSubviewToFront:s.tile];
        return;
    }
    if (s.away) [s back:NO];
    if (s.owner!=vc) {s.origin=nil;s.bar=nil;s.urls=nil;s.clip=nil;s.playing=NO;s.playback=nil;s.pushedOwner=nil;s.poppedBack=NO;}
    s.owner=vc; s.visible=YES;
    objc_setAssociatedObject(vc,&ownerKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSHashTable *pending=objc_getAssociatedObject(vc,&pendingKey);
    id candidate=pending.anyObject;
    if (candidate && boolean(candidate,"isPlaying")) [s record:candidate identifier:nil];
    objc_setAssociatedObject(vc,&pendingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *bar=findBar(s.window,0);
    if (bar) {s.bar=bar;s.origin=field(bar,"selectedItem");}
    dispatch_async(dispatch_get_main_queue(),^{if (s.owner==vc) [s finishReturn];});
}
static RKMiniSession *ownerSession(UIViewController *vc) {
    RKMiniSession *s=objc_getAssociatedObject(vc,&ownerKey);
    return s.owner==vc?s:nil;
}
void RKMiniDisappear(UIViewController *vc) {
    if (RSSplitIsActive()) return;
    RKMiniSession *s=ownerSession(vc);
    if (!s) return;
    s.visible=NO;
    objc_setAssociatedObject(vc,&pendingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIWindow *w=vc.viewIfLoaded.window ?: s.window ?: activeKeyWindow();
    if (w) s.window=w;
    if (s.away) {
        dispatch_async(dispatch_get_main_queue(),^{if (s.away && !s.visible) [s show];});
        return;
    }
    // Universal foreground disappearance handler:
    // covers FBTabBar / FBFloatingTabBar / FBNativeTabBar tab switches,
    // Back from Saved Reels, Back/dismiss from History Reels, and pushing a Profile page.
    if (vc.presentedViewController || !RSOn(@"mini") || hasPiP()) return;
    if (!w || w.windowScene.activationState!=UISceneActivationStateForegroundActive) return;
    id p=s.playback;
    if (p) {
        id item=field(p,"currentVideoPlaybackItem");
        NSString *liveID=videoID(field(item,"videoID"));
        if (!liveID || [s.clip isEqual:liveID]) {
            if (RKMatch(p,"currentVideoTime","d16@0:8"))
                s.position=RKTime(((double(*)(id,SEL))objc_msgSend)(p,sel_registerName("currentVideoTime")),s.position);
            if (item) {
                NSArray<NSURL *> *fresh=sources(p,item);
                if (fresh.count) s.urls=fresh;
            }
            s.muted=boolean(p,"mute");
        }
    }
    BOOL fromHistory=isHistoryOwned(vc,s) || s.historyPoppingOwner==vc;
    if (!s.clip.length || !s.urls.count || (!fromHistory && !s.playing && now()-s.seen>=45)) return;
    objc_setAssociatedObject(vc,&historyOwnedKey,nil,OBJC_ASSOCIATION_ASSIGN);
    if (fromHistory) {
        s.historyPinned=YES;
        s.historyPoppingOwner=nil;
        s.historyGuardUntil=0;
        s.historyLaunchClip=nil;
    }
    BOOL pushedOver=!fromHistory && vc.navigationController &&
                    [vc.navigationController.viewControllers containsObject:vc] &&
                    vc.navigationController.topViewController!=vc;
    s.pushedOwner=pushedOver?vc:nil;
    s.poppedBack=!pushedOver;
    s.away=YES;
    s.leftAt=now();
    s.seen=now();
    s.playing=YES;
    NSUInteger token=++s.generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        UIWindow *active=s.window ?: activeKeyWindow();
        if (token==s.generation && s.away && (!s.visible || s.historyPinned) && !hasPiP() &&
            active.windowScene.activationState==UISceneActivationStateForegroundActive) {
            [s show];
        }
    });
}
static void progress(UIViewController *vc,SEL cmd,id vid,double percent,double time,id context,id p,id manager) {
    ((void(*)(id,SEL,id,double,double,id,id,id))oldProgress)(vc,cmd,vid,percent,time,context,p,manager);
    if (![NSThread isMainThread]) return;
    if (RKIsHistoryMiniPinnedFor(vc)) {
        silenceControllerForHistory(p);
        pauseUnderlyingVideo(vc);
        return;
    }
    RKMiniSession *s=ownerSession(vc);
    if (!s) {
        RKMiniSession *live=session(vc.viewIfLoaded.window ?: activeKeyWindow(),NO) ?: lastSession;
        NSString *key=videoID(field(field(p,"currentVideoPlaybackItem"),"videoID")) ?: videoID(vid);
        if (live && live.historyLaunchClip.length && now()<=live.historyLaunchExpires && [live.historyLaunchClip isEqual:key])
            objc_setAssociatedObject(vc,&historyOwnedKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (s.visible && !s.away) {
        if (s.playback!=p || now()-s.seen>.35 || s.resumeID || ![s.clip isEqual:videoID(vid)])
            [s record:p identifier:vid];
        RSRememberMedia(vc,p);
        RSVideoAppearance(p);
        RSPlayback(vc,p,videoID(vid),NO);
    }
}
static void started(UIViewController *vc,SEL cmd,id video,NSInteger position,id analytics,id p) {
    ((void(*)(id,SEL,id,NSInteger,id,id))oldStart)(vc,cmd,video,position,analytics,p);
    if (![NSThread isMainThread]) return;
    if (RKIsHistoryMiniPinnedFor(vc)) {
        silenceControllerForHistory(p);
        pauseUnderlyingVideo(vc);
        return;
    }
    RKMiniSession *s=ownerSession(vc);
    if (p && !s) {
        RKMiniSession *live=session(vc.viewIfLoaded.window ?: activeKeyWindow(),NO) ?: lastSession;
        NSString *key=videoID(field(field(p,"currentVideoPlaybackItem"),"videoID"));
        if (live && live.historyLaunchClip.length && now()<=live.historyLaunchExpires && [live.historyLaunchClip isEqual:key])
            objc_setAssociatedObject(vc,&historyOwnedKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (p && (!s.visible || s.away)) {
        NSHashTable *pending=[NSHashTable weakObjectsHashTable];
        [pending addObject:p];
        objc_setAssociatedObject(vc,&pendingKey,pending,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        [s record:p identifier:nil];
        RSRememberMedia(vc,p);
        RSVideoAppearance(p);
        RSPlayback(vc,p,nil,YES);
    }
}
static void pull(UIViewController *vc,SEL cmd) {
    RKMiniSession *s=ownerSession(vc);
    s.resumeID=nil;s.refreshUntil=0;s.playing=NO;s.clip=nil;s.urls=nil;
    ((void(*)(id,SEL))oldPull)(vc,cmd);
}
static void point(UIView *bar,SEL cmd,CGPoint at) {
    IMP orig=lookupIMP(oldPointMap,bar);
    RKMiniSession *s=session(bar.window ?: activeKeyWindow(),NO);
    BOOL previous=s.manual;s.manual=!s.restoring;
    @try { if (orig) ((void(*)(id,SEL,CGPoint))orig)(bar,cmd,at); }
    @finally {s.manual=previous;}
}
static void floatingTap(UIView *bar,SEL cmd,id gesture) {
    IMP orig=lookupIMP(oldTapMap,bar);
    RKMiniSession *s=session(bar.window ?: activeKeyWindow(),NO);
    BOOL previous=s.manual;s.manual=!s.restoring;
    @try { if (orig) ((void(*)(id,SEL,id))orig)(bar,cmd,gesture); }
    @finally {s.manual=previous;}
}
static void selected(UIView *bar,SEL cmd,id item,BOOL internal) {
    IMP orig=lookupIMP(oldSelectMap,bar);
    RKMiniSession *s=session(bar.window ?: activeKeyWindow(),NO);
    if (s && s.historyPinned) {
        if (orig) ((void(*)(id,SEL,id,BOOL))orig)(bar,cmd,item,internal);
        return;
    }
    id before=field(bar,"selectedItem");
    if (s && s.visible && !s.away && !s.origin && before) {s.bar=bar;s.origin=before;}
    BOOL known=s && s.origin && before && item && (s.bar==bar || !s.bar.window);
    RKRoute route=RKDecide(known,sameTab(before,s.origin),sameTab(item,s.origin),s.manual,s.restoring);
    if (known) s.bar=bar;
    if (route==RKLeave && s.visible && !s.away) [s leave];
    if (orig) ((void(*)(id,SEL,id,BOOL))orig)(bar,cmd,item,internal);
    if (!sameTab(field(bar,"selectedItem"),item)) {
        if (route==RKLeave) [s back:NO];
        return;
    }
    if (route==RKReload || route==RKRestore) [s back:route==RKReload];
}
void RKInstallMini(Class player) {
    NSPointerFunctionsOptions ko=NSPointerFunctionsOpaqueMemory|NSPointerFunctionsOpaquePersonality;
    oldSelectMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    oldPointMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    oldTapMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    for (NSString *name in tabBarClassNames()) {
        Class tabs=objc_getClass(name.UTF8String);
        if (!tabs) continue;
        IMP saved=NULL;
        if (RKReplace(tabs,"setSelectedItem:fromInternalSource:","v28@0:8@16B24",(IMP)selected,&saved) && saved)
            [oldSelectMap setObject:[NSValue valueWithPointer:saved] forKey:tabs];
        saved=NULL;
        if (RKReplace(tabs,pointMethod,pointEncoding,(IMP)point,&saved) && saved)
            [oldPointMap setObject:[NSValue valueWithPointer:saved] forKey:tabs];
        saved=NULL;
        if (RKReplace(tabs,"handleTap:","v24@0:8@16",(IMP)floatingTap,&saved) && saved)
            [oldTapMap setObject:[NSValue valueWithPointer:saved] forKey:tabs];
    }
    RKReplace(player,"currentProgressOfVideoPlaybackWithVideoID:percentCompleted:videoTimestamp:analyticsContext:playbackController:videoViewManager:",
        "v64@0:8@16d24d32@40@48@56",(IMP)progress,&oldProgress);
    RKReplace(player,"didStartPlaybackForVideo:position:analyticsContext:playbackController:",
        "v48@0:8@16q24@32@40",(IMP)started,&oldStart);
    RKReplace(player,"didPullToRefresh","v16@0:8",(IMP)pull,&oldPull);
}
