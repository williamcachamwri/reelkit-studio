#import "Core.h"
#import <objc/message.h>
#include <assert.h>
void RKInstallRefresh(void);
static int calls;
static void change(id obj, SEL cmd, id old, id next, NSInteger why, BOOL source) {calls++;}
static void direct(id obj, SEL cmd, id tab, BOOL root) {calls+=2;}
static void event(id obj, SEL cmd) {calls+=4;}
static BOOL allow(id obj, SEL cmd, NSUInteger mode, id type, id where, id session) {return YES;}
static Class stub(const char *name, SEL key, IMP fn, const char *types, BOOL meta) {
    Class c=objc_allocateClassPair(NSObject.class,name,0);
    assert(c && class_addMethod(meta?object_getClass(c):c,key,fn,types));
    objc_registerClassPair(c);
    return c;
}
int main(void) {
    @autoreleasepool {
        SEL update=sel_registerName("didUpdateOldSelectedTab:toNewSelectedTab:tabSwitchType:fromInternalSource:");
        SEL active=sel_registerName("willEnterForeground");
        SEL manual=sel_registerName("didReselectTab:isRootOfTab:");
        SEL pull=sel_registerName("performPullToRefresh");
        SEL config=sel_registerName("isAutoRefreshEnabledWithLaunchLocation:entryPointType:renderLocation:session:");
        Class cls=stub("_TtC20FBShortsHelpersSwift18FBShortsTabHelpers",config,(IMP)allow,"B48@0:8Q16@24@32@40",YES);
        id exit=[stub("_TtC25FBVideoHomeTabDataRefresh32FBVideoHomeTabExitRefreshTrigger",update,(IMP)change,"v44@0:8@16@24q32B40",NO) new];
        id changeTab=[stub("_TtC25FBVideoHomeTabDataRefresh34FBVideoHomeTabSwitchRefreshTrigger",update,(IMP)change,"v44@0:8@16@24q32B40",NO) new];
        id bg=[stub("_TtC25FBVideoHomeTabDataRefresh38FBVideoHomeBackgroundAppRefreshTrigger",active,(IMP)event,"v16@0:8",NO) new];
        id reselect=[stub("_TtC25FBVideoHomeTabDataRefresh36FBVideoHomeTabReselectRefreshTrigger",manual,(IMP)direct,"v28@0:8@16B24",NO) new];
        id player=[stub("FBVideoHomeUnifiedPlayerViewController",pull,(IMP)event,"v16@0:8",NO) new];
        RKInstallRefresh();
        assert(!((BOOL(*)(id,SEL,NSUInteger,id,id,id))objc_msgSend)(cls,config,0,nil,nil,nil));
        for (id item in @[exit,changeTab]) ((void(*)(id,SEL,id,id,NSInteger,BOOL))objc_msgSend)(item,update,nil,nil,0,YES);
        ((void(*)(id,SEL))objc_msgSend)(bg,active);
        assert(calls==0);
        ((void(*)(id,SEL,id,BOOL))objc_msgSend)(reselect,manual,nil,YES);
        ((void(*)(id,SEL))objc_msgSend)(player,pull);
        assert(calls==6);
        puts("PASS refresh hooks and manual refresh paths");
    }
}
