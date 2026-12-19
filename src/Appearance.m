// Appearance for the 579.0.0 UI. Only Facebook classes are hooked.
#import "Studio.h"
#import <objc/message.h>
#import "AppearanceRules.h"

static id objectValue(id object,const char *name) {
    return RKMatch(object,name,"@16@0:8") ?
        ((id(*)(id,SEL))objc_msgSend)(object,sel_registerName(name)):nil;
}
static BOOL boolValue(id object,const char *name) {
    return RKMatch(object,name,"B16@0:8") &&
        ((BOOL(*)(id,SEL))objc_msgSend)(object,sel_registerName(name));
}

// Do not intercept UIColor, UIView or CALayer globally. Only convert colors
// produced by Facebook's dark theme or explicit background roles.
static IMP darkColor,swiftColor,primaryColor,secondaryColor,modalColor;
static char sourceColor;
static BOOL charcoal(UIColor *c) {
    if (![c isKindOfClass:UIColor.class]) return NO;
    CGFloat r,g,b,a;
    return [c getRed:&r green:&g blue:&b alpha:&a] && RSCharcoal(r,g,b,a);
}
static id oled(id color) {
    if (!RSOn(@"oled") || !charcoal(color) || objc_getAssociatedObject(color,&sourceColor)) return color;
    // A separate dynamic UIColor carries the original. No state is attached
    // to Apple's shared blackColor singleton.
    UIColor *replacement=[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        UIColor *resolved=[color resolvedColorWithTraitCollection:trait];
        return RSOn(@"oled") && charcoal(resolved)?UIColor.blackColor:resolved;
    }];
    objc_setAssociatedObject(replacement,&sourceColor,color,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return replacement;
}
static id dark(id obj,SEL cmd,int role) {
    return oled(((id(*)(id,SEL,int))darkColor)(obj,cmd,role));
}
static id swiftDark(id cls,SEL cmd,NSUInteger role) {
    return oled(((id(*)(id,SEL,NSUInteger))swiftColor)(cls,cmd,role));
}
static id background(id obj,SEL cmd) {
    IMP original=cmd==sel_registerName("primaryBackgroundColor")?primaryColor:
        cmd==sel_registerName("secondaryBackgroundColor")?secondaryColor:modalColor;
    return oled(((id(*)(id,SEL))original)(obj,cmd));
}
// One pass per settings change. Only touch visible neutral container surfaces,
// never controls or artwork. Newly requested colors use the normal theme path.
static void repaint(UIView *view,BOOL enabled,NSUInteger depth) {
    if (!view || depth>64 || (enabled && view.hidden)) return;
    UIColor *current=view.backgroundColor;
    UIColor *prior=objc_getAssociatedObject(current,&sourceColor);
    if (prior && !enabled) view.backgroundColor=prior;
    else if (enabled && !prior && view.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark &&
             ![view isKindOfClass:UIControl.class] && ![view isKindOfClass:UILabel.class] &&
             ![view isKindOfClass:UIImageView.class] && view.bounds.size.width>=160 &&
             view.bounds.size.height>=40 && charcoal(current)) {
        view.backgroundColor=oled(current);
    }
    for (UIView *sub in view.subviews) repaint(sub,enabled,depth+1);
}

static IMP forcedSDR,hdrConfig,metalHDR,disableHDR,inverseHDR,supportsHDRIMP,claimSDR2HDRIMP;
static char lastNativeDisable,ownsDisable;
static __weak id currentPlayer;
static BOOL smartSDR(id obj,SEL cmd) {
    return RSOn(@"sdr") || ((BOOL(*)(id,SEL))forcedSDR)(obj,cmd);
}
static BOOL noSupportsHDR(id obj,SEL cmd) {
    return RSOn(@"sdr") ? NO : (supportsHDRIMP && ((BOOL(*)(id,SEL))supportsHDRIMP)(obj,cmd));
}
static void skipClaimSDR2HDR(id obj,SEL cmd) {
    if (RSOn(@"sdr")) return;
    if (claimSDR2HDRIMP) ((void(*)(id,SEL))claimSDR2HDRIMP)(obj,cmd);
}
static BOOL videoHDR(id obj,SEL cmd) {
    if (RSOn(@"sdr")) return NO;
    IMP original=cmd==sel_registerName("enableHDRForCAMetalLayerInPlaybackComponent")?
        metalHDR:cmd==sel_registerName("precomputedEnableCAMetalLayerInverseTonemap")?
        inverseHDR:hdrConfig;
    return ((BOOL(*)(id,SEL))original)(obj,cmd);
}
static void nativeHDR(id obj,SEL cmd,BOOL disabled) {
    objc_setAssociatedObject(obj,&lastNativeDisable,@(disabled),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL force=RSOn(@"sdr");
    objc_setAssociatedObject(obj,&ownsDisable,force?@YES:nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void(*)(id,SEL,BOOL))disableHDR)(obj,cmd,force||disabled);
}
static void refreshHDR(id player,BOOL wanted) {
    if (!player || !disableHDR || ![player isKindOfClass:objc_getClass("FBVideoPlaybackController")]) return;
    BOOL owned=[objc_getAssociatedObject(player,&ownsDisable) boolValue];
    if (wanted==owned) return;
    BOOL prior=[objc_getAssociatedObject(player,&lastNativeDisable) boolValue];
    objc_setAssociatedObject(player,&ownsDisable,wanted?@YES:nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void(*)(id,SEL,BOOL))disableHDR)(player,sel_registerName("disableHDR:"),wanted||prior);
}
void RSVideoAppearance(id playback) {
    if (!NSThread.isMainThread || !playback) return;
    if (currentPlayer!=playback) currentPlayer=playback;
    refreshHDR(playback,RSOn(@"sdr"));
}

// Let the existing ComponentKit controller own the overlay state and layout.
// Only undo a transition we initiated, leaving a user's native clear mode intact.
static NSHashTable *mounted;
static NSHashTable<UIViewController *> *visible;
static IMP mountedIMP,remountedIMP,unmountIMP,captions,clearStoreIMP,clearStoreVideoIMP;
static char clearOwned;
static BOOL clearStoreOn(id obj,SEL cmd) {
    return RSOn(@"cleanReels") || (clearStoreIMP && ((BOOL(*)(id,SEL))clearStoreIMP)(obj,cmd));
}
static BOOL clearStoreVideoOn(id obj,SEL cmd,id videoID) {
    return RSOn(@"cleanReels") || (clearStoreVideoIMP && ((BOOL(*)(id,SEL,id))clearStoreVideoIMP)(obj,cmd,videoID));
}
static BOOL captionsActive(id obj,SEL cmd,const void *props,const void *state) {
    return !RSOn(@"cleanReels") && ((BOOL(*)(id,SEL,const void *,const void *))captions)(obj,cmd,props,state);
}
static void syncClear(id controller) {
    if (!controller || ![mounted containsObject:controller]) return;
    BOOL owned=objc_getAssociatedObject(controller,&clearOwned)!=nil;
    BOOL wanted=visible.count>0 && RSOn(@"cleanReels");
    if (!wanted && !owned) return;
    id component=objectValue(controller,"component");
    if (!component || !boolValue(component,"isMounted")) return;
    id state=objectValue(component,"state");
    const char *action="_toggleIsClearModeState:";
    if (!RKMatch(state,"isClearMode","B16@0:8") || !RKMatch(controller,action,"v20@0:8B16")) return;
    BOOL active=boolValue(state,"isClearMode");
    RSClearAction decision=RSClearDecision(wanted,active,owned);
    if (decision==RSClearUnchanged) {
        if (!wanted) objc_setAssociatedObject(controller,&clearOwned,nil,OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    objc_setAssociatedObject(controller,&clearOwned,wanted?@YES:nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void(*)(id,SEL,BOOL))objc_msgSend)(controller,sel_registerName(action),wanted);
}
static void didMount(id obj,SEL cmd) {
    IMP original=cmd==sel_registerName("didMount")?mountedIMP:remountedIMP;
    ((void(*)(id,SEL))original)(obj,cmd);
    if (!NSThread.isMainThread) return;
    [mounted addObject:obj];
    RSDanmakuCaptureComponent(objectValue(obj,"component"));
    if (RSOn(@"cleanReels") || objc_getAssociatedObject(obj,&clearOwned)) {
        __weak id weak=obj;
        dispatch_async(dispatch_get_main_queue(),^{ syncClear(weak); });
    }
}
static void willUnmount(id obj,SEL cmd) {
    if (NSThread.isMainThread) [mounted removeObject:obj];
    objc_setAssociatedObject(obj,&clearOwned,nil,OBJC_ASSOCIATION_ASSIGN);
    ((void(*)(id,SEL))unmountIMP)(obj,cmd);
}
static void refreshClear(void) {
    for (id controller in mounted.allObjects) syncClear(controller);
}
void RSAppear(UIViewController *vc) {
    if (!vc || !NSThread.isMainThread) return;
    [visible addObject:vc];
    if (RSOn(@"cleanReels")) dispatch_async(dispatch_get_main_queue(),^{refreshClear();});
}
void RSDisappear(UIViewController *vc) {
    if (!vc || !NSThread.isMainThread) return;
    [visible removeObject:vc];
    if (!visible.count) {
        currentPlayer=nil;
        dispatch_async(dispatch_get_main_queue(),^{refreshClear();});
    }
}

void RSInstallAppearance(void) {
    mounted=NSHashTable.weakObjectsHashTable;
    visible=NSHashTable.weakObjectsHashTable;
    Class theme=objc_getClass("FBThemeColor");
    RKReplace(theme,"primaryBackgroundColor","@16@0:8",(IMP)background,&primaryColor);
    RKReplace(theme,"secondaryBackgroundColor","@16@0:8",(IMP)background,&secondaryColor);
    RKReplace(theme,"modalBackgroundColor","@16@0:8",(IMP)background,&modalColor);
    RKReplace(objc_getClass("FDSDarkTheme"),"colorForColor:","@20@0:8i16",(IMP)dark,&darkColor);
    RKReplace(object_getClass(objc_getClass("FDSColor_SwiftBridge")),"defaultDarkModeColor:",
        "@24@0:8Q16",(IMP)swiftDark,&swiftColor);
    Class player=objc_getClass("FBVideoPlaybackController");
    Class component=objc_getClass("FBVideoStatefulViewComponent");
    RKReplace(player,"disableHDR:","v20@0:8B16",(IMP)nativeHDR,&disableHDR);
    RKReplace(player,"supportsHDR","B16@0:8",(IMP)noSupportsHDR,&supportsHDRIMP);
    RKReplace(player,"_claimMLSDR2HDRFilter","v16@0:8",(IMP)skipClaimSDR2HDR,&claimSDR2HDRIMP);
    RKReplace(player,"precomputedEnableCAMetalLayerInverseTonemap","B16@0:8",(IMP)videoHDR,&inverseHDR);
    RKReplace(component,"precomputedShouldConfigureForHDRPlayer","B16@0:8",(IMP)videoHDR,&hdrConfig);
    RKReplace(component,"enableHDRForCAMetalLayerInPlaybackComponent","B16@0:8",(IMP)videoHDR,&metalHDR);
    RKReplace(objc_getClass("_TtC22FNFPlayerConfigManager22FNFPlayerConfigManager"),
        "disableHDRForSmartPlayer","B16@0:8",(IMP)smartSDR,&forcedSDR);
    Class shorts=objc_getClass("FBShortsViewerVideoPlayerComponentController");
    RKReplace(shorts,"didMount","v16@0:8",(IMP)didMount,&mountedIMP);
    RKReplace(shorts,"didRemount","v16@0:8",(IMP)didMount,&remountedIMP);
    RKReplace(shorts,"willUnmount","v16@0:8",(IMP)willUnmount,&unmountIMP);
    RKReplace(object_getClass(objc_getClass("FBShortsViewerOverlayConfigHelpers")),
        "areCaptionsActiveInClearModeWithProps:state:","B32@0:8r^v16r^v24",(IMP)captionsActive,&captions);
    Class clearStore=objc_getClass("_TtC25FBShortsClearModeSettings30FBShortsClearModeSettingsStore");
    RKReplace(clearStore,"isClearModeOn","B16@0:8",(IMP)clearStoreOn,&clearStoreIMP);
    RKReplace(clearStore,"isClearModeOnForVideoID:","B24@0:8@16",(IMP)clearStoreVideoOn,&clearStoreVideoIMP);
    [NSNotificationCenter.defaultCenter addObserverForName:RSChanged object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *n) {
        if ([n.object isEqual:@"cleanReels"]) refreshClear();
        if ([n.object isEqual:@"sdr"]) refreshHDR(currentPlayer,RSOn(@"sdr"));
        if ([n.object isEqual:@"oled"]) {
            BOOL enabled=RSOn(@"oled");
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
                if ([scene isKindOfClass:UIWindowScene.class])
                    for (UIWindow *w in ((UIWindowScene *)scene).windows)
                        if (w.windowLevel==UIWindowLevelNormal) repaint(w.rootViewController.viewIfLoaded,enabled,0);
        }
    }];
}
