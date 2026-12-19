// This file uses MRC. The original init method returns an owned reference.
#import "Core.h"
#import <objc/message.h>
#import <stdatomic.h>
#include <string.h>

static atomic_uint enabled = RKAll;
BOOL RKOn(unsigned bit) { return (atomic_load(&enabled)&bit)!=0; }
void RKSet(unsigned mask) { atomic_store(&enabled,mask&RKAll); }

static BOOL valid(Method m, const char *enc) {
    return m && strcmp(method_getTypeEncoding(m),enc)==0;
}
BOOL RKMatch(id receiver, const char *name, const char *encoding) {
    return receiver && valid(class_getInstanceMethod(object_getClass(receiver),sel_registerName(name)),encoding);
}
BOOL RKReplace(Class cls, const char *name, const char *encoding, IMP replacement, IMP *saved) {
    if (!cls) return NO;
    SEL sel=sel_registerName(name);
    Method m=class_getInstanceMethod(cls,sel);
    if (!valid(m,encoding)) return NO;
    Class parent=class_getSuperclass(cls);
    if (parent && m==class_getInstanceMethod(parent,sel)) return NO;
    IMP old=method_getImplementation(m);
    if (!old || old==replacement) return NO;
    if (saved) *saved=old;
    method_setImplementation(m,replacement);
    return YES;
}

static id objectField(id value, const char *name) {
    SEL sel=sel_registerName(name);
    if (![value respondsToSelector:sel]) return nil;
    Method method=class_getInstanceMethod(object_getClass(value),sel);
    if (method) {
        if (!valid(method,"@16@0:8")) return nil;
    } else {
        NSMethodSignature *sig=[value methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments!=2 || *sig.methodReturnType!='@') return nil;
    }
    return ((id(*)(id,SEL))objc_msgSend)(value,sel);
}
static _Thread_local BOOL inspecting;
static BOOL paid(id model) {
    if (!model || inspecting || !RKOn(RKFeed)) return NO;
    inspecting=YES;
    @try {
        id cat=objectField(model,"category");
        if ([cat isKindOfClass:NSString.class] && [cat isEqualToString:@"SPONSORED"]) return YES;
        id data=objectField(model,"sponsoredData");
        if (!data || data==NSNull.null) return NO;
        if ([data isKindOfClass:NSNumber.class]) return [data boolValue];
        if ([data isKindOfClass:NSString.class] || [data isKindOfClass:NSArray.class]) return NO;
        return YES;
    } @catch (NSException *exc) {
        return NO;
    } @finally { inspecting=NO; }
}

// On this arm64 build the nontrivial C++ value is indirect in x2.
// Forward its address unchanged. Never construct, retain or destroy its contents.
static IMP duringPiP,initTree,initTree590,skipSeed,tryInsert,tryInsert590,watch,storyAsync,storySync,storyPre,storyStart;
extern BOOL RSFilterModel(id model);
static id filteredInit(id self, SEL cmd, void *indirect) {
    id model=((id(*)(id,SEL,void *))initTree)(self,cmd,indirect);
    if (paid(model) || RSFilterModel(model)) { [model release]; return nil; }
    return model;
}
static id filteredInit590(id self, SEL cmd, void *indirect) {
    id model=((id(*)(id,SEL,void *))initTree590)(self,cmd,indirect);
    if (paid(model) || RSFilterModel(model)) { [model release]; return nil; }
    return model;
}
static BOOL skipPiP(id self,SEL cmd) {
    return RKOn(RKReels) || ((BOOL(*)(id,SEL))duringPiP)(self,cmd);
}
static BOOL skip(id self,SEL cmd,id fragment,id seed) {
    return RKOn(RKReels) || ((BOOL(*)(id,SEL,id,id))skipSeed)(self,cmd,fragment,seed);
}
static void insert(id self,SEL cmd) {
    if (!RKOn(RKReels)) ((void(*)(id,SEL))tryInsert)(self,cmd);
}
static void insert590(id self,SEL cmd,id videoID,BOOL afterSelected) {
    if (!RKOn(RKReels)) ((void(*)(id,SEL,id,BOOL))tryInsert590)(self,cmd,videoID,afterSelected);
}
static id items(id self, SEL cmd) {
    return RKOn(RKWatch) ? @[] : ((id(*)(id,SEL))watch)(self,cmd);
}
static void fetch(id self, SEL cmd,id payload) {
    if (RKOn(RKStories)) return;
    IMP impl=cmd==sel_registerName("fetchAdsForStoryWithRequestPayloadAsync:") ? storyAsync :
             cmd==sel_registerName("preFetchAdsForStoryWithRequestPayloadAsync:") ? storyPre : storySync;
    ((void(*)(id,SEL,id))impl)(self,cmd,payload);
}
static void start(id self, SEL cmd,id arg,int count) {
    if (!RKOn(RKStories)) ((void(*)(id,SEL,id,int))storyStart)(self,cmd,arg,count);
}
void RKInstall(void) {
    RKReplace(objc_getClass("_TtC11FBUddConfig11FBUddConfig"),"skipInstreamAdDuringPip","B16@0:8",(IMP)skipPiP,&duringPiP);
    Class model=objc_getClass("FBMemModelObject");
    const char *tree="@72@0:8{FBPandoTree={shared_ptr<pando::graphstore::GSPandoTree>=^{GSPandoTree}^{__shared_weak_count}}{shared_ptr<facebook::mobile::graphstore::conversion::CacheForFragment>=^{CacheForFragment}^{__shared_weak_count}}@{weak_ptr<pando::ActiveFieldsProvider>=^{ActiveFieldsProvider}^{__shared_weak_count}}}16";
    const char *tree590="@80@0:8{FBPandoTree={shared_ptr<pando::graphstore::GSPandoTree>=^{GSPandoTree}^{__shared_weak_count}}{shared_ptr<facebook::mobile::graphstore::conversion::CacheForFragment>=^{CacheForFragment}^{__shared_weak_count}}@{SubscribingActiveFieldsProviderCache={os_unfair_lock_s=I}{weak_ptr<pando::ActiveFieldsProvider>=^{ActiveFieldsProvider}^{__shared_weak_count}}}}16";
    RKReplace(model,"initWithFBPandoTree:",tree,(IMP)filteredInit,&initTree);
    RKReplace(model,"initWithFBPandoTree:",tree590,(IMP)filteredInit590,&initTree590);
    RKReplace(objc_getClass("FBShortsCustomAsyncAdsQueryController"),"_shouldSkipFragment:seedAdId:","B32@0:8@16@24",(IMP)skip,&skipSeed);
    Class chainingTrigger=objc_getClass("FBSFDChainingAdFetchTrigger");
    RKReplace(chainingTrigger,"_tryInsertAd","v16@0:8",(IMP)insert,&tryInsert);
    RKReplace(chainingTrigger,"_tryInsertAdForCurrentVideoID:afterSelectedEpisode:","v28@0:8@16B24",(IMP)insert590,&tryInsert590);
    RKReplace(objc_getClass("FBVideoFeedAdsPool"),"insertedItems","@16@0:8",(IMP)items,&watch);
    Class stories=objc_getClass("FBSnacksAdsPaginatingFetcher");
    RKReplace(stories,"startFetch:organicConsumption:","v28@0:8@16i24",(IMP)start,&storyStart);
    RKReplace(stories,"fetchAdsForStoryWithRequestPayload:","v24@0:8@16",(IMP)fetch,&storySync);
    RKReplace(stories,"fetchAdsForStoryWithRequestPayloadAsync:","v24@0:8@16",(IMP)fetch,&storyAsync);
    RKReplace(stories,"preFetchAdsForStoryWithRequestPayloadAsync:","v24@0:8@16",(IMP)fetch,&storyPre);
}
