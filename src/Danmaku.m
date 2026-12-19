// Real-comment Danmaku (bullet chat) overlay for Facebook Reels 579.0.0 and 590.1.0.
#import "Studio.h"
#import "DanmakuRules.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>

static const NSUInteger kMaxCachedReels = 40;
static const NSUInteger kMaxCommentsPerReel = 80;
enum { kMaxLanes = 16 };

static char overlayKey;
static char requestedKey;
static os_unfair_lock storeLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *commentStore;
static NSMutableArray<NSString *> *storeLRU;
static NSMapTable<NSString *, id> *inlineManagers;
static NSHashTable<UIViewController *> *attachedVCs;
static NSString *activeVideoID;

static IMP oldInlineInit590, oldInlineInit579, oldInlineCandidates, oldInlinePresent;
static IMP oldRespInit579;
static IMP oldStreamInitLoad, oldStreamLive, oldStreamPosted;
static IMP oldAnnInitLoad, oldAnnLive, oldAnnPosted;

static id dmObj(id o, const char *name) {
    return RKMatch(o, name, "@16@0:8") ? ((id(*)(id, SEL))objc_msgSend)(o, sel_registerName(name)) : nil;
}
static NSString *dmVideoID(id val) {
    if ([val isKindOfClass:NSNumber.class]) val = [val stringValue];
    if (![val isKindOfClass:NSString.class]) return nil;
    NSString *s = (NSString *)val;
    if (!s.length || s.length > 32) return nil;
    NSCharacterSet *nonDigits = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    return [s rangeOfCharacterFromSet:nonDigits].location == NSNotFound ? s : nil;
}
static NSString *dmCleanText(id val, NSUInteger maxLen) {
    if ([val isKindOfClass:NSAttributedString.class]) val = ((NSAttributedString *)val).string;
    if (![val isKindOfClass:NSString.class]) return nil;
    NSArray<NSString *> *parts = [(NSString *)val componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<NSString *> *keep = [NSMutableArray arrayWithCapacity:parts.count];
    for (NSString *p in parts) if (p.length) [keep addObject:p];
    if (!keep.count) return nil;
    NSString *joined = [keep componentsJoinedByString:@" "];
    if (joined.length > maxLen) {
        NSRange r = [joined rangeOfComposedCharacterSequenceAtIndex:maxLen - 1];
        NSUInteger cut = r.location > 0 ? r.location : NSMaxRange(r);
        joined = [[joined substringToIndex:MIN(cut, joined.length)] stringByAppendingString:@"…"];
    }
    return joined;
}
static NSString *readStringIvar(id obj, const char *ivarName) {
    if (!obj) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), ivarName);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || strcmp(enc, "@\"NSString\"") != 0) return nil;
    id val = object_getIvar(obj, iv);
    return [val isKindOfClass:NSString.class] ? (NSString *)val : nil;
}
static void ensureStores(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        commentStore = [NSMutableDictionary dictionary];
        storeLRU = [NSMutableArray array];
        inlineManagers = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory
                                               valueOptions:NSPointerFunctionsWeakMemory];
        attachedVCs = NSHashTable.weakObjectsHashTable;
    });
}
static void recordComment(NSString *videoID, NSString *commentID, NSString *author, NSString *text, BOOL isMine) {
    NSString *vid = dmVideoID(videoID);
    NSString *body = dmCleanText(text, 110);
    if (!body.length) return;
    NSString *name = dmCleanText(author, 32);
    NSString *cid = [commentID isKindOfClass:NSString.class] && commentID.length ? commentID : nil;
    ensureStores();
    if (!vid.length) {
        os_unfair_lock_lock(&storeLock);
        vid = activeVideoID;
        os_unfair_lock_unlock(&storeLock);
    }
    if (!vid.length) return;

    NSMutableDictionary *entry = [@{@"text": body, @"mine": @(isMine)} mutableCopy];
    if (cid.length) entry[@"id"] = cid;
    if (name.length) entry[@"author"] = name;

    os_unfair_lock_lock(&storeLock);
    NSMutableArray<NSDictionary *> *list = commentStore[vid];
    if (!list) {
        list = [NSMutableArray array];
        commentStore[vid] = list;
    } else {
        for (NSDictionary *existing in list) {
            if (cid.length && [existing[@"id"] isEqual:cid]) {
                os_unfair_lock_unlock(&storeLock);
                return;
            }
            if ([existing[@"text"] isEqual:body]) {
                os_unfair_lock_unlock(&storeLock);
                return;
            }
        }
    }
    if (isMine) [list insertObject:entry atIndex:0];
    else [list addObject:entry];
    if (list.count > kMaxCommentsPerReel) [list removeObjectAtIndex:isMine ? list.count - 1 : 0];
    [storeLRU removeObject:vid];
    [storeLRU addObject:vid];
    while (storeLRU.count > kMaxCachedReels) {
        NSString *evict = storeLRU.firstObject;
        [storeLRU removeObjectAtIndex:0];
        [commentStore removeObjectForKey:evict];
    }
    os_unfair_lock_unlock(&storeLock);

    if (isMine) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:@"RSDanmakuBurst" object:vid userInfo:entry];
        });
    }
}
static NSArray<NSDictionary *> *commentsForVideo(NSString *videoID) {
    NSString *vid = dmVideoID(videoID);
    if (!vid.length) return @[];
    ensureStores();
    os_unfair_lock_lock(&storeLock);
    NSArray<NSDictionary *> *copy = commentStore[vid] ? [commentStore[vid] copy] : @[];
    os_unfair_lock_unlock(&storeLock);
    return copy;
}
static void registerInlineManager(id mgr, NSString *videoID) {
    NSString *vid = dmVideoID(videoID);
    if (!mgr || !vid.length) return;
    ensureStores();
    os_unfair_lock_lock(&storeLock);
    [inlineManagers setObject:mgr forKey:vid];
    os_unfair_lock_unlock(&storeLock);
}
static void requestInlineOnce(id mgr) {
    if (!mgr || !RSOn(@"danmaku")) return;
    if (objc_getAssociatedObject(mgr, &requestedKey)) return;
    if (!RKMatch(mgr, "_requestInlineComment", "v16@0:8")) return;
    objc_setAssociatedObject(mgr, &requestedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        ((void(*)(id, SEL))objc_msgSend)(mgr, sel_registerName("_requestInlineComment"));
    } @catch (NSException *exc) {
    }
}
static void ingestInlineResponse(id resp, NSString *videoID) {
    if (!resp) return;
    NSString *cid = dmObj(resp, "commentId");
    NSString *text = dmObj(resp, "commentText");
    NSString *author = dmObj(resp, "author");
    recordComment(videoID, cid, author, text, NO);
}
static void ingestGenericComment(id obj, NSString *videoID, BOOL isMine) {
    if (!obj) return;
    @try {
        NSString *cid = dmObj(obj, "graphQLID") ?: dmObj(obj, "commentID") ?: dmObj(obj, "commentId");
        id body = dmObj(obj, "body");
        NSString *text = dmObj(body, "text");
        if (!text.length) text = dmObj(obj, "commentText");
        if (!text.length) text = dmObj(dmObj(obj, "message"), "text");
        if (!text.length && [body isKindOfClass:NSString.class]) text = (NSString *)body;
        id authorObj = dmObj(obj, "author");
        NSString *author = [authorObj isKindOfClass:NSString.class]
            ? (NSString *)authorObj : dmObj(authorObj, "name");
        recordComment(videoID, cid, author, text, isMine);
    } @catch (NSException *exc) {
    }
}
static NSString *videoIDForCommentStream(id streamVC) {
    if (streamVC) {
        @try {
            id mgr = dmObj(streamVC, "feedbackTargetManager");
            id target = dmObj(mgr, "target");
            NSString *vid = dmVideoID(dmObj(target, "videoID")) ?: dmVideoID(dmObj(target, "graphQLID"));
            if (vid.length) return vid;
        } @catch (NSException *exc) {
        }
    }
    os_unfair_lock_lock(&storeLock);
    NSString *vid = activeVideoID;
    os_unfair_lock_unlock(&storeLock);
    return vid;
}

@interface RSDanmakuBullet : NSObject
@property(nonatomic, strong) CATextLayer *layer;
@property(nonatomic) double expiresAt;
@end
@implementation RSDanmakuBullet
@end

@interface RSDanmakuOverlayView : UIView
@property(nonatomic, copy) NSString *videoID;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) NSMutableArray<RSDanmakuBullet *> *bullets;
@property(nonatomic) NSUInteger cursor;
@property(nonatomic) BOOL paused;
- (void)start;
- (void)stopAndClear:(BOOL)clear;
- (void)launchEntry:(NSDictionary *)entry force:(BOOL)force;
- (void)refreshStyle;
@end

@implementation RSDanmakuOverlayView {
    double _laneClearAt[kMaxLanes];
    double _laneEndAt[kMaxLanes];
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = YES;
        _bullets = [NSMutableArray array];
        [self resetLanes];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(onBurst:)
                                                   name:@"RSDanmakuBurst" object:nil];
    }
    return self;
}
- (void)dealloc {
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (void)resetLanes {
    for (int i = 0; i < kMaxLanes; i++) {
        _laneClearAt[i] = 0.0;
        _laneEndAt[i] = 0.0;
    }
}
- (void)onBurst:(NSNotification *)note {
    if (!RSOn(@"danmaku") || self.paused || !self.window) return;
    NSString *vid = note.object;
    if (!vid.length || ![vid isEqual:self.videoID]) return;
    if ([note.userInfo isKindOfClass:NSDictionary.class]) {
        [self launchEntry:note.userInfo force:YES];
    }
}
- (void)start {
    self.paused = NO;
    self.hidden = !RSOn(@"danmaku") || RSSplitIsActive();
    if (self.hidden) {
        [self stopAndClear:YES];
        return;
    }
    if (!self.timer) {
        __weak typeof(self) weak = self;
        self.timer = [NSTimer scheduledTimerWithTimeInterval:0.48 repeats:YES block:^(NSTimer *t) {
            [weak tick];
        }];
        self.timer.tolerance = 0.08;
    }
    dispatch_async(dispatch_get_main_queue(), ^{ [self tick]; });
}
- (void)stopAndClear:(BOOL)clear {
    self.paused = YES;
    [self.timer invalidate];
    self.timer = nil;
    if (clear) {
        for (RSDanmakuBullet *b in self.bullets) {
            [b.layer removeAllAnimations];
            [b.layer removeFromSuperlayer];
        }
        [self.bullets removeAllObjects];
        [self resetLanes];
        self.cursor = 0;
    }
}
- (void)refreshStyle {
    BOOL shouldShow = RSOn(@"danmaku") && !RSSplitIsActive();
    self.hidden = !shouldShow;
    if (!shouldShow) {
        [self stopAndClear:YES];
        return;
    }
    double opacity = rsDanmakuClampOpacity(RSNumber(@"danmakuOpacity"));
    for (RSDanmakuBullet *b in self.bullets) {
        b.layer.opacity = (float)opacity;
    }
    [self start];
}
- (void)pruneExpired:(double)now {
    NSMutableIndexSet *drop = nil;
    for (NSUInteger i = 0; i < self.bullets.count; i++) {
        RSDanmakuBullet *b = self.bullets[i];
        if (now >= b.expiresAt) {
            [b.layer removeFromSuperlayer];
            if (!drop) drop = [NSMutableIndexSet indexSet];
            [drop addIndex:i];
        }
    }
    if (drop) [self.bullets removeObjectsAtIndexes:drop];
}
- (void)tick {
    if (self.paused || !self.window || !RSOn(@"danmaku") || RSSplitIsActive()) return;
    double now = CACurrentMediaTime();
    [self pruneExpired:now];
    if (!self.videoID.length || self.bounds.size.width < 120 || self.bounds.size.height < 180) return;
    NSArray<NSDictionary *> *pool = commentsForVideo(self.videoID);
    if (!pool.count) return;
    // Keep at most 18 concurrent bullets on screen so Reels stay readable.
    if (self.bullets.count >= 18) return;
    NSUInteger idx = self.cursor % pool.count;
    self.cursor = (self.cursor + 1) % pool.count;
    [self launchEntry:pool[idx] force:NO];
}
- (void)launchEntry:(NSDictionary *)entry force:(BOOL)force {
    if (!entry || !self.window || self.bounds.size.width < 120) return;
    NSString *body = entry[@"text"];
    if (!body.length) return;
    BOOL isMine = [entry[@"mine"] boolValue];
    NSString *author = RSOn(@"danmakuAuthor") ? entry[@"author"] : nil;
    NSString *display = author.length ? [NSString stringWithFormat:@"%@: %@", author, body] : body;

    double fontSize = rsDanmakuClampFontSize(RSNumber(@"danmakuFontSize"));
    double opacity = rsDanmakuClampOpacity(RSNumber(@"danmakuOpacity"));
    double speedMult = rsDanmakuClampSpeed(RSNumber(@"danmakuSpeed"));
    int region = (int)llround(RSNumber(@"danmakuRegion"));

    UIFont *font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold];
    CGSize measured = [display sizeWithAttributes:@{NSFontAttributeName: font}];
    CGFloat padX = isMine ? 14.0 : 4.0;
    CGFloat textW = ceil(measured.width) + padX;
    CGFloat textH = ceil(measured.height) + 6.0;
    CGFloat lineH = textH + 7.0;

    CGFloat topInset = self.safeAreaInsets.top + 52.0;
    CGFloat availH = MAX(lineH, (self.bounds.size.height - topInset) * rsDanmakuRegionRatio(region));
    int lanes = rsDanmakuLaneCount(availH, lineH, kMaxLanes);
    if (lanes <= 0) return;

    double screenW = self.bounds.size.width;
    double duration = rsDanmakuDuration(screenW, textW, speedMult);
    double now = CACurrentMediaTime();
    int lane = rsDanmakuPickLane(_laneClearAt, _laneEndAt, lanes, now, screenW, textW, duration);
    if (lane < 0) {
        if (!force) return;
        lane = 0;
    }

    _laneClearAt[lane] = rsDanmakuClearTime(now, screenW, textW, duration, 32.0);
    _laneEndAt[lane] = now + duration;

    CATextLayer *tl = [CATextLayer layer];
    tl.string = display;
    tl.font = (__bridge CFTypeRef)font;
    tl.fontSize = fontSize;
    tl.foregroundColor = isMine
        ? [UIColor colorWithRed:1.0 green:0.92 blue:0.45 alpha:1.0].CGColor
        : UIColor.whiteColor.CGColor;
    tl.alignmentMode = kCAAlignmentCenter;
    tl.contentsScale = UIScreen.mainScreen.scale;
    tl.opacity = (float)opacity;
    tl.shadowColor = UIColor.blackColor.CGColor;
    tl.shadowOpacity = 0.88f;
    tl.shadowOffset = CGSizeMake(0.0, 1.0);
    tl.shadowRadius = 1.6;
    if (isMine) {
        tl.borderColor = [UIColor colorWithRed:1.0 green:0.92 blue:0.45 alpha:0.85].CGColor;
        tl.borderWidth = 1.0;
        tl.cornerRadius = textH * 0.5;
        tl.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35].CGColor;
    }

    CGFloat y = topInset + lane * lineH + textH * 0.5;
    CGFloat startX = screenW + textW * 0.5 + 8.0;
    CGFloat endX = -textW * 0.5 - 8.0;
    tl.bounds = CGRectMake(0.0, 0.0, textW, textH);
    tl.position = CGPointMake(endX, y);
    [self.layer addSublayer:tl];

    CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"position.x"];
    anim.fromValue = @(startX);
    anim.toValue = @(endX);
    anim.duration = duration;
    anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    anim.fillMode = kCAFillModeForwards;
    anim.removedOnCompletion = YES;
    [tl addAnimation:anim forKey:@"dmScroll"];

    RSDanmakuBullet *bullet = [RSDanmakuBullet new];
    bullet.layer = tl;
    bullet.expiresAt = now + duration + 0.12;
    [self.bullets addObject:bullet];
}
@end

static RSDanmakuOverlayView *overlayForVC(UIViewController *vc, BOOL create) {
    if (!vc || !vc.viewIfLoaded) return nil;
    RSDanmakuOverlayView *ov = objc_getAssociatedObject(vc, &overlayKey);
    if (!ov && create) {
        UIView *host = vc.viewIfLoaded;
        ov = [[RSDanmakuOverlayView alloc] initWithFrame:host.bounds];
        ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [host addSubview:ov];
        objc_setAssociatedObject(vc, &overlayKey, ov, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return ov;
}
void RSDanmakuAttach(UIViewController *vc) {
    if (!NSThread.isMainThread || !vc) return;
    ensureStores();
    [attachedVCs addObject:vc];
    RSDanmakuOverlayView *ov = overlayForVC(vc, RSOn(@"danmaku"));
    if (ov) {
        ov.frame = vc.viewIfLoaded.bounds;
        [ov refreshStyle];
    }
}
void RSDanmakuDetach(UIViewController *vc) {
    if (!NSThread.isMainThread || !vc) return;
    [attachedVCs removeObject:vc];
    RSDanmakuOverlayView *ov = objc_getAssociatedObject(vc, &overlayKey);
    if (ov) [ov stopAndClear:YES];
}
void RSDanmakuSetVideo(UIViewController *vc, NSString *videoID) {
    if (!NSThread.isMainThread || !vc) return;
    NSString *vid = dmVideoID(videoID);
    if (!vid.length) return;
    ensureStores();
    os_unfair_lock_lock(&storeLock);
    activeVideoID = vid;
    id mgr = [inlineManagers objectForKey:vid];
    os_unfair_lock_unlock(&storeLock);
    if (mgr && RSOn(@"danmaku")) requestInlineOnce(mgr);

    RSDanmakuOverlayView *ov = overlayForVC(vc, RSOn(@"danmaku"));
    if (!ov) return;
    if (![ov.videoID isEqual:vid]) {
        [ov stopAndClear:YES];
        ov.videoID = vid;
    }
    if (RSOn(@"danmaku") && !RSSplitIsActive()) [ov start];
}
void RSDanmakuIngestStory(id story, NSString *fallbackVideoID) {
    if (!story || !RSOn(@"danmaku")) return;
    @try {
        id feedback = dmObj(story, "feedback");
        id conn = dmObj(feedback, "topLevelComments");
        id edges = dmObj(conn, "edges");
        if (![edges isKindOfClass:NSArray.class]) return;
        for (id edge in (NSArray *)edges) {
            id node = dmObj(edge, "node");
            if (node) ingestGenericComment(node, fallbackVideoID, NO);
        }
    } @catch (NSException *exc) {
    }
}
NSUInteger RSDanmakuCountForCurrent(void) {
    os_unfair_lock_lock(&storeLock);
    NSString *vid = activeVideoID;
    os_unfair_lock_unlock(&storeLock);
    return vid.length ? commentsForVideo(vid).count : 0;
}
void RSDanmakuTriggerFetchForCurrent(void) {
    os_unfair_lock_lock(&storeLock);
    NSString *vid = activeVideoID;
    id mgr = vid.length ? [inlineManagers objectForKey:vid] : nil;
    os_unfair_lock_unlock(&storeLock);
    if (mgr) requestInlineOnce(mgr);
}

typedef __attribute__((ns_returns_retained)) id (*RSDMInit590Fn)(
    __attribute__((ns_consumed)) id, SEL, id, id, id, double, BOOL);
typedef __attribute__((ns_returns_retained)) id (*RSDMInit579Fn)(
    __attribute__((ns_consumed)) id, SEL, id, id, double, BOOL, BOOL, BOOL);
typedef __attribute__((ns_returns_retained)) id (*RSDMResp579Fn)(
    __attribute__((ns_consumed)) id, SEL, id, id, id, id);

static __attribute__((ns_returns_retained)) id dmInlineInit590(
    __attribute__((ns_consumed)) id self, SEL cmd, id session, id videoID, id mfcID, double durMs, BOOL isHDR) {
    id out = oldInlineInit590 ? ((RSDMInit590Fn)oldInlineInit590)(self, cmd, session, videoID, mfcID, durMs, isHDR) : nil;
    if (out) {
        registerInlineManager(out, videoID);
        if (RSOn(@"danmaku")) {
            __weak id weakMgr = out;
            dispatch_async(dispatch_get_main_queue(), ^{ requestInlineOnce(weakMgr); });
        }
    }
    return out;
}
static __attribute__((ns_returns_retained)) id dmInlineInit579(
    __attribute__((ns_consumed)) id self, SEL cmd, id session, id videoID, double durMs, BOOL isHDR, BOOL isXAR, BOOL fetchPic) {
    id out = oldInlineInit579 ? ((RSDMInit579Fn)oldInlineInit579)(self, cmd, session, videoID, durMs, isHDR, isXAR, fetchPic) : nil;
    if (out) {
        registerInlineManager(out, videoID);
        if (RSOn(@"danmaku")) {
            __weak id weakMgr = out;
            dispatch_async(dispatch_get_main_queue(), ^{ requestInlineOnce(weakMgr); });
        }
    }
    return out;
}
static void dmInlineCandidates(id self, SEL cmd, id candidates, BOOL enableWheel) {
    if (oldInlineCandidates) ((void(*)(id, SEL, id, BOOL))oldInlineCandidates)(self, cmd, candidates, enableWheel);
    NSString *vid = readStringIvar(self, "_videoID");
    if ([candidates isKindOfClass:NSArray.class]) {
        for (id resp in (NSArray *)candidates) ingestInlineResponse(resp, vid);
    }
}
static void dmInlinePresent(id self, SEL cmd) {
    if (oldInlinePresent) ((void(*)(id, SEL))oldInlinePresent)(self, cmd);
    NSString *vid = readStringIvar(self, "_videoID");
    id wheel = dmObj(self, "commentWheelResponses");
    if ([wheel isKindOfClass:NSArray.class]) {
        for (id resp in (NSArray *)wheel) ingestInlineResponse(resp, vid);
    }
    ingestInlineResponse(dmObj(self, "response"), vid);
}
static __attribute__((ns_returns_retained)) id dmRespInit579(
    __attribute__((ns_consumed)) id self, SEL cmd, id photoURL, id cid, id text, id author) {
    id out = oldRespInit579 ? ((RSDMResp579Fn)oldRespInit579)(self, cmd, photoURL, cid, text, author) : nil;
    if (out) recordComment(nil, cid, author, text, NO);
    return out;
}
static void dmStreamInitLoad(id self, SEL cmd, id comments, id indexes) {
    if (oldStreamInitLoad) ((void(*)(id, SEL, id, id))oldStreamInitLoad)(self, cmd, comments, indexes);
    if (![comments isKindOfClass:NSArray.class]) return;
    NSString *vid = videoIDForCommentStream(self);
    for (id item in (NSArray *)comments) ingestGenericComment(item, vid, NO);
}
static void dmStreamLive(id self, SEL cmd, id comment, id pos) {
    if (oldStreamLive) ((void(*)(id, SEL, id, id))oldStreamLive)(self, cmd, comment, pos);
    ingestGenericComment(comment, videoIDForCommentStream(self), NO);
}
static void dmStreamPosted(id self, SEL cmd, id comment) {
    if (oldStreamPosted) ((void(*)(id, SEL, id))oldStreamPosted)(self, cmd, comment);
    ingestGenericComment(comment, videoIDForCommentStream(self), YES);
}
static void dmAnnInitLoad(id self, SEL cmd, id comments, id indexes) {
    if (oldAnnInitLoad) ((void(*)(id, SEL, id, id))oldAnnInitLoad)(self, cmd, comments, indexes);
    if (![comments isKindOfClass:NSArray.class]) return;
    NSString *vid = videoIDForCommentStream(nil);
    for (id item in (NSArray *)comments) ingestGenericComment(item, vid, NO);
}
static void dmAnnLive(id self, SEL cmd, id comment, id pos) {
    if (oldAnnLive) ((void(*)(id, SEL, id, id))oldAnnLive)(self, cmd, comment, pos);
    ingestGenericComment(comment, videoIDForCommentStream(nil), NO);
}
static void dmAnnPosted(id self, SEL cmd, id comment) {
    if (oldAnnPosted) ((void(*)(id, SEL, id))oldAnnPosted)(self, cmd, comment);
    ingestGenericComment(comment, videoIDForCommentStream(nil), YES);
}

void RSInstallDanmaku(void) {
    ensureStores();
    Class inlineMgr = objc_getClass("FBShortsInlineCommentsManager");
    RKReplace(inlineMgr, "initWithSession:videoID:mfcStoryID:videoDurationInMs:isHDR:",
              "@52@0:8@16@24@32d40B48", (IMP)dmInlineInit590, &oldInlineInit590);
    RKReplace(inlineMgr, "initWithSession:videoID:videoDurationInMs:isHDR:isXAR:shouldFetchXARProfilePicture:",
              "@52@0:8@16@24d32B40B44B48", (IMP)dmInlineInit579, &oldInlineInit579);
    RKReplace(inlineMgr, "_didFetchCandidates:enableCommentWheel:",
              "v28@0:8@16B24", (IMP)dmInlineCandidates, &oldInlineCandidates);
    RKReplace(inlineMgr, "_presentInlineComment", "v16@0:8", (IMP)dmInlinePresent, &oldInlinePresent);

    Class respCls = objc_getClass("FBShortsInlineCommentResponse");
    RKReplace(respCls, "initWithProfilePhotoUrl:commentId:commentText:author:",
              "@48@0:8@16@24@32@40", (IMP)dmRespInit579, &oldRespInit579);

    Class streamVC = objc_getClass("FBCommentStreamViewController");
    RKReplace(streamVC, "didReceiveCommentsAfterInitialLoad:atIndexes:",
              "v32@0:8@16@24", (IMP)dmStreamInitLoad, &oldStreamInitLoad);
    RKReplace(streamVC, "didReceiveLiveComment:insertionPosition:",
              "v32@0:8@16@24", (IMP)dmStreamLive, &oldStreamLive);
    RKReplace(streamVC, "didReceiveCommentAfterPost:",
              "v24@0:8@16", (IMP)dmStreamPosted, &oldStreamPosted);

    Class ann = objc_getClass("FBFeedbackCommentsSectionComponentListenerAnnouncer");
    RKReplace(ann, "didReceiveCommentsAfterInitialLoad:atIndexes:",
              "v32@0:8@16@24", (IMP)dmAnnInitLoad, &oldAnnInitLoad);
    RKReplace(ann, "didReceiveLiveComment:insertionPosition:",
              "v32@0:8@16@24", (IMP)dmAnnLive, &oldAnnLive);
    RKReplace(ann, "didReceiveCommentAfterPost:",
              "v24@0:8@16", (IMP)dmAnnPosted, &oldAnnPosted);

    [NSNotificationCenter.defaultCenter addObserverForName:RSChanged object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *n) {
        NSString *key = n.object;
        if (![@[@"danmaku", @"danmakuRegion", @"danmakuOpacity", @"danmakuSpeed", @"danmakuFontSize", @"danmakuAuthor"] containsObject:key])
            return;
        if ([key isEqual:@"danmaku"] && RSOn(@"danmaku")) RSDanmakuTriggerFetchForCurrent();
        for (UIViewController *vc in attachedVCs.allObjects) {
            RSDanmakuOverlayView *ov = overlayForVC(vc, RSOn(@"danmaku"));
            if (ov) {
                if ([key isEqual:@"danmaku"] && !ov.videoID.length) {
                    os_unfair_lock_lock(&storeLock);
                    ov.videoID = activeVideoID;
                    os_unfair_lock_unlock(&storeLock);
                }
                [ov refreshStyle];
            }
        }
    }];
}
