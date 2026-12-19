// Real-comment Danmaku (bullet chat) overlay for Facebook Reels 579.0.0 and 590.1.0.
#import "Studio.h"
#import "DanmakuRules.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

static const NSUInteger kMaxCachedReels = 40;
static const NSUInteger kMaxCommentsPerReel = 80;
static const NSUInteger kMaxOwnedManagers = 8;
enum { kMaxLanes = 16 };

static char overlayKey;
static char requestedKey;
static os_unfair_lock storeLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *commentStore;
static NSMutableArray<NSString *> *storeLRU;
static NSMutableDictionary<NSString *, NSDictionary *> *sessionStore;
static NSMutableDictionary<NSString *, id> *ownedManagers;
static NSMutableArray<NSString *> *ownedManagerLRU;
static NSMutableSet<NSString *> *attemptedVideos;
static NSMutableSet<NSString *> *inflightVideos;
static NSMapTable<NSString *, id> *inlineManagers;
static NSHashTable<UIViewController *> *attachedVCs;
static NSString *activeVideoID;
static __weak id lastKnownSession;
static atomic_int diagReqCount, diagRespCount, diagTopLevelCount;

static IMP oldInlineInit590, oldInlineInit579, oldInlineCandidates, oldInlinePresent;
static IMP oldRespInit590, oldRespInit579;
static IMP oldStreamInitLoad, oldStreamLive, oldStreamPosted, oldStreamFeedback, oldStreamFeedbackSrc;
static IMP oldAnnInitLoad, oldAnnLive, oldAnnPosted;
static IMP oldTopLevelInit, oldTopLevelLive, oldTopLevelPosted;

typedef __attribute__((ns_returns_retained)) id (*RSDMInit590Fn)(
    __attribute__((ns_consumed)) id, SEL, id, id, id, double, BOOL);
typedef __attribute__((ns_returns_retained)) id (*RSDMInit579Fn)(
    __attribute__((ns_consumed)) id, SEL, id, id, double, BOOL, BOOL, BOOL);
typedef __attribute__((ns_returns_retained)) id (*RSDMResp590Fn)(
    __attribute__((ns_consumed)) id, SEL, id, id, id, id, id, double);
typedef __attribute__((ns_returns_retained)) id (*RSDMResp579Fn)(
    __attribute__((ns_consumed)) id, SEL, id, id, id, id);
typedef __attribute__((ns_returns_retained)) id (*RSDMTopLevelInitFn)(
    __attribute__((ns_consumed)) id, SEL, id, id, id, id);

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
        sessionStore = [NSMutableDictionary dictionary];
        ownedManagers = [NSMutableDictionary dictionary];
        ownedManagerLRU = [NSMutableArray array];
        attemptedVideos = [NSMutableSet set];
        inflightVideos = [NSMutableSet set];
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
        [sessionStore removeObjectForKey:evict];
    }
    os_unfair_lock_unlock(&storeLock);

    if (isMine) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:@"RSDanmakuBurst" object:vid userInfo:entry];
        });
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:@"RSDanmakuNewData" object:vid];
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
static void ingestInlineResponse(id resp, NSString *videoID) {
    if (!resp) return;
    NSString *cid = dmObj(resp, "commentId");
    NSString *text = dmObj(resp, "commentText");
    NSString *author = dmObj(resp, "author");
    recordComment(videoID, cid, author, text, NO);
}
static void requestInlineOnce(id mgr, NSString *videoID) {
    if (!mgr || !RSOn(@"danmaku")) return;
    if (objc_getAssociatedObject(mgr, &requestedKey)) return;
    SEL sel = NULL;
    if (RKMatch(mgr, "_requestInlineCommentForFB", "v16@0:8")) {
        sel = sel_registerName("_requestInlineCommentForFB");
    } else if (RKMatch(mgr, "_requestInlineComment", "v16@0:8")) {
        sel = sel_registerName("_requestInlineComment");
    }
    if (!sel) return;
    objc_setAssociatedObject(mgr, &requestedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (videoID.length) {
        os_unfair_lock_lock(&storeLock);
        [inflightVideos addObject:videoID];
        os_unfair_lock_unlock(&storeLock);
    }
    atomic_fetch_add(&diagReqCount, 1);
    @try {
        ((void(*)(id, SEL))objc_msgSend)(mgr, sel);
    } @catch (NSException *exc) {
        if (videoID.length) {
            os_unfair_lock_lock(&storeLock);
            [inflightVideos removeObject:videoID];
            os_unfair_lock_unlock(&storeLock);
        }
    }
}

@interface RSDanmakuInlineDelegate : NSObject
@property(nonatomic, copy) NSString *videoID;
@property(nonatomic, weak) id manager;
- (void)shortsInlineCommentsManagerRequestDidComplete:(BOOL)success inlineCommentText:(NSAttributedString *)text;
- (void)shortsInlineCommentsManagerShouldHideComment;
@end
@implementation RSDanmakuInlineDelegate
- (void)shortsInlineCommentsManagerRequestDidComplete:(BOOL)success inlineCommentText:(NSAttributedString *)text {
    atomic_fetch_add(&diagRespCount, 1);
    NSString *vid = self.videoID;
    os_unfair_lock_lock(&storeLock);
    if (vid.length) [inflightVideos removeObject:vid];
    os_unfair_lock_unlock(&storeLock);

    id mgr = self.manager;
    if (mgr) {
        id wheel = dmObj(mgr, "commentWheelResponses");
        if ([wheel isKindOfClass:NSArray.class]) {
            for (id resp in (NSArray *)wheel) ingestInlineResponse(resp, vid);
        }
        ingestInlineResponse(dmObj(mgr, "response"), vid);
    }
    if (success && text.length) {
        NSString *raw = [text isKindOfClass:NSAttributedString.class] ? text.string : (NSString *)text;
        recordComment(vid, nil, nil, raw, NO);
    }
}
- (void)shortsInlineCommentsManagerShouldHideComment {
}
@end

static char delegateKey;
static void fetchCommentsForVideoWithSession(NSString *vid) {
    if (!NSThread.isMainThread || !RSOn(@"danmaku") || !vid.length) return;
    ensureStores();
    os_unfair_lock_lock(&storeLock);
    BOOL hasExisting = commentStore[vid].count > 0;
    BOOL tried = [attemptedVideos containsObject:vid];
    id existingMgr = [inlineManagers objectForKey:vid];
    NSDictionary *sessInfo = sessionStore[vid];
    os_unfair_lock_unlock(&storeLock);

    if (hasExisting) return;
    if (existingMgr) {
        requestInlineOnce(existingMgr, vid);
        return;
    }
    if (tried && !existingMgr) return;
    id session = sessInfo[@"session"] ?: lastKnownSession;
    if (!session) return;
    Class mgrCls = objc_getClass("FBShortsInlineCommentsManager");
    if (!mgrCls) return;

    os_unfair_lock_lock(&storeLock);
    [attemptedVideos addObject:vid];
    os_unfair_lock_unlock(&storeLock);

    double durMs = [sessInfo[@"durMs"] doubleValue];
    if (!isfinite(durMs) || durMs <= 0.0) durMs = 15000.0;
    NSString *storyID = sessInfo[@"storyID"];

    @try {
        id mgr = nil;
        SEL init590 = sel_registerName("initWithSession:videoID:mfcStoryID:videoDurationInMs:isHDR:");
        SEL init579 = sel_registerName("initWithSession:videoID:videoDurationInMs:isHDR:isXAR:shouldFetchXARProfilePicture:");
        if (oldInlineInit590) {
            mgr = ((RSDMInit590Fn)oldInlineInit590)(
                [mgrCls alloc], init590, session, vid, storyID, durMs, NO);
        } else if (oldInlineInit579) {
            mgr = ((RSDMInit579Fn)oldInlineInit579)(
                [mgrCls alloc], init579, session, vid, durMs, NO, NO, NO);
        }
        if (!mgr) return;
        RSDanmakuInlineDelegate *del = [RSDanmakuInlineDelegate new];
        del.videoID = vid;
        del.manager = mgr;
        objc_setAssociatedObject(mgr, &delegateKey, del, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (RKMatch(mgr, "setDelegate:", "v24@0:8@16")) {
            ((void(*)(id, SEL, id))objc_msgSend)(mgr, sel_registerName("setDelegate:"), del);
        }
        os_unfair_lock_lock(&storeLock);
        ownedManagers[vid] = mgr;
        [ownedManagerLRU removeObject:vid];
        [ownedManagerLRU addObject:vid];
        while (ownedManagerLRU.count > kMaxOwnedManagers) {
            NSString *evict = ownedManagerLRU.firstObject;
            [ownedManagerLRU removeObjectAtIndex:0];
            [ownedManagers removeObjectForKey:evict];
        }
        [inlineManagers setObject:mgr forKey:vid];
        os_unfair_lock_unlock(&storeLock);
        requestInlineOnce(mgr, vid);
    } @catch (NSException *exc) {
    }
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
        if (text.length) atomic_fetch_add(&diagTopLevelCount, 1);
        recordComment(videoID, cid, author, text, isMine);
    } @catch (NSException *exc) {
    }
}
static void ingestFeedback(id feedback, NSString *videoID) {
    if (!feedback) return;
    @try {
        id conn = dmObj(feedback, "topLevelComments");
        id edges = dmObj(conn, "edges");
        if ([edges isKindOfClass:NSArray.class] || [edges isKindOfClass:NSOrderedSet.class]) {
            for (id edge in edges) {
                id node = dmObj(edge, "node") ?: edge;
                if (node) ingestGenericComment(node, videoID, NO);
            }
        }
        id nodes = dmObj(conn, "nodes");
        if ([nodes isKindOfClass:NSArray.class] || [nodes isKindOfClass:NSOrderedSet.class]) {
            for (id node in nodes) {
                if (node) ingestGenericComment(node, videoID, NO);
            }
        }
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
@property(nonatomic, strong) UILabel *label;
@property(nonatomic) double expiresAt;
@end
@implementation RSDanmakuBullet
@end

@interface RSDanmakuOverlayView : UIView
@property(nonatomic, weak) UIViewController *ownerVC;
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
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(onNewData:)
                                                   name:@"RSDanmakuNewData" object:nil];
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
- (void)ensureZOrder {
    UIView *parent = self.superview;
    if (!parent) return;
    [parent bringSubviewToFront:self];
    if (self.ownerVC) RSBringOverlayButtonsToFront(self.ownerVC);
}
- (void)onBurst:(NSNotification *)note {
    if (!RSOn(@"danmaku") || self.paused || !self.window) return;
    NSString *vid = note.object;
    if (!vid.length || ![vid isEqual:self.videoID]) return;
    if ([note.userInfo isKindOfClass:NSDictionary.class]) {
        [self ensureZOrder];
        [self launchEntry:note.userInfo force:YES];
    }
}
- (void)onNewData:(NSNotification *)note {
    if (!RSOn(@"danmaku") || self.paused || !self.window) return;
    NSString *vid = note.object;
    if (!vid.length || ![vid isEqual:self.videoID]) return;
    if (self.bullets.count < 3) [self tick];
}
- (void)start {
    self.paused = NO;
    self.hidden = !RSOn(@"danmaku") || RSSplitIsActive();
    if (self.hidden) {
        [self stopAndClear:YES];
        return;
    }
    [self ensureZOrder];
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
            [b.label.layer removeAllAnimations];
            [b.label removeFromSuperview];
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
        b.label.alpha = opacity;
    }
    [self start];
}
- (void)pruneExpired:(double)now {
    NSMutableIndexSet *drop = nil;
    for (NSUInteger i = 0; i < self.bullets.count; i++) {
        RSDanmakuBullet *b = self.bullets[i];
        if (now >= b.expiresAt) {
            [b.label removeFromSuperview];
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
    if (self.bullets.count >= 18) return;
    [self ensureZOrder];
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

    UIFont *font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightBold];
    UIColor *fg = isMine
        ? [UIColor colorWithRed:1.0 green:0.92 blue:0.45 alpha:1.0]
        : UIColor.whiteColor;
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: fg,
        NSStrokeColorAttributeName: [UIColor colorWithWhite:0.0 alpha:0.88],
        NSStrokeWidthAttributeName: @(-2.6)
    };
    NSAttributedString *attrText = [[NSAttributedString alloc] initWithString:display attributes:attrs];
    CGSize measured = [attrText size];
    CGFloat padX = isMine ? 16.0 : 8.0;
    CGFloat textW = ceil(measured.width) + padX;
    CGFloat textH = ceil(measured.height) + 6.0;
    CGFloat lineH = textH + 7.0;

    CGFloat topInset = self.safeAreaInsets.top + 54.0;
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

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(screenW + 8.0, topInset + lane * lineH, textW, textH)];
    label.attributedText = attrText;
    label.textAlignment = NSTextAlignmentCenter;
    label.alpha = opacity;
    label.userInteractionEnabled = NO;
    label.layer.shadowColor = UIColor.blackColor.CGColor;
    label.layer.shadowOpacity = 0.78f;
    label.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    label.layer.shadowRadius = 1.5;
    if (isMine) {
        label.layer.borderColor = [UIColor colorWithRed:1.0 green:0.92 blue:0.45 alpha:0.9].CGColor;
        label.layer.borderWidth = 1.0;
        label.layer.cornerRadius = textH * 0.5;
        label.layer.masksToBounds = YES;
        label.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.38];
    }
    [self addSubview:label];

    CGFloat endX = -textW - 12.0;
    [UIView animateWithDuration:duration delay:0.0
                        options:UIViewAnimationOptionCurveLinear | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        CGRect f = label.frame;
        f.origin.x = endX;
        label.frame = f;
    } completion:^(BOOL finished) {
        [label removeFromSuperview];
    }];

    RSDanmakuBullet *bullet = [RSDanmakuBullet new];
    bullet.label = label;
    bullet.expiresAt = now + duration + 0.15;
    [self.bullets addObject:bullet];
}
@end

static RSDanmakuOverlayView *overlayForVC(UIViewController *vc, BOOL create) {
    if (!vc || !vc.viewIfLoaded) return nil;
    RSDanmakuOverlayView *ov = objc_getAssociatedObject(vc, &overlayKey);
    if (!ov && create) {
        UIView *host = vc.viewIfLoaded;
        ov = [[RSDanmakuOverlayView alloc] initWithFrame:host.bounds];
        ov.ownerVC = vc;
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
void RSDanmakuRegisterSession(id session, NSString *videoID, double durationSeconds, NSString *storyID) {
    if (session) lastKnownSession = session;
    NSString *vid = dmVideoID(videoID);
    if (!session || !vid.length) return;
    ensureStores();
    NSMutableDictionary *info = [@{@"session": session} mutableCopy];
    if (isfinite(durationSeconds) && durationSeconds > 0.0) info[@"durMs"] = @(durationSeconds * 1000.0);
    if ([storyID isKindOfClass:NSString.class] && storyID.length) info[@"storyID"] = storyID;
    os_unfair_lock_lock(&storeLock);
    sessionStore[vid] = info;
    os_unfair_lock_unlock(&storeLock);
    if (RSOn(@"danmaku")) {
        dispatch_async(dispatch_get_main_queue(), ^{
            fetchCommentsForVideoWithSession(vid);
        });
    }
}
void RSDanmakuCaptureComponent(id component) {
    if (!component) return;
    id session = dmObj(component, "session");
    if (!session) return;
    lastKnownSession = session;
    id frag = dmObj(component, "fragment");
    NSString *vid = dmVideoID(dmObj(frag, "graphQLID"));
    if (vid.length) RSDanmakuRegisterSession(session, vid, 0.0, nil);
}
void RSDanmakuSetVideo(UIViewController *vc, NSString *videoID) {
    if (!NSThread.isMainThread || !vc) return;
    NSString *vid = dmVideoID(videoID);
    if (!vid.length) return;
    ensureStores();
    os_unfair_lock_lock(&storeLock);
    activeVideoID = vid;
    os_unfair_lock_unlock(&storeLock);
    if (RSOn(@"danmaku")) fetchCommentsForVideoWithSession(vid);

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
        ingestFeedback(dmObj(story, "feedback"), fallbackVideoID);
    } @catch (NSException *exc) {
    }
}
NSUInteger RSDanmakuCountForCurrent(void) {
    os_unfair_lock_lock(&storeLock);
    NSString *vid = activeVideoID;
    os_unfair_lock_unlock(&storeLock);
    return vid.length ? commentsForVideo(vid).count : 0;
}
NSString *RSDanmakuDiagSummary(void) {
    os_unfair_lock_lock(&storeLock);
    BOOL hasVid = activeVideoID.length > 0;
    os_unfair_lock_unlock(&storeLock);
    return [NSString stringWithFormat:@"v:%d s:%d q:%d r:%d c:%d",
        hasVid ? 1 : 0, lastKnownSession != nil ? 1 : 0,
        atomic_load(&diagReqCount), atomic_load(&diagRespCount),
        atomic_load(&diagTopLevelCount)];
}
BOOL RSDanmakuIsFetchingCurrent(void) {
    ensureStores();
    os_unfair_lock_lock(&storeLock);
    BOOL fetching = activeVideoID.length && [inflightVideos containsObject:activeVideoID];
    os_unfair_lock_unlock(&storeLock);
    return fetching;
}
void RSDanmakuTriggerFetchForCurrent(void) {
    os_unfair_lock_lock(&storeLock);
    NSString *vid = activeVideoID;
    os_unfair_lock_unlock(&storeLock);
    if (!vid.length) return;
    if (NSThread.isMainThread) fetchCommentsForVideoWithSession(vid);
    else dispatch_async(dispatch_get_main_queue(), ^{ fetchCommentsForVideoWithSession(vid); });
}

static __attribute__((ns_returns_retained)) id dmInlineInit590(
    __attribute__((ns_consumed)) id self, SEL cmd, id session, id videoID, id mfcID, double durMs, BOOL isHDR) {
    id out = oldInlineInit590 ? ((RSDMInit590Fn)oldInlineInit590)(self, cmd, session, videoID, mfcID, durMs, isHDR) : nil;
    if (out) {
        registerInlineManager(out, videoID);
        if (RSOn(@"danmaku")) {
            __weak id weakMgr = out;
            NSString *vidCopy = [videoID isKindOfClass:NSString.class] ? [videoID copy] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ requestInlineOnce(weakMgr, vidCopy); });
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
            NSString *vidCopy = [videoID isKindOfClass:NSString.class] ? [videoID copy] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ requestInlineOnce(weakMgr, vidCopy); });
        }
    }
    return out;
}
static void dmInlineCandidates(id self, SEL cmd, id candidates, BOOL enableWheel) {
    if (oldInlineCandidates) ((void(*)(id, SEL, id, BOOL))oldInlineCandidates)(self, cmd, candidates, enableWheel);
    NSString *vid = readStringIvar(self, "_videoID");
    if (vid.length) {
        os_unfair_lock_lock(&storeLock);
        [inflightVideos removeObject:vid];
        os_unfair_lock_unlock(&storeLock);
    }
    if ([candidates isKindOfClass:NSArray.class]) {
        atomic_fetch_add(&diagRespCount, (int)((NSArray *)candidates).count);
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
static __attribute__((ns_returns_retained)) id dmRespInit590(
    __attribute__((ns_consumed)) id self, SEL cmd, id photoURL, id cid, id text, id author, id authorId, double createdTime) {
    id out = oldRespInit590 ? ((RSDMResp590Fn)oldRespInit590)(self, cmd, photoURL, cid, text, author, authorId, createdTime) : nil;
    if (out) {
        atomic_fetch_add(&diagRespCount, 1);
        recordComment(nil, cid, author, text, NO);
    }
    return out;
}
static __attribute__((ns_returns_retained)) id dmRespInit579(
    __attribute__((ns_consumed)) id self, SEL cmd, id photoURL, id cid, id text, id author) {
    id out = oldRespInit579 ? ((RSDMResp579Fn)oldRespInit579)(self, cmd, photoURL, cid, text, author) : nil;
    if (out) {
        atomic_fetch_add(&diagRespCount, 1);
        recordComment(nil, cid, author, text, NO);
    }
    return out;
}
static void dmStreamFeedback(id self, SEL cmd, id feedback) {
    if (oldStreamFeedback) ((void(*)(id, SEL, id))oldStreamFeedback)(self, cmd, feedback);
    ingestFeedback(feedback, videoIDForCommentStream(self));
}
static void dmStreamFeedbackSrc(id self, SEL cmd, id feedback, NSInteger src) {
    if (oldStreamFeedbackSrc) ((void(*)(id, SEL, id, NSInteger))oldStreamFeedbackSrc)(self, cmd, feedback, src);
    ingestFeedback(feedback, videoIDForCommentStream(self));
}
static __attribute__((ns_returns_retained)) id dmTopLevelInit(
    __attribute__((ns_consumed)) id self, SEL cmd, id response, id feedback, id dataModel, id toolbox) {
    id out = oldTopLevelInit ? ((RSDMTopLevelInitFn)oldTopLevelInit)(self, cmd, response, feedback, dataModel, toolbox) : nil;
    NSString *vid = videoIDForCommentStream(nil);
    ingestFeedback(feedback, vid);
    if (response) {
        ingestFeedback(dmObj(response, "feedback") ?: response, vid);
    }
    if (out) ingestFeedback(dmObj(out, "feedbackWithPaginableArray"), vid);
    return out;
}
static void dmTopLevelLive(id self, SEL cmd, id comment, id pos) {
    if (oldTopLevelLive) ((void(*)(id, SEL, id, id))oldTopLevelLive)(self, cmd, comment, pos);
    ingestGenericComment(comment, videoIDForCommentStream(nil), NO);
}
static void dmTopLevelPosted(id self, SEL cmd, id comment) {
    if (oldTopLevelPosted) ((void(*)(id, SEL, id))oldTopLevelPosted)(self, cmd, comment);
    ingestGenericComment(comment, videoIDForCommentStream(nil), YES);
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
    RKReplace(respCls, "initWithProfilePhotoUrl:commentId:commentText:author:authorId:createdTime:",
              "@64@0:8@16@24@32@40@48d56", (IMP)dmRespInit590, &oldRespInit590);
    RKReplace(respCls, "initWithProfilePhotoUrl:commentId:commentText:author:",
              "@48@0:8@16@24@32@40", (IMP)dmRespInit579, &oldRespInit579);

    Class streamVC = objc_getClass("FBCommentStreamViewController");
    RKReplace(streamVC, "didReceiveCommentsAfterInitialLoad:atIndexes:",
              "v32@0:8@16@24", (IMP)dmStreamInitLoad, &oldStreamInitLoad);
    RKReplace(streamVC, "didReceiveLiveComment:insertionPosition:",
              "v32@0:8@16@24", (IMP)dmStreamLive, &oldStreamLive);
    RKReplace(streamVC, "didReceiveCommentAfterPost:",
              "v24@0:8@16", (IMP)dmStreamPosted, &oldStreamPosted);
    RKReplace(streamVC, "didUpdateFeedback:",
              "v24@0:8@16", (IMP)dmStreamFeedback, &oldStreamFeedback);
    RKReplace(streamVC, "didUpdateFeedback:source:",
              "v32@0:8@16q24", (IMP)dmStreamFeedbackSrc, &oldStreamFeedbackSrc);

    Class topCtrl = objc_getClass("FBCommentStreamTopLevelCommentsController");
    RKReplace(topCtrl, "initWithCommentsQueryResponse:feedback:dataModel:toolbox:",
              "@48@0:8@16@24@32@40", (IMP)dmTopLevelInit, &oldTopLevelInit);
    RKReplace(topCtrl, "didReceiveLiveComment:insertionPosition:",
              "v32@0:8@16@24", (IMP)dmTopLevelLive, &oldTopLevelLive);
    RKReplace(topCtrl, "didReceiveCommentAfterPost:",
              "v24@0:8@16", (IMP)dmTopLevelPosted, &oldTopLevelPosted);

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
