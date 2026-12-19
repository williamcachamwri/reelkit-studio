#import "Studio.h"
#import "SplitRules.h"
#import <objc/message.h>

static NSString *const splitRatioKey = @"ReelKit579.splitRatio";
static NSString *const splitReelsTopKey = @"ReelKit579.splitReelsTop";
static NSString *const splitCallsite = @"ReelKitSplit";
static const CGFloat splitDividerHeight = 30.0;

static IMP origSetContentIMP, origEvictIMP, origEvictStaleIMP, origSetMutedIMP;
static __weak UIViewController *cachedTabHost;
static __weak UIViewController *cachedHomeVC;
static __weak UIViewController *cachedReelsVC;
static NSHashTable *playbackRegistry;
static NSHashTable *mutedBySplit;
static BOOL reelsAudioFocused = YES;
static BOOL splitTransitioning = NO;

@class RSSplitViewController;
static __weak RSSplitViewController *activeSplitVC;

static id field(id obj, const char *name) {
    return RKMatch(obj, name, "@16@0:8") ? ((id(*)(id, SEL))objc_msgSend)(obj, sel_registerName(name)) : nil;
}
static BOOL viewContainsClass(UIViewController *vc, Class target, int depth) {
    if (!vc || !target || depth > 16) return NO;
    if ([vc isKindOfClass:target]) return YES;
    for (UIViewController *child in vc.childViewControllers) {
        if (viewContainsClass(child, target, depth + 1)) return YES;
    }
    return NO;
}
static UIViewController *tabRoot(UIViewController *vc) {
    if ([vc isKindOfClass:UINavigationController.class]) {
        return ((UINavigationController *)vc).viewControllers.firstObject ?: vc;
    }
    return vc;
}
// Returns 1 for Home, 2 for Reels, 0 for other/unknown.
static int classifyTabVC(UIViewController *vc) {
    if (!vc) return 0;
    UIViewController *root = tabRoot(vc);
    Class homeCls = objc_getClass("FBNewsFeedViewController");
    Class homeBoxCls = objc_getClass("FBNewsFeedViewControllerContainer");
    Class reelsCls = objc_getClass("FBVideoHomeUnifiedPlayerViewController");
    Class videoCls = objc_getClass("FBVideoHomeViewController");
    BOOL isHome = viewContainsClass(root, homeCls, 0) || viewContainsClass(root, homeBoxCls, 0);
    BOOL isReels = viewContainsClass(root, reelsCls, 0) || viewContainsClass(root, videoCls, 0);
    if (isHome && !isReels) return 1;
    if (isReels && !isHome) return 2;
    return 0;
}
static void rememberTabVC(UIViewController *vc) {
    int kind = classifyTabVC(vc);
    if (kind == 1) cachedHomeVC = vc;
    else if (kind == 2) cachedReelsVC = vc;
}
static id sectionManagerFromHost(UIViewController *host) {
    UIViewController *tabVC = field(host, "tabBarViewController");
    if (!tabVC) return nil;
    @try {
        Ivar iv = class_getInstanceVariable(object_getClass(tabVC), "_appSectionManager");
        if (iv) return object_getIvar(tabVC, iv);
    } @catch (NSException *exc) {
    }
    return nil;
}
static NSUInteger fillTabsFromSectionManager(UIViewController *host) {
    id mgr = sectionManagerFromHost(host);
    if (!mgr) return 0;
    NSArray *tabs = field(mgr, "availableTabs") ?: field(mgr, "tabs");
    if (![tabs isKindOfClass:NSArray.class]) return 0;
    id defTab = field(mgr, "defaultTab");
    if (!cachedHomeVC && defTab && RKMatch(mgr, "viewControllersForAppSection:", "@24@0:8@16")) {
        NSArray *vcs = ((id(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("viewControllersForAppSection:"), defTab);
        if ([vcs isKindOfClass:NSArray.class] && vcs.firstObject && [vcs.firstObject isKindOfClass:UIViewController.class]) {
            UIViewController *cand = vcs.firstObject;
            if (classifyTabVC(cand) == 1 || classifyTabVC(cand) == 0) cachedHomeVC = cand;
        }
    }
    for (id item in tabs) {
        if (RKMatch(mgr, "viewControllersForAppSection:", "@24@0:8@16")) {
            NSArray *vcs = ((id(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("viewControllersForAppSection:"), item);
            if ([vcs isKindOfClass:NSArray.class]) {
                for (id cand in vcs) {
                    if ([cand isKindOfClass:UIViewController.class]) rememberTabVC(cand);
                }
            }
        }
        id bid = field(item, "bookmarkID");
        if (bid && RKMatch(mgr, "viewControllerForBookmark:", "@24@0:8@16")) {
            id cand = ((id(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("viewControllerForBookmark:"), bid);
            if ([cand isKindOfClass:UIViewController.class]) rememberTabVC(cand);
        }
    }
    return tabs.count;
}
static UIWindow *activeKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive && [scene isKindOfClass:UIWindowScene.class]) {
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow && w.windowLevel == UIWindowLevelNormal) return w;
            }
        }
    }
    return nil;
}
static UIViewController *findTabHost(UIViewController *root, int depth) {
    if (!root || depth > 16) return nil;
    Class cls = objc_getClass("FBTabBarAndContentViewController");
    if (cls && [root isKindOfClass:cls]) return root;
    for (UIViewController *child in root.childViewControllers) {
        UIViewController *hit = findTabHost(child, depth + 1);
        if (hit) return hit;
    }
    return nil;
}
static void applyMuteDirect(id ctrl, BOOL muted) {
    if (!ctrl || !RKMatch(ctrl, "setMuted:callsite:reason:", "v36@0:8B16@20@28")) return;
    if (origSetMutedIMP) {
        ((void(*)(id, SEL, BOOL, id, id))origSetMutedIMP)(ctrl, sel_registerName("setMuted:callsite:reason:"), muted, splitCallsite, @"split_audio_focus");
    } else {
        ((void(*)(id, SEL, BOOL, id, id))objc_msgSend)(ctrl, sel_registerName("setMuted:callsite:reason:"), muted, splitCallsite, @"split_audio_focus");
    }
}
static void detachChildVC(UIViewController *child) {
    if (!child || !child.parentViewController) return;
    [child willMoveToParentViewController:nil];
    [child.viewIfLoaded removeFromSuperview];
    [child removeFromParentViewController];
}
static void attachChildVC(UIViewController *parent, UIViewController *child, UIView *container) {
    if (!parent || !child || !container) return;
    detachChildVC(child);
    [parent addChildViewController:child];
    UIView *v = child.view;
    v.translatesAutoresizingMaskIntoConstraints = YES;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    v.frame = container.bounds;
    [container addSubview:v];
    [child didMoveToParentViewController:parent];
}

@interface RSSplitViewController : UIViewController
@property(nonatomic, weak) UIViewController *tabHost;
@property(nonatomic, strong) UIViewController *homeVC;
@property(nonatomic, strong) UIViewController *reelsVC;
@property(nonatomic, weak) UIViewController *origContentVC;
@property(nonatomic, weak) UIView *origContentSuperview;
@property(nonatomic) CGRect origContentFrame;
@property(nonatomic, weak) UIViewController *origHomeParent;
@property(nonatomic, weak) UIViewController *origReelsParent;
@property(nonatomic) UIEdgeInsets origHomeInsets;
@property(nonatomic) UIEdgeInsets origReelsInsets;
@property(nonatomic, strong) UIView *topPane;
@property(nonatomic, strong) UIView *bottomPane;
@property(nonatomic, strong) UIView *dividerBar;
@property(nonatomic, strong) UIView *grabPill;
@property(nonatomic, strong) UIButton *swapBtn;
@property(nonatomic, strong) UIButton *audioBtn;
@property(nonatomic, strong) UIButton *closeBtn;
@property(nonatomic, strong) UILabel *paneLabel;
@property(nonatomic) double ratio;
@property(nonatomic) BOOL reelsOnTop;
@property(nonatomic) BOOL closing;
- (int)paneOwnerForController:(id)ctrl;
- (void)applyAudioFocus;
@end

@implementation RSSplitViewController
- (UIStatusBarStyle)preferredStatusBarStyle {
    return (self.reelsOnTop || self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark)
        ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSNumber *savedRatio = [defaults objectForKey:splitRatioKey];
    self.ratio = [savedRatio isKindOfClass:NSNumber.class] ? rsSplitClampRatio(savedRatio.doubleValue) : 0.48;
    NSNumber *savedTop = [defaults objectForKey:splitReelsTopKey];
    self.reelsOnTop = [savedTop isKindOfClass:NSNumber.class] ? savedTop.boolValue : YES;

    self.topPane = [UIView new];
    self.topPane.clipsToBounds = YES;
    self.topPane.backgroundColor = UIColor.blackColor;
    [self.view addSubview:self.topPane];

    self.bottomPane = [UIView new];
    self.bottomPane.clipsToBounds = YES;
    self.bottomPane.backgroundColor = RSFBSurface();
    [self.view addSubview:self.bottomPane];

    self.dividerBar = [UIView new];
    self.dividerBar.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.96];
    self.dividerBar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    self.dividerBar.layer.borderWidth = 0.5;
    [self.view addSubview:self.dividerBar];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDividerPan:)];
    [self.dividerBar addGestureRecognizer:pan];

    self.grabPill = [UIView new];
    self.grabPill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.42];
    self.grabPill.layer.cornerRadius = 2.0;
    self.grabPill.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dividerBar addSubview:self.grabPill];

    self.swapBtn = [self barButton:@"arrow.up.arrow.down" label:@"Đổi chỗ Reels và Home" action:@selector(swapPanes)];
    self.audioBtn = [self barButton:@"speaker.wave.2.fill" label:@"Chuyển ưu tiên âm thanh" action:@selector(toggleAudioFocus)];
    self.closeBtn = [self barButton:@"xmark" label:@"Đóng chế độ chia đôi" action:@selector(closeSplit)];

    self.paneLabel = [UILabel new];
    self.paneLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    self.paneLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.78];
    self.paneLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dividerBar addSubview:self.paneLabel];

    [self.dividerBar addSubview:self.swapBtn];
    [self.dividerBar addSubview:self.audioBtn];
    [self.dividerBar addSubview:self.closeBtn];

    [NSLayoutConstraint activateConstraints:@[
        [self.swapBtn.leadingAnchor constraintEqualToAnchor:self.dividerBar.leadingAnchor constant:10],
        [self.swapBtn.centerYAnchor constraintEqualToAnchor:self.dividerBar.centerYAnchor],
        [self.swapBtn.widthAnchor constraintEqualToConstant:34],
        [self.swapBtn.heightAnchor constraintEqualToConstant:28],

        [self.audioBtn.leadingAnchor constraintEqualToAnchor:self.swapBtn.trailingAnchor constant:6],
        [self.audioBtn.centerYAnchor constraintEqualToAnchor:self.dividerBar.centerYAnchor],
        [self.audioBtn.widthAnchor constraintEqualToConstant:34],
        [self.audioBtn.heightAnchor constraintEqualToConstant:28],

        [self.paneLabel.leadingAnchor constraintEqualToAnchor:self.audioBtn.trailingAnchor constant:4],
        [self.paneLabel.centerYAnchor constraintEqualToAnchor:self.dividerBar.centerYAnchor],

        [self.grabPill.centerXAnchor constraintEqualToAnchor:self.dividerBar.centerXAnchor],
        [self.grabPill.centerYAnchor constraintEqualToAnchor:self.dividerBar.centerYAnchor],
        [self.grabPill.widthAnchor constraintEqualToConstant:36],
        [self.grabPill.heightAnchor constraintEqualToConstant:4],

        [self.closeBtn.trailingAnchor constraintEqualToAnchor:self.dividerBar.trailingAnchor constant:-10],
        [self.closeBtn.centerYAnchor constraintEqualToAnchor:self.dividerBar.centerYAnchor],
        [self.closeBtn.widthAnchor constraintEqualToConstant:34],
        [self.closeBtn.heightAnchor constraintEqualToConstant:28],
    ]];

    self.origHomeInsets = self.homeVC.additionalSafeAreaInsets;
    self.origReelsInsets = self.reelsVC.additionalSafeAreaInsets;
    [self mountPanes];
    [self refreshChrome];
    [self applyAudioFocus];
}
- (UIButton *)barButton:(NSString *)symbol label:(NSString *)label action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
    [b setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
    b.tintColor = UIColor.whiteColor;
    b.accessibilityLabel = label;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)mountPanes {
    UIViewController *topVC = self.reelsOnTop ? self.reelsVC : self.homeVC;
    UIViewController *botVC = self.reelsOnTop ? self.homeVC : self.reelsVC;
    topVC.additionalSafeAreaInsets = UIEdgeInsetsZero;
    botVC.additionalSafeAreaInsets = UIEdgeInsetsZero;
    attachChildVC(self, topVC, self.topPane);
    attachChildVC(self, botVC, self.bottomPane);
    [self.view bringSubviewToFront:self.dividerBar];
}
- (void)refreshChrome {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
    [self.audioBtn setImage:[UIImage systemImageNamed:@"speaker.wave.2.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    self.paneLabel.text = reelsAudioFocused ? @"Reels" : @"Home";
    self.audioBtn.accessibilityValue = reelsAudioFocused ? @"Đang mở tiếng Reels" : @"Đang mở tiếng Home";
    [self setNeedsStatusBarAppearanceUpdate];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize sz = self.view.bounds.size;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    double topY = 0, topH = 0, divY = 0, botY = 0, botH = 0;
    if (!rsSplitLayout(sz.height, safe.top, safe.bottom, splitDividerHeight, self.ratio, &topY, &topH, &divY, &botY, &botH)) return;
    self.topPane.frame = CGRectMake(0, topY, sz.width, topH);
    self.dividerBar.frame = CGRectMake(0, divY, sz.width, splitDividerHeight);
    self.bottomPane.frame = CGRectMake(0, botY, sz.width, botH);
    UIViewController *topVC = self.reelsOnTop ? self.reelsVC : self.homeVC;
    UIViewController *botVC = self.reelsOnTop ? self.homeVC : self.reelsVC;
    if (topVC.viewIfLoaded) topVC.viewIfLoaded.frame = self.topPane.bounds;
    if (botVC.viewIfLoaded) botVC.viewIfLoaded.frame = self.bottomPane.bounds;
}
- (void)handleDividerPan:(UIPanGestureRecognizer *)g {
    CGFloat y = [g locationInView:self.view].y;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    self.ratio = rsSplitRatioFromTouch(y, self.view.bounds.size.height, safe.top, safe.bottom, splitDividerHeight);
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        [NSUserDefaults.standardUserDefaults setDouble:self.ratio forKey:splitRatioKey];
    }
}
- (void)swapPanes {
    self.reelsOnTop = !self.reelsOnTop;
    [NSUserDefaults.standardUserDefaults setBool:self.reelsOnTop forKey:splitReelsTopKey];
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        [self mountPanes];
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
        [self refreshChrome];
    } completion:nil];
}
// Returns 1 if controller renders inside Home pane, 2 inside Reels pane, 0 otherwise.
- (int)paneOwnerForController:(id)ctrl {
    UIView *v = field(ctrl, "videoView");
    if (![v isKindOfClass:UIView.class]) return 0;
    UIView *homeRoot = self.homeVC.viewIfLoaded;
    UIView *reelsRoot = self.reelsVC.viewIfLoaded;
    UIView *cur = v;
    int depth = 0;
    while (cur && depth < 40) {
        if (homeRoot && cur == homeRoot) return 1;
        if (reelsRoot && cur == reelsRoot) return 2;
        cur = cur.superview;
        depth++;
    }
    return 0;
}
- (void)applyAudioFocus {
    NSArray *ctrls;
    @synchronized(playbackRegistry) {
        ctrls = playbackRegistry.allObjects;
    }
    for (id ctrl in ctrls) {
        int owner = [self paneOwnerForController:ctrl];
        if (owner == 1) {
            if (reelsAudioFocused) {
                @synchronized(playbackRegistry) { [mutedBySplit addObject:ctrl]; }
                applyMuteDirect(ctrl, YES);
            } else {
                BOOL wasMuted = NO;
                @synchronized(playbackRegistry) {
                    wasMuted = [mutedBySplit containsObject:ctrl];
                    if (wasMuted) [mutedBySplit removeObject:ctrl];
                }
                if (wasMuted) applyMuteDirect(ctrl, NO);
            }
        } else if (owner == 2) {
            if (!reelsAudioFocused) {
                @synchronized(playbackRegistry) { [mutedBySplit addObject:ctrl]; }
                applyMuteDirect(ctrl, YES);
            } else {
                BOOL wasMuted = NO;
                @synchronized(playbackRegistry) {
                    wasMuted = [mutedBySplit containsObject:ctrl];
                    if (wasMuted) [mutedBySplit removeObject:ctrl];
                }
                if (wasMuted) applyMuteDirect(ctrl, NO);
            }
        }
    }
}
- (void)toggleAudioFocus {
    reelsAudioFocused = !reelsAudioFocused;
    [self refreshChrome];
    [self applyAudioFocus];
}
- (void)restoreOriginalTabs {
    NSArray *mutedList;
    @synchronized(playbackRegistry) {
        mutedList = mutedBySplit.allObjects;
        [mutedBySplit removeAllObjects];
    }
    for (id ctrl in mutedList) {
        applyMuteDirect(ctrl, NO);
    }

    UIViewController *home = self.homeVC;
    UIViewController *reels = self.reelsVC;
    UIViewController *host = self.tabHost;
    UIViewController *origContent = self.origContentVC;
    UIViewController *origHomeParent = self.origHomeParent;
    UIViewController *origReelsParent = self.origReelsParent;

    detachChildVC(home);
    detachChildVC(reels);
    home.additionalSafeAreaInsets = self.origHomeInsets;
    reels.additionalSafeAreaInsets = self.origReelsInsets;

    if (host) {
        UIViewController *toRestore = (origContent == home || origContent == reels) ? origContent : (home ?: origContent);
        if (toRestore && origSetContentIMP) {
            ((void(*)(id, SEL, id))origSetContentIMP)(host, sel_registerName("setContentViewController:"), toRestore);
        }
        // Facebook's setter may early-return when _contentViewController pointer is unchanged.
        if (toRestore && !toRestore.parentViewController) {
            UIView *slot = self.origContentSuperview ?: host.viewIfLoaded;
            if (slot) {
                attachChildVC(host, toRestore, slot);
                if (!CGRectIsEmpty(self.origContentFrame) && slot == self.origContentSuperview) {
                    toRestore.viewIfLoaded.frame = self.origContentFrame;
                }
            }
        }
        [host.viewIfLoaded setNeedsLayout];
        [host.viewIfLoaded layoutIfNeeded];
    }
    if (origHomeParent && origHomeParent != host && !home.parentViewController && origHomeParent.viewIfLoaded) {
        attachChildVC(origHomeParent, home, origHomeParent.viewIfLoaded);
    }
    if (origReelsParent && origReelsParent != host && !reels.parentViewController && origReelsParent.viewIfLoaded) {
        attachChildVC(origReelsParent, reels, origReelsParent.viewIfLoaded);
    }
    self.homeVC = nil;
    self.reelsVC = nil;
}
- (void)closeSplit {
    if (self.closing) return;
    self.closing = YES;
    splitTransitioning = YES;
    activeSplitVC = nil;
    [self restoreOriginalTabs];
    [self dismissViewControllerAnimated:YES completion:^{
        splitTransitioning = NO;
    }];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!self.closing && (self.isBeingDismissed || !self.presentingViewController)) {
        self.closing = YES;
        activeSplitVC = nil;
        [self restoreOriginalTabs];
        splitTransitioning = NO;
    }
}
@end

BOOL RSSplitIsActive(void) {
    return activeSplitVC != nil || splitTransitioning;
}
static void onSetContentVC(UIViewController *host, SEL cmd, UIViewController *content) {
    cachedTabHost = host;
    if (RSSplitIsActive() && !splitTransitioning) {
        RSSplitViewController *s = activeSplitVC;
        if (s && (content == s.homeVC || content == s.reelsVC)) return;
    }
    if (content) rememberTabVC(content);
    if (origSetContentIMP) ((void(*)(id, SEL, id))origSetContentIMP)(host, cmd, content);
}
static void onEvictTabs(id mgr, SEL cmd) {
    if (RSSplitIsActive()) return;
    if (origEvictIMP) ((void(*)(id, SEL))origEvictIMP)(mgr, cmd);
}
static void onEvictStale(id mgr, SEL cmd) {
    if (RSSplitIsActive()) return;
    if (origEvictStaleIMP) ((void(*)(id, SEL))origEvictStaleIMP)(mgr, cmd);
}
static void onSetMuted(id ctrl, SEL cmd, BOOL muted, id callsite, id reason) {
    if (ctrl && playbackRegistry) {
        @synchronized(playbackRegistry) {
            [playbackRegistry addObject:ctrl];
        }
    }
    if (activeSplitVC && !splitTransitioning && !muted && ![callsite isEqual:splitCallsite]) {
        int owner = NSThread.isMainThread ? [activeSplitVC paneOwnerForController:ctrl] : 0;
        BOOL shouldMute = (owner == 1 && reelsAudioFocused) || (owner == 2 && !reelsAudioFocused);
        if (shouldMute) {
            @synchronized(playbackRegistry) {
                [mutedBySplit addObject:ctrl];
            }
            muted = YES;
        }
    }
    if (origSetMutedIMP) ((void(*)(id, SEL, BOOL, id, id))origSetMutedIMP)(ctrl, cmd, muted, callsite, reason);
}
void RSPresentSplit(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ RSPresentSplit(); });
        return;
    }
    if (RSSplitIsActive()) return;
    UIWindow *w = activeKeyWindow();
    UIViewController *host = cachedTabHost ?: findTabHost(w.rootViewController, 0);
    if (!host) {
        RSNotice(@"Chưa tìm thấy khung tab chính của Facebook.");
        return;
    }
    cachedTabHost = host;
    UIViewController *origContent = field(host, "contentViewController");
    if (origContent) rememberTabVC(origContent);
    NSUInteger tabCount = 0;
    if (!cachedHomeVC || !cachedReelsVC) tabCount = fillTabsFromSectionManager(host);

    UIViewController *home = cachedHomeVC;
    UIViewController *reels = cachedReelsVC;
    if (!home) {
        RSNotice([NSString stringWithFormat:@"Chưa lấy được tab Trang chủ (%lu tab). Hãy mở Trang chủ 1 lần rồi thử lại.", (unsigned long)tabCount]);
        return;
    }
    if (!reels) {
        RSNotice([NSString stringWithFormat:@"Chưa lấy được tab Reels (%lu tab). Hãy mở tab Reels 1 lần rồi thử lại.", (unsigned long)tabCount]);
        return;
    }
    if (home == reels) {
        RSNotice(@"Không tách được riêng hai tab Home và Reels.");
        return;
    }
    if (host.presentedViewController) {
        RSNotice(@"Đóng cửa sổ đang mở rồi thử lại chia đôi.");
        return;
    }

    reelsAudioFocused = YES;
    RSSplitViewController *split = [RSSplitViewController new];
    split.tabHost = host;
    split.homeVC = home;
    split.reelsVC = reels;
    split.origContentVC = origContent;
    split.origContentSuperview = origContent.viewIfLoaded.superview;
    split.origContentFrame = origContent.viewIfLoaded ? origContent.viewIfLoaded.frame : CGRectZero;
    split.origHomeParent = home.parentViewController;
    split.origReelsParent = reels.parentViewController;
    split.modalPresentationStyle = UIModalPresentationFullScreen;
    activeSplitVC = split;
    [host presentViewController:split animated:YES completion:nil];
}
void RSInstallSplit(void) {
    playbackRegistry = NSHashTable.weakObjectsHashTable;
    mutedBySplit = NSHashTable.weakObjectsHashTable;
    RKReplace(objc_getClass("FBTabBarAndContentViewController"),
        "setContentViewController:", "v24@0:8@16", (IMP)onSetContentVC, &origSetContentIMP);
    Class secMgr = objc_getClass("FBAppSectionManager");
    RKReplace(secMgr, "_evictTabViewControllers", "v16@0:8", (IMP)onEvictTabs, &origEvictIMP);
    RKReplace(secMgr, "evictStaleViewControllers", "v16@0:8", (IMP)onEvictStale, &origEvictStaleIMP);
    RKReplace(objc_getClass("FBVideoPlaybackController"),
        "setMuted:callsite:reason:", "v36@0:8B16@20@28", (IMP)onSetMuted, &origSetMutedIMP);
}
