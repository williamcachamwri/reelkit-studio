#import "Studio.h"
#import "SplitRules.h"
#import <objc/message.h>

static NSString *const splitRatioKey = @"ReelKit579.splitRatio";
static NSString *const splitReelsTopKey = @"ReelKit579.splitReelsTop";
static NSString *const splitCallsite = @"ReelKitSplit";
static const CGFloat splitDividerHeight = 30.0;

static IMP origSetContentIMP, origEvictIMP, origEvictStaleIMP, origSetMutedIMP;
static IMP origNewsAppearIMP, origVideoHomeAppearIMP;
static __weak UIViewController *cachedTabHost;
static __weak UIViewController *cachedHomeVC;
static __weak UIViewController *cachedHomeLeafVC;
static __weak UIViewController *cachedReelsVC;
static __weak UIViewController *cachedReelsLeafVC;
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
static BOOL vcContainsVC(UIViewController *ancestor, UIViewController *target, int depth) {
    if (!ancestor || !target || depth > 18) return NO;
    if (ancestor == target) return YES;
    for (UIViewController *child in ancestor.childViewControllers) {
        if (vcContainsVC(child, target, depth + 1)) return YES;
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
    if (![vc isKindOfClass:UIViewController.class]) return;
    int kind = classifyTabVC(vc);
    if (kind == 1) cachedHomeVC = vc;
    else if (kind == 2) cachedReelsVC = vc;
}
static void collectVCObject(id obj) {
    if ([obj isKindOfClass:UIViewController.class]) {
        rememberTabVC((UIViewController *)obj);
    } else if ([obj isKindOfClass:NSArray.class] || [obj isKindOfClass:NSOrderedSet.class]) {
        for (id item in obj) {
            if ([item isKindOfClass:UIViewController.class]) rememberTabVC((UIViewController *)item);
        }
    }
}
static void scanDictIvar(id mgr, const char *ivarName) {
    if (!mgr) return;
    @try {
        Ivar iv = class_getInstanceVariable(object_getClass(mgr), ivarName);
        if (!iv) return;
        id dict = object_getIvar(mgr, iv);
        if ([dict isKindOfClass:NSDictionary.class]) {
            for (id val in ((NSDictionary *)dict).allValues) collectVCObject(val);
        }
    } @catch (NSException *exc) {
    }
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
static BOOL isCollection(id obj) {
    return [obj isKindOfClass:NSArray.class] || [obj isKindOfClass:NSOrderedSet.class];
}
static NSUInteger fillTabsFromSectionManager(UIViewController *host) {
    id mgr = sectionManagerFromHost(host);
    if (!mgr) return 0;
    // First scan already-instantiated caches (zero side effects).
    scanDictIvar(mgr, "_viewControllerCache");
    scanDictIvar(mgr, "_viewControllerCacheForBookmark");
    if (cachedHomeVC && cachedReelsVC) return 2;

    id defTab = field(mgr, "defaultTab");
    if (!cachedHomeVC && defTab && RKMatch(mgr, "viewControllersForAppSection:", "@24@0:8@16")) {
        @try {
            id vcs = ((id(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("viewControllersForAppSection:"), defTab);
            collectVCObject(vcs);
            if (!cachedHomeVC && isCollection(vcs)) {
                for (id cand in vcs) {
                    if ([cand isKindOfClass:UIViewController.class] && classifyTabVC(cand) != 2) {
                        cachedHomeVC = cand;
                        break;
                    }
                }
            }
        } @catch (NSException *exc) {
        }
    }

    NSUInteger count = 0;
    id sources[3] = {
        field(mgr, "availableTabs"),
        field(mgr, "tabs"),
        field(mgr, "tabsAndSubnavItems")
    };
    for (int i = 0; i < 3; i++) {
        id tabs = sources[i];
        if (!isCollection(tabs)) continue;
        count = MAX(count, [tabs count]);
        for (id item in tabs) {
            if (cachedHomeVC && cachedReelsVC) return count;
            @try {
                if (RKMatch(mgr, "viewControllersForAppSection:", "@24@0:8@16")) {
                    id vcs = ((id(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("viewControllersForAppSection:"), item);
                    collectVCObject(vcs);
                }
                if (cachedHomeVC && cachedReelsVC) return count;
                id bid = field(item, "bookmarkID");
                if (bid && RKMatch(mgr, "viewControllerForBookmark:", "@24@0:8@16")) {
                    id cand = ((id(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("viewControllerForBookmark:"), bid);
                    collectVCObject(cand);
                }
            } @catch (NSException *exc) {
            }
        }
    }
    return count;
}
static UIWindow *activeKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow && w.windowLevel == UIWindowLevelNormal) return w;
            }
            for (UIWindow *w in ws.windows) {
                if (w.windowLevel == UIWindowLevelNormal && !w.hidden) return w;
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
static void purgeVCFromSectionManager(UIViewController *host, UIViewController *target) {
    if (!host || !target) return;
    id mgr = sectionManagerFromHost(host);
    if (!mgr) return;
    @try {
        Ivar bmIv = class_getInstanceVariable(object_getClass(mgr), "_viewControllerCacheForBookmark");
        if (bmIv) {
            id dict = object_getIvar(mgr, bmIv);
            if ([dict isKindOfClass:NSMutableDictionary.class]) {
                NSMutableArray *keysToClear = [NSMutableArray array];
                [(NSMutableDictionary *)dict enumerateKeysAndObjectsUsingBlock:^(id key, id val, BOOL *stop) {
                    if (val == target || vcContainsVC(val, target, 0) ||
                        ([val isKindOfClass:NSArray.class] && [(NSArray *)val containsObject:target])) {
                        [keysToClear addObject:key];
                    }
                }];
                for (id key in keysToClear) {
                    if (RKMatch(mgr, "clearViewControllerForBookmark:", "v24@0:8@16")) {
                        ((void(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("clearViewControllerForBookmark:"), key);
                    }
                    [(NSMutableDictionary *)dict removeObjectForKey:key];
                }
            }
        }
        Ivar vcIv = class_getInstanceVariable(object_getClass(mgr), "_viewControllerCache");
        if (vcIv) {
            id dict = object_getIvar(mgr, vcIv);
            if ([dict isKindOfClass:NSMutableDictionary.class]) {
                NSMutableArray *keysToRemove = [NSMutableArray array];
                [(NSMutableDictionary *)dict enumerateKeysAndObjectsUsingBlock:^(id key, id val, BOOL *stop) {
                    if (val == target || vcContainsVC(val, target, 0) ||
                        ([val isKindOfClass:NSArray.class] && [(NSArray *)val containsObject:target])) {
                        [keysToRemove addObject:key];
                    }
                }];
                for (id key in keysToRemove) [(NSMutableDictionary *)dict removeObjectForKey:key];
            }
        }
    } @catch (NSException *exc) {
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
@property(nonatomic, weak) UIView *origHomeSuperview;
@property(nonatomic, weak) UIView *origReelsSuperview;
@property(nonatomic) CGRect origHomeFrame;
@property(nonatomic) CGRect origReelsFrame;
@property(nonatomic) CGSize origReelsFullSize;
@property(nonatomic) CGAffineTransform origHomeTransform;
@property(nonatomic) CGAffineTransform origReelsTransform;
@property(nonatomic) UIViewAutoresizing origHomeAutoresizing;
@property(nonatomic) UIViewAutoresizing origReelsAutoresizing;
@property(nonatomic) BOOL origHomeTranslates;
@property(nonatomic) BOOL origReelsTranslates;
@property(nonatomic, weak) UINavigationController *origSharedNav;
@property(nonatomic, copy) NSArray<UIViewController *> *origSharedNavVCs;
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
@property(nonatomic) BOOL panesMounted;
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
    [self refreshChrome];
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
- (void)layoutPaneContents {
    UIView *homeView = self.homeVC.viewIfLoaded;
    UIView *reelsView = self.reelsVC.viewIfLoaded;
    UIView *homePane = self.reelsOnTop ? self.bottomPane : self.topPane;
    UIView *reelsPane = self.reelsOnTop ? self.topPane : self.bottomPane;
    if (homeView && homePane) {
        homeView.transform = CGAffineTransformIdentity;
        homeView.translatesAutoresizingMaskIntoConstraints = YES;
        homeView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        homeView.frame = homePane.bounds;
        [homeView setNeedsLayout];
    }
    if (reelsView && reelsPane && reelsPane.bounds.size.width >= 40 && reelsPane.bounds.size.height >= 40) {
        CGSize full = self.origReelsFullSize;
        if (full.width < 100 || full.height < 200) {
            full = self.view.bounds.size;
        }
        if (full.width < 100 || full.height < 200) {
            full = UIScreen.mainScreen.bounds.size;
        }
        double padTop = self.reelsOnTop ? MAX(0.0, self.view.safeAreaInsets.top) : 0.0;
        double padBot = self.reelsOnTop ? 0.0 : MAX(0.0, self.view.safeAreaInsets.bottom);
        double availH = MAX(40.0, reelsPane.bounds.size.height - padTop - padBot);
        double availW = MAX(40.0, reelsPane.bounds.size.width);
        double scale = rsSplitAspectFitScale(availW, availH, full.width, full.height);
        reelsView.translatesAutoresizingMaskIntoConstraints = YES;
        reelsView.autoresizingMask = UIViewAutoresizingNone;
        reelsView.bounds = CGRectMake(0, 0, full.width, full.height);
        reelsView.transform = CGAffineTransformMakeScale(scale, scale);
        reelsView.center = CGPointMake(reelsPane.bounds.size.width * 0.5, padTop + availH * 0.5);
    }
}
- (void)mountPanes {
    UIViewController *topVC = self.reelsOnTop ? self.reelsVC : self.homeVC;
    UIViewController *botVC = self.reelsOnTop ? self.homeVC : self.reelsVC;
    topVC.additionalSafeAreaInsets = UIEdgeInsetsZero;
    botVC.additionalSafeAreaInsets = UIEdgeInsetsZero;
    self.topPane.backgroundColor = self.reelsOnTop ? UIColor.blackColor : RSFBSurface();
    self.bottomPane.backgroundColor = self.reelsOnTop ? RSFBSurface() : UIColor.blackColor;
    attachChildVC(self, topVC, self.topPane);
    attachChildVC(self, botVC, self.bottomPane);
    [self layoutPaneContents];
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
    if (!self.panesMounted && !self.closing && sz.width >= 100 && topH >= 40 && botH >= 40) {
        self.panesMounted = YES;
        [self mountPanes];
        [self applyAudioFocus];
        return;
    }
    if (self.panesMounted && !self.closing) [self layoutPaneContents];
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
    if (home.viewIfLoaded) {
        home.viewIfLoaded.transform = self.origHomeTransform;
        home.viewIfLoaded.translatesAutoresizingMaskIntoConstraints = self.origHomeTranslates;
        home.viewIfLoaded.autoresizingMask = self.origHomeAutoresizing;
        home.viewIfLoaded.hidden = NO;
        home.viewIfLoaded.alpha = 1.0;
    }
    if (reels.viewIfLoaded) {
        reels.viewIfLoaded.transform = self.origReelsTransform;
        reels.viewIfLoaded.translatesAutoresizingMaskIntoConstraints = self.origReelsTranslates;
        reels.viewIfLoaded.autoresizingMask = self.origReelsAutoresizing;
        reels.viewIfLoaded.hidden = NO;
        reels.viewIfLoaded.alpha = 1.0;
    }
    home.additionalSafeAreaInsets = self.origHomeInsets;
    reels.additionalSafeAreaInsets = self.origReelsInsets;

    if (self.origSharedNav && self.origSharedNavVCs.count) {
        @try {
            [self.origSharedNav setViewControllers:@[] animated:NO];
            [self.origSharedNav setViewControllers:self.origSharedNavVCs animated:NO];
        } @catch (NSException *exc) {
        }
    }
    UIViewController *toRestore = nil;
    if (host) {
        toRestore = (origContent == home || origContent == reels || origContent == self.origSharedNav)
            ? origContent : (home ?: origContent);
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
        // Ensure the non-active split tab is never left covering the restored tab inside host.
        if (home && home != toRestore && home.parentViewController == host) detachChildVC(home);
        if (reels && reels != toRestore && reels.parentViewController == host) detachChildVC(reels);
        if (RKMatch(host, "remountTabBar", "v16@0:8")) {
            ((void(*)(id, SEL))objc_msgSend)(host, sel_registerName("remountTabBar"));
        }
        [host.viewIfLoaded setNeedsLayout];
        [host.viewIfLoaded layoutIfNeeded];
    }
    if (origHomeParent && origHomeParent != host && origHomeParent != self.origSharedNav && !home.parentViewController) {
        UIView *slot = self.origHomeSuperview ?: origHomeParent.viewIfLoaded;
        if (slot) {
            attachChildVC(origHomeParent, home, slot);
            if (!CGRectIsEmpty(self.origHomeFrame) && slot == self.origHomeSuperview) {
                home.viewIfLoaded.frame = self.origHomeFrame;
            }
        }
    }
    if (origReelsParent && origReelsParent != host && origReelsParent != self.origSharedNav && !reels.parentViewController) {
        UIView *slot = self.origReelsSuperview ?: origReelsParent.viewIfLoaded;
        if (slot) {
            attachChildVC(origReelsParent, reels, slot);
            if (!CGRectIsEmpty(self.origReelsFrame) && slot == self.origReelsSuperview) {
                reels.viewIfLoaded.frame = self.origReelsFrame;
            }
        }
    }
    // If either tab ended up detached from its original hierarchy, clear its stale cache entry
    // so tapping that tab in Facebook always creates a clean, working tab instead of showing Home.
    if (home && !home.parentViewController && home != toRestore) {
        purgeVCFromSectionManager(host, home);
        if (cachedHomeVC == home) cachedHomeVC = nil;
        if (cachedHomeLeafVC == home) cachedHomeLeafVC = nil;
    }
    if (reels && !reels.parentViewController && reels != toRestore) {
        purgeVCFromSectionManager(host, reels);
        if (cachedReelsVC == reels) cachedReelsVC = nil;
        if (cachedReelsLeafVC == reels) cachedReelsLeafVC = nil;
    }
    self.homeVC = nil;
    self.reelsVC = nil;
    self.origSharedNav = nil;
    self.origSharedNavVCs = nil;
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
void RSSplitRememberReelsVC(UIViewController *vc) {
    if (![vc isKindOfClass:UIViewController.class] || RSSplitIsActive()) return;
    cachedReelsLeafVC = vc;
    UIViewController *parent = vc.parentViewController;
    Class videoCls = objc_getClass("FBVideoHomeViewController");
    if (videoCls && [parent isKindOfClass:videoCls]) {
        cachedReelsLeafVC = parent;
        if (!cachedReelsVC) cachedReelsVC = parent.navigationController ?: parent;
    } else if (!cachedReelsVC) {
        cachedReelsVC = vc;
    }
}
static void onNewsAppear(UIViewController *vc, SEL cmd, BOOL animated) {
    if (origNewsAppearIMP) ((void(*)(id, SEL, BOOL))origNewsAppearIMP)(vc, cmd, animated);
    if (RSSplitIsActive() || !vc) return;
    Class boxCls = objc_getClass("FBNewsFeedViewControllerContainer");
    UIViewController *chosen = (boxCls && [vc.parentViewController isKindOfClass:boxCls])
        ? vc.parentViewController : vc;
    cachedHomeLeafVC = chosen;
    if (!cachedHomeVC || cachedHomeVC == cachedReelsVC) {
        cachedHomeVC = chosen.navigationController ?: chosen;
    }
}
static void onVideoHomeAppear(UIViewController *vc, SEL cmd, BOOL animated) {
    if (origVideoHomeAppearIMP) ((void(*)(id, SEL, BOOL))origVideoHomeAppearIMP)(vc, cmd, animated);
    if (RSSplitIsActive() || !vc) return;
    cachedReelsLeafVC = vc;
    if (!cachedReelsVC || cachedReelsVC == cachedHomeVC) {
        cachedReelsVC = vc.navigationController ?: vc;
    }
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

    UIViewController *home = cachedHomeVC ?: cachedHomeLeafVC;
    UIViewController *reels = cachedReelsVC ?: cachedReelsLeafVC;
    UINavigationController *sharedNav = nil;
    NSArray<UIViewController *> *sharedNavVCs = nil;
    if (home && reels && (home == reels || vcContainsVC(home, reels, 0) || vcContainsVC(reels, home, 0))) {
        if ([home isKindOfClass:UINavigationController.class] && home == reels) {
            sharedNav = (UINavigationController *)home;
            sharedNavVCs = [sharedNav.viewControllers copy];
        }
        UIViewController *hLeaf = cachedHomeLeafVC ?: tabRoot(home);
        UIViewController *rLeaf = cachedReelsLeafVC ?: tabRoot(reels);
        if (hLeaf && rLeaf && hLeaf != rLeaf && !vcContainsVC(hLeaf, rLeaf, 0) && !vcContainsVC(rLeaf, hLeaf, 0)) {
            if (!sharedNav && hLeaf.navigationController && hLeaf.navigationController == rLeaf.navigationController) {
                sharedNav = hLeaf.navigationController;
                sharedNavVCs = [sharedNav.viewControllers copy];
            }
            home = hLeaf;
            reels = rLeaf;
        }
    }
    if (!home) {
        RSNotice([NSString stringWithFormat:@"Chưa lấy được tab Trang chủ (%lu tab). Hãy mở Trang chủ 1 lần rồi thử lại.", (unsigned long)tabCount]);
        return;
    }
    if (!reels) {
        RSNotice([NSString stringWithFormat:@"Chưa lấy được tab Reels (%lu tab). Hãy mở tab Reels 1 lần rồi thử lại.", (unsigned long)tabCount]);
        return;
    }
    if (home == reels || vcContainsVC(home, reels, 0) || vcContainsVC(reels, home, 0)) {
        RSNotice(@"Không tách được riêng hai tab Home và Reels. Hãy mở Trang chủ và Reels mỗi tab 1 lần rồi thử lại.");
        return;
    }
    if (host.presentedViewController && !host.presentedViewController.isBeingDismissed) {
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
    split.origHomeSuperview = home.viewIfLoaded.superview;
    split.origReelsSuperview = reels.viewIfLoaded.superview;
    split.origHomeFrame = home.viewIfLoaded ? home.viewIfLoaded.frame : CGRectZero;
    split.origReelsFrame = reels.viewIfLoaded ? reels.viewIfLoaded.frame : CGRectZero;
    CGSize fullScreen = host.viewIfLoaded ? host.viewIfLoaded.bounds.size : UIScreen.mainScreen.bounds.size;
    split.origReelsFullSize = (reels.viewIfLoaded && reels.viewIfLoaded.bounds.size.width >= 100 && reels.viewIfLoaded.bounds.size.height >= 200)
        ? reels.viewIfLoaded.bounds.size : fullScreen;
    split.origHomeTransform = home.viewIfLoaded ? home.viewIfLoaded.transform : CGAffineTransformIdentity;
    split.origReelsTransform = reels.viewIfLoaded ? reels.viewIfLoaded.transform : CGAffineTransformIdentity;
    split.origHomeAutoresizing = home.viewIfLoaded ? home.viewIfLoaded.autoresizingMask : (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight);
    split.origReelsAutoresizing = reels.viewIfLoaded ? reels.viewIfLoaded.autoresizingMask : (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight);
    split.origHomeTranslates = home.viewIfLoaded ? home.viewIfLoaded.translatesAutoresizingMaskIntoConstraints : YES;
    split.origReelsTranslates = reels.viewIfLoaded ? reels.viewIfLoaded.translatesAutoresizingMaskIntoConstraints : YES;
    split.origSharedNav = sharedNav;
    split.origSharedNavVCs = sharedNavVCs;
    split.modalPresentationStyle = UIModalPresentationFullScreen;
    activeSplitVC = split;
    [host presentViewController:split animated:YES completion:nil];
}
void RSInstallSplit(void) {
    playbackRegistry = NSHashTable.weakObjectsHashTable;
    mutedBySplit = NSHashTable.weakObjectsHashTable;
    RKReplace(objc_getClass("FBTabBarAndContentViewController"),
        "setContentViewController:", "v24@0:8@16", (IMP)onSetContentVC, &origSetContentIMP);
    RKReplace(objc_getClass("FBNewsFeedViewController"),
        "viewDidAppear:", "v20@0:8B16", (IMP)onNewsAppear, &origNewsAppearIMP);
    RKReplace(objc_getClass("FBVideoHomeViewController"),
        "viewDidAppear:", "v20@0:8B16", (IMP)onVideoHomeAppear, &origVideoHomeAppearIMP);
    Class secMgr = objc_getClass("FBAppSectionManager");
    RKReplace(secMgr, "_evictTabViewControllers", "v16@0:8", (IMP)onEvictTabs, &origEvictIMP);
    RKReplace(secMgr, "evictStaleViewControllers", "v16@0:8", (IMP)onEvictStale, &origEvictStaleIMP);
    RKReplace(objc_getClass("FBVideoPlaybackController"),
        "setMuted:callsite:reason:", "v36@0:8B16@20@28", (IMP)onSetMuted, &origSetMutedIMP);
}
