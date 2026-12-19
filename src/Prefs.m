#import <Foundation/Foundation.h>
#import <os/lock.h>
#import "Core.h"
NSString *const RSChanged=@"ReelKitStudioPreferencesChanged";
static os_unfair_lock guard=OS_UNFAIR_LOCK_INIT;
static NSDictionary *settings;
static NSString *const group=@"ReelKit579.Studio";
static NSNumber *number(NSString *key) {
    os_unfair_lock_lock(&guard);
    NSNumber *n=settings[key];
    os_unfair_lock_unlock(&guard);
    return n;
}
BOOL RSOn(NSString *key) {return number(key).boolValue;}
double RSNumber(NSString *key) {return number(key).doubleValue;}
void RSInitialize(void) {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *s=[@{@"downloads":@YES,@"mini":@(![d boolForKey:@"ReelKit579.disableMini"]),
        @"autoPiP":@YES,@"seek":@YES,@"speed":@1,@"keepReels":@YES,@"keepFeed":@YES,@"links":@YES,
        @"qsGallery":@YES,@"qsAllowScreenshot":@YES,
        @"danmaku":@NO,@"danmakuRegion":@0,@"danmakuOpacity":@0.88,
        @"danmakuSpeed":@1.0,@"danmakuFontSize":@15.0,@"danmakuAuthor":@NO} mutableCopy];
    NSDictionary *persisted=[d dictionaryForKey:group];
    for (NSString *key in persisted) if ([persisted[key] isKindOfClass:NSNumber.class]) s[key]=persisted[key];
    if (![s[@"speed"] doubleValue] || [s[@"speed"] doubleValue]<.5 || [s[@"speed"] doubleValue]>3) s[@"speed"]=@1;
    s[@"timer"]=@0;
    settings=s.copy;
}
void RSSet(NSString *key, NSNumber *value) {
    NSCAssert(NSThread.isMainThread,@"preferences on main thread");
    if (!key.length || !value) return;
    NSMutableDictionary *s=settings.mutableCopy;
    s[key]=value;
    NSDictionary *snapshot=s.copy;
    NSDictionary *prior=settings;
    os_unfair_lock_lock(&guard);
    settings=snapshot;
    os_unfair_lock_unlock(&guard);
    (void)prior;
    [s removeObjectForKey:@"timer"];
    [NSUserDefaults.standardUserDefaults setObject:s forKey:group];
    [NSNotificationCenter.defaultCenter postNotificationName:RSChanged object:key];
}
