// macOS test doubles. No Facebook code is run by these tests.
#import "Core.m"
#include <assert.h>
@interface TestModel:NSObject
@property(nonatomic,retain) id category;
@property(nonatomic,retain) id sponsoredData;
@end
@implementation TestModel
- (void)dealloc { [_category release]; [_sponsoredData release]; [super dealloc]; }
@end
@interface RKBad:NSObject
@end
@implementation RKBad
- (int)category { return 12; }
- (id)sponsoredData { [NSException raise:@"Mock" format:@"unknown"]; return nil; }
@end
static int calls=0;
@interface FBShortsCustomAsyncAdsQueryController:NSObject
@end
@implementation FBShortsCustomAsyncAdsQueryController
- (BOOL)_shouldSkipFragment:(id)x seedAdId:(id)y {return x==y;}
@end
@interface FBSFDChainingAdFetchTrigger:NSObject
@end
@implementation FBSFDChainingAdFetchTrigger
- (void)_tryInsertAd {calls++;}
@end
@interface FBVideoFeedAdsPool:NSObject
@end
@implementation FBVideoFeedAdsPool
- (NSArray *)insertedItems {return @[@"sample"];}
@end
@interface FBSnacksAdsPaginatingFetcher:NSObject
@end
@implementation FBSnacksAdsPaginatingFetcher
- (void)fetchAdsForStoryWithRequestPayload:(id)p {calls++;}
- (void)fetchAdsForStoryWithRequestPayloadAsync:(id)p {calls+=2;}
- (void)preFetchAdsForStoryWithRequestPayloadAsync:(id)p {calls+=4;}
- (void)startFetch:(id)p organicConsumption:(int)n {calls+=n;}
@end
static void testFetch(FBSnacksAdsPaginatingFetcher *f){
    [f fetchAdsForStoryWithRequestPayload:nil];
    [f fetchAdsForStoryWithRequestPayloadAsync:nil];
    [f preFetchAdsForStoryWithRequestPayloadAsync:nil];
    [f startFetch:nil organicConsumption:8];
}
static int tag;
static id fakeInit(id model, SEL cmd, void *tree) {
    assert(tree==&tag);
    return model;
}
int main(void) {
  @autoreleasepool {
    Class config=objc_allocateClassPair(NSObject.class,"_TtC11FBUddConfig11FBUddConfig",0);
    SEL pip=sel_registerName("skipInstreamAdDuringPip");
    assert(class_addMethod(config,pip,imp_implementationWithBlock(^BOOL(id obj){return NO;}),"B16@0:8"));
    objc_registerClassPair(config);
    id provider=[config new];
    Class type=objc_allocateClassPair(TestModel.class,"FBMemModelObject",0);
    SEL init=sel_registerName("initWithFBPandoTree:");
    NSString *path=[NSString stringWithContentsOfFile:@"methods.txt" encoding:NSUTF8StringEncoding error:NULL];
    NSString *encoding=[path componentsSeparatedByString:@" "][3];
    assert(class_addMethod(type,init,(IMP)fakeInit,encoding.UTF8String));
    objc_registerClassPair(type);
    RKInstall(); RKInstall();
    id (*invoke)(id,SEL,void *)=(void *)objc_msgSend;
    TestModel *normal=[type new];
    normal.category=@"FB_SHORTS";
    assert(invoke(normal,init,&tag)==normal); [normal release];
    TestModel *ad=[type new]; ad.category=@"SPONSORED";
    assert(!invoke(ad,init,&tag));
    assert(((BOOL(*)(id,SEL))objc_msgSend)(provider,pip));
    TestModel *m=[TestModel new];
    assert(!paid(nil) && !paid(m));
    for (NSString *category in @[@"ORGANIC",@"FB_SHORTS",@"SPONSORED_STORY_TEXT",@"UNKNOWN"]) {
        m.category=category; assert(!paid(m));
    }
    m.sponsoredData=NSNull.null; assert(!paid(m));
    m.sponsoredData=@NO; assert(!paid(m));
    m.sponsoredData=@{@"adId":@1}; assert(paid(m));
    m.sponsoredData=nil; m.category=@"SPONSORED"; assert(paid(m));
    RKBad *bad=[RKBad new]; assert(!paid(bad) && paid(m)); [bad release];
    FBShortsCustomAsyncAdsQueryController *c=[FBShortsCustomAsyncAdsQueryController new];
    FBSFDChainingAdFetchTrigger *a=[FBSFDChainingAdFetchTrigger new];
    FBVideoFeedAdsPool *w=[FBVideoFeedAdsPool new];
    FBSnacksAdsPaginatingFetcher *s=[FBSnacksAdsPaginatingFetcher new];
    assert([c _shouldSkipFragment:m seedAdId:nil]);
    [a _tryInsertAd]; testFetch(s); assert(calls==0); assert(w.insertedItems.count==0);
    RKSet(RKWatch); assert(!paid(m)); assert(w.insertedItems.count==0);
    assert(![c _shouldSkipFragment:m seedAdId:nil]); assert([c _shouldSkipFragment:m seedAdId:m]);
    [a _tryInsertAd]; assert(calls==1); testFetch(s); assert(calls==16);
    RKSet(0); assert(w.insertedItems.count==1);
    assert(!((BOOL(*)(id,SEL))objc_msgSend)(provider,pip)); [provider release];
    assert(!RKReplace(w.class,"insertedItems","v16@0:8",(IMP)insert,NULL));
    assert(!RKReplace(w.class,"missing","v16@0:8",(IMP)insert,NULL));
    assert(!RKReplace(w.class,"description","@16@0:8",(IMP)items,NULL));
    [m release]; [c release]; [s release]; [a release]; [w release];
    puts("PASS filter tests");
  }
}
