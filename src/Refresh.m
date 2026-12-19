#import "Studio.h"
// Only dedicated auto-refresh triggers and cache invalidation are modified.
// Manual pull-to-refresh, initial loads, and pagination remain untouched.
static IMP origExitSwitch,origChangeSwitch,origSwipe,origExit,origVddFg,origBgFg,origExitFg,origAutoRefresh;
static IMP origBgDidBg,origBgActive,origExitDidBg,origChainBg,origChainFg,origRefreshCoord,origCacheInvalid;
static void ignoreSwitch(id self,SEL cmd,id old,id next,NSInteger type,BOOL internal) {
    if (RSOn(@"keepReels")) return;
    IMP o=object_getClass(self)==objc_getClass("_TtC25FBVideoHomeTabDataRefresh32FBVideoHomeTabExitRefreshTrigger")?origExitSwitch:origChangeSwitch;
    if (o) ((void(*)(id,SEL,id,id,NSInteger,BOOL))o)(self,cmd,old,next,type,internal);
}
static void ignoreExit(id self,SEL cmd,id reason,id location,NSInteger index) {
    if (RSOn(@"keepReels")) return;
    if (origExit) ((void(*)(id,SEL,id,id,NSInteger))origExit)(self,cmd,reason,location,index);
}
static void ignoreSwipe(id self,SEL cmd,id event) {
    if (RSOn(@"keepReels")) return;
    if (origSwipe) ((void(*)(id,SEL,id))origSwipe)(self,cmd,event);
}
static void ignoreEvent(id self,SEL cmd) {
    if (RSOn(@"keepReels")) return;
    Class c=object_getClass(self);
    IMP o=c==objc_getClass("_TtC25FBVideoHomeTabDataRefresh35FBVideoHomeTabVDDExitRefreshTrigger")?origVddFg:
          c==objc_getClass("_TtC25FBVideoHomeTabDataRefresh38FBVideoHomeBackgroundAppRefreshTrigger")?origBgFg:
          c==objc_getClass("_TtC25FBVideoHomeTabDataRefresh32FBVideoHomeTabExitRefreshTrigger")?origExitFg:
          c==objc_getClass("FBVideoHomeChainingRefresherVideoTracker")?origChainFg:NULL;
    if (o) ((void(*)(id,SEL))o)(self,cmd);
}
static void ignoreBgActive(id self,SEL cmd) {
    if (RSOn(@"keepReels")) return;
    if (origBgActive) ((void(*)(id,SEL))origBgActive)(self,cmd);
}
static void ignoreBackground(id self,SEL cmd) {
    if (RSOn(@"keepReels")) return;
    Class c=object_getClass(self);
    IMP o=c==objc_getClass("_TtC25FBVideoHomeTabDataRefresh38FBVideoHomeBackgroundAppRefreshTrigger")?origBgDidBg:
          c==objc_getClass("_TtC25FBVideoHomeTabDataRefresh32FBVideoHomeTabExitRefreshTrigger")?origExitDidBg:
          c==objc_getClass("FBVideoHomeChainingRefresherVideoTracker")?origChainBg:NULL;
    if (o) ((void(*)(id,SEL))o)(self,cmd);
}
static BOOL manualOnly(id cls,SEL cmd,NSUInteger launch,id entry,id render,id session) {
    if (RSOn(@"keepReels")) return NO;
    return origAutoRefresh && ((BOOL(*)(id,SEL,NSUInteger,id,id,id))origAutoRefresh)(cls,cmd,launch,entry,render,session);
}
static BOOL noAutoCacheInvalid(id self,SEL cmd) {
    if (RSOn(@"keepReels")) return NO;
    return origCacheInvalid && ((BOOL(*)(id,SEL))origCacheInvalid)(self,cmd);
}
static void filterRefreshRequest(id self,SEL cmd,NSInteger purpose,id reason,id identifier) {
    if (RSOn(@"keepReels") && [reason isKindOfClass:NSString.class]) {
        NSString *r=[(NSString *)reason lowercaseString];
        BOOL manual=[r containsString:@"pull"] || [r containsString:@"ptr"] ||
                    [r containsString:@"manual"] || [r containsString:@"reselect"] ||
                    [r containsString:@"initial"] || [r containsString:@"first"];
        if (!manual && ([r containsString:@"background"] || [r containsString:@"foreground"] ||
                        [r containsString:@"exit"] || [r containsString:@"switch"] ||
                        [r containsString:@"swipe"] || [r containsString:@"auto"] ||
                        [r containsString:@"vdd"] || [r containsString:@"timer"] ||
                        [r containsString:@"stale"] || [r containsString:@"reappear"] ||
                        [r containsString:@"chaining"] || [r containsString:@"app_"])) {
            return;
        }
    }
    if (origRefreshCoord) ((void(*)(id,SEL,NSInteger,id,id))origRefreshCoord)(self,cmd,purpose,reason,identifier);
}
void RKInstallRefresh(void) {
    Class helper=objc_getClass("_TtC20FBShortsHelpersSwift18FBShortsTabHelpers");
    RKReplace(object_getClass(helper),"isAutoRefreshEnabledWithLaunchLocation:entryPointType:renderLocation:session:",
        "B48@0:8Q16@24@32@40",(IMP)manualOnly,&origAutoRefresh);
    Class exit=objc_getClass("_TtC25FBVideoHomeTabDataRefresh32FBVideoHomeTabExitRefreshTrigger");
    Class change=objc_getClass("_TtC25FBVideoHomeTabDataRefresh34FBVideoHomeTabSwitchRefreshTrigger");
    Class bg=objc_getClass("_TtC25FBVideoHomeTabDataRefresh38FBVideoHomeBackgroundAppRefreshTrigger");
    Class swipe=objc_getClass("_TtC25FBVideoHomeTabDataRefresh36FBVideoHomeTabIFUSwipeRefreshTrigger");
    Class vdd=objc_getClass("_TtC25FBVideoHomeTabDataRefresh35FBVideoHomeTabVDDExitRefreshTrigger");
    Class chain=objc_getClass("FBVideoHomeChainingRefresherVideoTracker");
    Class coord=objc_getClass("_TtC25FBVideoHomeTabDataRefresh39FBVideoHomeTabRefreshRequestCoordinator");
    Class invalid=objc_getClass("FBVideoHomeCSRRefreshBasedCacheInvalidatorConfig");
    const char *name="didUpdateOldSelectedTab:toNewSelectedTab:tabSwitchType:fromInternalSource:";
    RKReplace(exit,name,"v44@0:8@16@24q32B40",(IMP)ignoreSwitch,&origExitSwitch);
    RKReplace(change,name,"v44@0:8@16@24q32B40",(IMP)ignoreSwitch,&origChangeSwitch);
    RKReplace(swipe,"handleSwipeToTabNotification:","v24@0:8@16",(IMP)ignoreSwipe,&origSwipe);
    RKReplace(vdd,"didExitReelsWithExitMethod:renderLocation:position:","v40@0:8@16@24q32",(IMP)ignoreExit,&origExit);
    RKReplace(vdd,"willEnterForeground","v16@0:8",(IMP)ignoreEvent,&origVddFg);
    RKReplace(bg,"willEnterForeground","v16@0:8",(IMP)ignoreEvent,&origBgFg);
    RKReplace(bg,"didBecomeActive","v16@0:8",(IMP)ignoreBgActive,&origBgActive);
    RKReplace(bg,"didEnterBackground","v16@0:8",(IMP)ignoreBackground,&origBgDidBg);
    RKReplace(exit,"willEnterForeground","v16@0:8",(IMP)ignoreEvent,&origExitFg);
    RKReplace(exit,"didEnterBackground","v16@0:8",(IMP)ignoreBackground,&origExitDidBg);
    RKReplace(chain,"_didEnterBackground","v16@0:8",(IMP)ignoreBackground,&origChainBg);
    RKReplace(chain,"_didEnterForeground","v16@0:8",(IMP)ignoreEvent,&origChainFg);
    RKReplace(coord,"refreshWithFetchPurpose:reason:identifier:","v40@0:8q16@24@32",(IMP)filterRefreshRequest,&origRefreshCoord);
    RKReplace(invalid,"enableAutoRefreshCacheInvalidation","B16@0:8",(IMP)noAutoCacheInvalid,&origCacheInvalid);
}
