// Facebook 579. All state transitions for a visible Reel run on the main queue.
#import "Studio.h"
#import "PlaybackRules.h"
#import <objc/message.h>
#import <AVFoundation/AVFoundation.h>

static NSString *const savedKey=@"ReelKit579.lastReel";
static NSString *const historyKey=@"ReelKit579.history";
static const NSUInteger maxHistory=50;
static char stateKey;
static IMP finishedIMP,loopIMP,edgeIMP,jumpIMP,minIMP,minRemIMP,likeIMP,waitAnimIMP,delayTapIMP,zoneIMP;
static IMP multiTapIMP,determineDirIMP,withinRemIMP;
static _Thread_local NSInteger rsForcedEdgeDir=-1;
static NSTimer *sleepTimer;
static NSDate *deadline;
static NSHashTable *sessions;
static NSDictionary *previousLaunch,*requested;
static double requestExpires;
static double resumeGraceUntil;
static BOOL pipWasActive;
static double clockNow(void){return NSProcessInfo.processInfo.systemUptime;}
static BOOL isPiPActive(void){
    id m=RKMatch(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),"shared","@16@0:8") ?
        ((id(*)(id,SEL))objc_msgSend)(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),sel_registerName("shared")) : nil;
    return RKMatch(m,"isPictureInPictureActive","B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(m,sel_registerName("isPictureInPictureActive"));
}
static BOOL inResumeGrace(void){
    BOOL active=isPiPActive() || RKFallbackPiPIsActive();
    if (pipWasActive && !active) resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
    pipWasActive=active;
    return active || clockNow()<resumeGraceUntil;
}
void RSGraceAfterPiP(void){
    resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
}
static id obj(id o,const char *s){
    return RKMatch(o,s,"@16@0:8") ? ((id(*)(id,SEL))objc_msgSend)(o,sel_registerName(s)) : nil;
}
static BOOL yes(id o,const char *s){
    return RKMatch(o,s,"B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(o,sel_registerName(s));
}
static double number(id o,const char *s){
    return RKMatch(o,s,"d16@0:8") ? ((double(*)(id,SEL))objc_msgSend)(o,sel_registerName(s)) : NAN;
}
static NSString *keyFor(id p){
    id value=obj(obj(p,"currentVideoPlaybackItem"),"videoID");
    if ([value isKindOfClass:NSNumber.class]) value=[value stringValue];
    if (![value isKindOfClass:NSString.class] || ![value length] || [value length]>32) return nil;
    return [value rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location==NSNotFound?value:nil;
}
static BOOL canChange(id p){
    id m=obj(objc_getClass("_TtC23FBVideoPictureInPicture30FBVideoPictureInPictureManager"),"shared");
    return !yes(m,"isAdBreakActive") && !yes(obj(p,"currentVideoPlaybackItem"),"isLiveStreaming");
}
static void changeBackground(id p,BOOL value){
    if (RKMatch(p,"setEnablePlayInBackground:","v20@0:8B16"))
        ((void(*)(id,SEL,BOOL))objc_msgSend)(p,sel_registerName("setEnablePlayInBackground:"),value);
}
static void changeRate(id p,double speed){
    if (RKMatch(p,"setRate:callsite:","v32@0:8d16@24"))
        ((void(*)(id,SEL,double,id))objc_msgSend)(p,sel_registerName("setRate:callsite:"),speed,@"ReelKit");
}

@interface RSPlaybackSession:NSObject
@property(nonatomic,weak) UIViewController *owner;
@property(nonatomic,weak) id player;
@property(nonatomic,copy) NSString *clip;
@property(nonatomic) double lastTime,updatedAt,lastWrite,lastAdvance,lastRate,lastRateSet;
@property(nonatomic) double pinnedOffsetY;
@property(nonatomic) BOOL hasPinnedOffset;
@property(nonatomic) BOOL bgChanged,oldBackground,visible,returning,advancePending;
- (void)configure;
- (void)releaseBackground;
- (void)save;
- (void)advance:(id)player;
- (BOOL)matches;
@end
static RSPlaybackSession *state(UIViewController *vc){
    return objc_getAssociatedObject(vc,&stateKey);
}
@implementation RSPlaybackSession
- (BOOL)matches {
    return self.visible && self.owner && self.player && [self.clip isEqual:keyFor(self.player)];
}
- (void)releaseBackground {
    if (self.bgChanged) changeBackground(self.player,self.oldBackground);
    self.bgChanged=NO;
}
- (void)configure {
    id p=self.player;
    if (![self matches] || !canChange(p)) return;
    if (RSOn(@"background")) {
        if (!self.bgChanged) {self.oldBackground=yes(p,"allowPlayInBackground");self.bgChanged=YES;}
        if (!yes(p,"allowPlayInBackground")) changeBackground(p,YES);
    } else [self releaseBackground];
    double speed=rsSpeed(RSNumber(@"speed"));
    if (!yes(p,"isPlaying")) return;
    double actual=number(p,"rate");
    BOOL changed=self.lastRate!=speed;
    if ((changed || (speed!=1 && clockNow()-self.lastRateSet>2)) &&
        (speed!=1 || self.lastRate>0) && (!isfinite(actual) || fabs(speed-actual)>.01)) {
        self.lastRateSet=clockNow();self.lastRate=speed;
        changeRate(p,speed);
    } else if (changed) self.lastRate=speed;
}
- (void)save {
    if (![self matches] || !RSOn(@"resume") || !canChange(self.player)) return;
    double t=number(self.player,"currentVideoTime");
    if (!isfinite(t) || t<1 || self.returning) return;
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    NSDictionary *entry=@{@"id":self.clip,@"seconds":@(t)};
    [defaults setObject:entry forKey:savedKey];
    NSArray *existing=[defaults arrayForKey:historyKey];
    NSMutableArray *updated=[NSMutableArray arrayWithCapacity:maxHistory];
    [updated addObject:@{@"id":self.clip,@"seconds":@(t),@"at":@((long long)NSDate.date.timeIntervalSince1970)}];
    if ([existing isKindOfClass:NSArray.class]) {
        for (NSDictionary *item in existing) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSString *itemID=item[@"id"];
            if (![itemID isKindOfClass:NSString.class] || [itemID isEqual:self.clip]) continue;
            [updated addObject:item];
            if (updated.count>=maxHistory) break;
        }
    }
    [defaults setObject:updated forKey:historyKey];
    self.lastWrite=clockNow();
}
- (void)advance:(id)p {
    if (!RSOn(@"auto") || inResumeGrace() || self.advancePending || p!=self.player || ![self matches] ||
        clockNow()-self.lastAdvance<1 || !canChange(p)) return;
    UIScrollView *scroll=obj(self.owner,"mainScrollView");
    if (![scroll isKindOfClass:UIScrollView.class] || !scroll.window) return;
    if (scroll.window.windowScene.activationState!=UISceneActivationStateForegroundActive) return;
    CGFloat initial=scroll.contentOffset.y;
    NSString *key=self.clip;
    self.advancePending=YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,130*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        self.advancePending=NO;
        if (![self matches] || inResumeGrace() || p!=self.player || ![self.clip isEqual:key] || !RSOn(@"auto") ||
            self.owner.presentedViewController || !scroll.window || scroll.isDragging || scroll.isTracking ||
            scroll.isDecelerating || fabs(scroll.contentOffset.y-initial)>2 ||
            scroll.window.windowScene.activationState!=UISceneActivationStateForegroundActive) return;
        double y;
        CGFloat maxY=scroll.contentSize.height-scroll.bounds.size.height+scroll.adjustedContentInset.bottom;
        if (!rsNextPage(initial,scroll.bounds.size.height,maxY,&y)) return;
        self.lastAdvance=clockNow();
        [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,y) animated:YES];
    });
}
@end

static void restorePosition(RSPlaybackSession *s,NSDictionary *entry){
    if (![s matches] || !entry || !RSOn(@"resume") || !canChange(s.player)) return;
    double t=[entry[@"seconds"] doubleValue];
    if (!rsSeekable([entry[@"id"] isEqual:s.clip],t,number(s.player,"duration"))) return;
    if (!RKMatch(s.player,"scrubToPlaybackTime:","v24@0:8d16")) return;
    if ([previousLaunch[@"id"] isEqual:s.clip]) previousLaunch=nil;
    if ([requested[@"id"] isEqual:s.clip]) requested=nil;
    s.returning=YES;
    ((void(*)(id,SEL,double))objc_msgSend)(s.player,sel_registerName("scrubToPlaybackTime:"),t);
    s.returning=NO;
    s.lastWrite=clockNow();
}
void RSOpenReel(NSString *videoID, double seconds) {
    if (![videoID isKindOfClass:NSString.class] || !videoID.length || videoID.length>32 ||
        [videoID rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location!=NSNotFound) {
        RSNotice(@"ID Reel không hợp lệ.");return;
    }
    double t=(isfinite(seconds) && seconds>=0)?seconds:0;
    NSDictionary *entry=@{@"id":videoID,@"seconds":@(t)};
    for (RSPlaybackSession *s in sessions.allObjects) {
        if ([s matches] && [s.clip isEqual:videoID]) {restorePosition(s,entry);return;}
    }
    UIApplication *app=UIApplication.sharedApplication;
    id delegate=app.delegate;
    SEL open=sel_registerName("application:openURL:options:");
    NSURL *url=[NSURL URLWithString:[@"fb://shorts?id=" stringByAppendingString:videoID]];
    requested=entry;requestExpires=clockNow()+20;
    if (!RKMatch(delegate,"application:openURL:options:","B40@0:8@16@24@32") ||
        !((BOOL(*)(id,SEL,id,id,id))objc_msgSend)(delegate,open,app,url,@{})) {
        requested=nil;
        RSNotice(@"Facebook không mở được Reel này.");
    }
}
static void openHistoryReel(NSString *videoID, double seconds) {
    RKMarkHistoryLaunch(videoID);
    RSOpenReel(videoID,seconds);
}
void RSOpenLast(void) {
    if (!RSOn(@"resume")) {RSNotice(@"Hãy bật Ghi nhớ Reel trước.");return;}
    NSDictionary *entry=previousLaunch ?: [NSUserDefaults.standardUserDefaults dictionaryForKey:savedKey];
    NSString *key=entry[@"id"];
    if (![key isKindOfClass:NSString.class] || !key.length || key.length>32 ||
        [key rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location!=NSNotFound) {
        RSNotice(@"Chưa có Reel đã lưu. Hãy xem một Reel vài giây.");return;
    }
    RSOpenReel(key,[entry[@"seconds"] doubleValue]);
}

@interface RSHistoryRowCell : UITableViewCell
@property(nonatomic,strong) UIImageView *iconView;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UILabel *subtitleLabel;
@end
@implementation RSHistoryRowCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self=[super initWithStyle:style reuseIdentifier:rid])) {
        self.backgroundColor=RSFBSurface();
        self.contentView.backgroundColor=RSFBSurface();
        UIView *sel=[UIView new];
        sel.backgroundColor=[RSFBDivider() colorWithAlphaComponent:.45];
        self.selectedBackgroundView=sel;
        _iconView=[UIImageView new];
        _iconView.contentMode=UIViewContentModeScaleAspectFit;
        _iconView.tintColor=RSFBText();
        _iconView.translatesAutoresizingMaskIntoConstraints=NO;
        _titleLabel=[UILabel new];
        _titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        _titleLabel.textColor=RSFBText();
        _titleLabel.translatesAutoresizingMaskIntoConstraints=NO;
        _subtitleLabel=[UILabel new];
        _subtitleLabel.font=[UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        _subtitleLabel.textColor=RSFBSubtext();
        _subtitleLabel.translatesAutoresizingMaskIntoConstraints=NO;
        UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel,_subtitleLabel]];
        stack.axis=UILayoutConstraintAxisVertical;
        stack.spacing=2;
        stack.translatesAutoresizingMaskIntoConstraints=NO;
        [self.contentView addSubview:_iconView];
        [self.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [_iconView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:26],
            [_iconView.heightAnchor constraintEqualToConstant:26],
            [stack.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:14],
            [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:12],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-12]]];
    }
    return self;
}
@end

@interface RSHistoryViewController : UITableViewController
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *items;
@end
@implementation RSHistoryViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Lịch sử Reels";
    RSApplyFBTableStyle(self.tableView);
    RSApplyFBNavStyle(self,self,@selector(goBack));
    UIBarButtonItem *clear=[[UIBarButtonItem alloc] initWithTitle:@"Xóa hết"
        style:UIBarButtonItemStylePlain target:self action:@selector(clearAll)];
    clear.tintColor=RSFBText();
    [clear setTitleTextAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:15 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
    self.navigationItem.rightBarButtonItem=clear;
}
- (void)goBack {[self.navigationController popViewControllerAnimated:YES];}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    RSApplyFBNavStyle(self,self,@selector(goBack));
    self.tableView.backgroundColor=RSFBSurface();
    NSArray *saved=[NSUserDefaults.standardUserDefaults arrayForKey:historyKey];
    self.items=[NSMutableArray array];
    if ([saved isKindOfClass:NSArray.class]) {
        for (id item in saved) if ([item isKindOfClass:NSDictionary.class] && [item[@"id"] isKindOfClass:NSString.class]) [self.items addObject:item];
    }
    [self.tableView reloadData];
}
- (void)clearAll {
    if (!self.items.count) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Xóa lịch sử Reels?"
        message:@"Toàn bộ danh sách gần đây sẽ bị xóa khỏi thiết bị." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Xóa" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){
        [self.items removeAllObjects];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:historyKey];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section { return self.items.count; }
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)section {
    NSString *sub=!self.items.count
        ? (RSOn(@"resume") ? @"Chưa có Reel nào được ghi lại. Hãy xem vài giây để lưu tự động." : @"Bật \"Ghi nhớ vị trí Reel\" trong ReelKit để tự động ghi lịch sử.")
        : @"Chạm để mở lại đúng thời điểm đã xem. Vuốt sang trái để xóa từng mục (tối đa 50 Reel gần nhất).";
    return RSFBSectionHeader(@"Đã xem gần đây",sub,YES);
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)section { return UITableViewAutomaticDimension; }
- (CGFloat)tableView:(UITableView *)tv estimatedHeightForHeaderInSection:(NSInteger)section { return 72; }
- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)section { return CGFLOAT_MIN; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    RSHistoryRowCell *cell=[tv dequeueReusableCellWithIdentifier:@"RSHist"] ?:
        [[RSHistoryRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RSHist"];
    cell.backgroundColor=RSFBSurface();
    cell.contentView.backgroundColor=RSFBSurface();
    NSDictionary *entry=self.items[ip.row];
    NSString *vid=entry[@"id"];
    int sec=MAX(0,(int)llround([entry[@"seconds"] doubleValue]));
    NSString *timeText=[NSString stringWithFormat:@"%d:%02d",sec/60,sec%60];
    double at=[entry[@"at"] doubleValue];
    NSString *whenText=at>0 ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:at]
        dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle] : @"";
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    cell.iconView.image=[UIImage systemImageNamed:@"play.rectangle" withConfiguration:cfg];
    cell.iconView.tintColor=RSFBText();
    cell.titleLabel.text=[NSString stringWithFormat:@"Reel %@",vid];
    cell.titleLabel.textColor=RSFBText();
    cell.subtitleLabel.text=whenText.length ? [NSString stringWithFormat:@"Đã xem đến %@  •  %@",timeText,whenText] : [NSString stringWithFormat:@"Đã xem đến %@",timeText];
    cell.subtitleLabel.textColor=RSFBSubtext();
    cell.accessoryType=UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *entry=self.items[ip.row];
    NSString *vid=entry[@"id"];
    double seconds=[entry[@"seconds"] doubleValue];
    [self dismissViewControllerAnimated:YES completion:^{ openHistoryReel(vid,seconds); }];
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style!=UITableViewCellEditingStyleDelete) return;
    [self.items removeObjectAtIndex:ip.row];
    [NSUserDefaults.standardUserDefaults setObject:self.items forKey:historyKey];
    [tv deleteRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
}
@end
UIViewController *RSHistoryController(void) {
    return [[RSHistoryViewController alloc] initWithStyle:UITableViewStyleGrouped];
}
void RSPlayerShown(UIViewController *vc) {
    if (!vc || !NSThread.isMainThread) return;
    RSPlaybackSession *s=state(vc);
    if (!s) {
        s=[RSPlaybackSession new];s.owner=vc;
        objc_setAssociatedObject(vc,&stateKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sessions addObject:s];
    }
    s.visible=YES;
}
void RSPlayerHidden(UIViewController *vc) {
    RSPlaybackSession *s=state(vc);
    [s save];[s releaseBackground];
    s.visible=NO;s.player=nil;s.clip=nil;
}
void RSPlayback(UIViewController *vc,id p,NSString *videoID,BOOL started) {
    if (!NSThread.isMainThread || !p || !vc) return;
    RSPlaybackSession *s=state(vc);
    if (!s.visible || s.returning) return;
    NSString *key=keyFor(p);
    if (!key || (videoID.length && ![videoID isEqual:key]) || !canChange(p)) return;
    double current=number(p,"currentVideoTime");
    if (s.player!=p || ![s.clip isEqual:key]) {
        [s releaseBackground];
        s.clip=key;s.player=p;s.lastRate=0;s.lastWrite=0;s.updatedAt=0;s.lastTime=0;
    } else if (!started && RSOn(@"auto") && !inResumeGrace() &&
               rsLooped(s.lastTime,current,number(p,"duration"),clockNow()-s.updatedAt)) {
        [s advance:p];
    }
    s.updatedAt=clockNow();s.lastTime=current;
    if (requested && clockNow()>requestExpires) requested=nil;
    if (requested || previousLaunch) restorePosition(s,requested ?: previousLaunch);
    [s configure];
    if (clockNow()-s.lastWrite>=2) [s save];
}

static void onEnd(UIViewController *vc,SEL cmd,id clip,id context,id p) {
    ((void(*)(id,SEL,id,id,id))finishedIMP)(vc,cmd,clip,context,p);
    if (NSThread.isMainThread) [state(vc) advance:p];
}
static void onLoop(UIViewController *vc,SEL cmd,id key,NSInteger index,id p) {
    ((void(*)(id,SEL,id,NSInteger,id))loopIMP)(vc,cmd,key,index,p);
    if (NSThread.isMainThread && [state(vc).clip isEqual:key]) [state(vc) advance:p];
}
// Facebook 579 TapScreenEdgeDirection enum (verified from FBSharedFramework):
//   0 = Forward (+10s, right edge)
//   1 = Rewind  (-10s, left edge)
//   2 = None    (center -> native double-tap-to-like!)
static void onMultiTap(id ctrl,SEL cmd,id arg1,UIGestureRecognizer *gesture) {
    NSInteger prior=rsForcedEdgeDir;
    if (RSOn(@"seek") && [gesture isKindOfClass:UIGestureRecognizer.class]) {
        UIView *v=gesture.view;
        if (v && v.bounds.size.width>=120) {
            CGFloat ratio=[gesture locationInView:v].x/v.bounds.size.width;
            if (ratio<0.30) rsForcedEdgeDir=1;      // Left 30% -> Rewind -10s
            else if (ratio>0.70) rsForcedEdgeDir=0; // Right 30% -> Forward +10s
            else rsForcedEdgeDir=2;                 // Center 40% -> Double-tap Like
        }
    }
    @try {
        if (multiTapIMP) ((void(*)(id,SEL,id,id))multiTapIMP)(ctrl,cmd,arg1,gesture);
    } @finally {
        rsForcedEdgeDir=prior;
    }
}
static NSInteger onDetermineDirection(id ctrl,SEL cmd,CGPoint location,BOOL isSponsored,BOOL isDoubleTap) {
    if (RSOn(@"seek") && rsForcedEdgeDir!=-1) {
        if (!isDoubleTap) return 2;
        if (!isSponsored) return rsForcedEdgeDir;
    }
    return determineDirIMP ? ((NSInteger(*)(id,SEL,CGPoint,BOOL,BOOL))determineDirIMP)(ctrl,cmd,location,isSponsored,isDoubleTap) : 2;
}
static BOOL onWithinRemaining(id ctrl,SEL cmd,NSInteger direction) {
    if (RSOn(@"seek") && (rsForcedEdgeDir==0 || rsForcedEdgeDir==1)) return NO;
    return withinRemIMP && ((BOOL(*)(id,SEL,NSInteger))withinRemIMP)(ctrl,cmd,direction);
}
static BOOL edge(id cls,SEL cmd,id session,id ads,BOOL live,BOOL sponsored){
    if (RSOn(@"seek") && !live && !sponsored) return YES;
    return ((BOOL(*)(id,SEL,id,id,BOOL,BOOL))edgeIMP)(cls,cmd,session,ads,live,sponsored);
}
static double jump(id cls,SEL cmd,double duration,id session){
    return RSOn(@"seek") ? 10.0 : ((double(*)(id,SEL,double,id))jumpIMP)(cls,cmd,duration,session);
}
static double minimum(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? 0.0 : ((double(*)(id,SEL,id))minIMP)(cls,cmd,session);
}
static double minimumRemaining(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? 0.0 : ((double(*)(id,SEL,id))minRemIMP)(cls,cmd,session);
}
static BOOL noWaitAnim(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? NO : (waitAnimIMP && ((BOOL(*)(id,SEL,id))waitAnimIMP)(cls,cmd,session));
}
static double noTapDelay(id cls,SEL cmd,id session){
    return RSOn(@"seek") ? 0.0 : (delayTapIMP ? ((double(*)(id,SEL,id))delayTapIMP)(cls,cmd,session) : 0.0);
}
static BOOL edgeZone(id cls,SEL cmd,id session,CGPoint loc,id renderLoc,NSUInteger launchLoc,BOOL disableChaining){
    if (RSOn(@"seek") && rsForcedEdgeDir==2) return NO;
    if (RSOn(@"seek") && (rsForcedEdgeDir==0 || rsForcedEdgeDir==1)) return YES;
    return zoneIMP && ((BOOL(*)(id,SEL,id,CGPoint,id,NSUInteger,BOOL))zoneIMP)(cls,cmd,session,loc,renderLoc,launchLoc,disableChaining);
}
static BOOL noLike(id cls,SEL cmd,id session,id ads){
    // Never disable double-tap-to-like in the center! Left/right 30% seek and return early before like runs.
    if (RSOn(@"seek")) return NO;
    return ((BOOL(*)(id,SEL,id,id))likeIMP)(cls,cmd,session,ads);
}

static void pauseActiveSessions(void) {
    for (RSPlaybackSession *s in sessions.allObjects) {
        id p=s.player;
        if (!p) continue;
        if (RKMatch(p,"pauseFromCallsite:","v24@0:8@16"))
            ((void(*)(id,SEL,id))objc_msgSend)(p,sel_registerName("pauseFromCallsite:"),@"ReelKitSleepTimer");
    }
}
void RSSleepReset(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(),^{RSSleepReset();});
        return;
    }
    [sleepTimer invalidate]; sleepTimer=nil; deadline=nil;
    double minutes=RSNumber(@"timer");
    if (!isfinite(minutes) || minutes<=0) return;
    deadline=[NSDate dateWithTimeIntervalSinceNow:minutes*60.0];
    sleepTimer=[NSTimer scheduledTimerWithTimeInterval:minutes*60.0 repeats:NO block:^(NSTimer *t){
        sleepTimer=nil; deadline=nil;
        RSSet(@"timer",@0);
        pauseActiveSessions();
        [NSNotificationCenter.defaultCenter postNotificationName:@"RSSleepFired" object:nil];
        RSNotice(@"Hẹn giờ dừng đã hết. Đã tạm dừng video.");
    }];
    sleepTimer.tolerance=1.0;
}
static IMP fgUnifiedIMP;
static void restorePinnedIfNeeded(RSPlaybackSession *s,int attemptsLeft) {
    if (!s || !s.hasPinnedOffset || !s.visible || !RSOn(@"keepReels")) return;
    UIScrollView *scroll=obj(s.owner,"mainScrollView");
    if (![scroll isKindOfClass:UIScrollView.class] || !scroll.window) return;
    if (scroll.isDragging || scroll.isTracking || scroll.isDecelerating) {
        s.hasPinnedOffset=NO;
        return;
    }
    CGFloat maxY=MAX(0,scroll.contentSize.height-scroll.bounds.size.height+scroll.adjustedContentInset.bottom);
    CGFloat target=MAX(-scroll.adjustedContentInset.top,MIN(maxY,s.pinnedOffsetY));
    if (fabs(scroll.contentOffset.y-target)>scroll.bounds.size.height*0.35) {
        [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,target) animated:NO];
    }
    if (attemptsLeft>0) {
        __weak RSPlaybackSession *weak=s;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            restorePinnedIfNeeded(weak,attemptsLeft-1);
        });
    } else {
        s.hasPinnedOffset=NO;
    }
}
static void onUnifiedForeground(UIViewController *vc,SEL cmd) {
    RSPlaybackSession *s=state(vc);
    resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
    if (s && s.visible && RSOn(@"keepReels")) {
        UIScrollView *scroll=obj(vc,"mainScrollView");
        if ([scroll isKindOfClass:UIScrollView.class]) {
            if (!s.hasPinnedOffset) {
                s.pinnedOffsetY=scroll.contentOffset.y;
                s.hasPinnedOffset=YES;
            }
            restorePinnedIfNeeded(s,6);
        }
    }
    if (fgUnifiedIMP && !RSOn(@"keepReels")) ((void(*)(id,SEL))fgUnifiedIMP)(vc,cmd);
}
void RSInstallPlayback(void) {
    sessions=NSHashTable.weakObjectsHashTable;
    if (RSOn(@"resume")) {
        NSDictionary *saved=[NSUserDefaults.standardUserDefaults dictionaryForKey:savedKey];
        if ([saved isKindOfClass:NSDictionary.class]) previousLaunch=saved;
    }
    Class player=objc_getClass("FBVideoHomeUnifiedPlayerViewController");
    RKReplace(player,"didFinishPlaybackVideo:analyticsContext:playbackController:",
        "v40@0:8@16@24@32",(IMP)onEnd,&finishedIMP);
    RKReplace(player,"didBeginVideoOnLoopAutoplayWithVideoID:position:playbackController:",
        "v40@0:8@16q24@32",(IMP)onLoop,&loopIMP);
    RKReplace(player,"_willEnterForeground","v16@0:8",(IMP)onUnifiedForeground,&fgUnifiedIMP);
    Class shortsCtrl=objc_getClass("FBShortsViewerVideoPlayerComponentController");
    RKReplace(shortsCtrl,"handleMultiTap:tapGesture:",
        "v32@0:8@16@24",(IMP)onMultiTap,&multiTapIMP);
    RKReplace(shortsCtrl,"_determineTapScreenEdgeDirection:isSponsored:isDoubleTap:",
        "q40@0:8{CGPoint=dd}16B32B36",(IMP)onDetermineDirection,&determineDirIMP);
    RKReplace(shortsCtrl,"_screenEdgeTapIsWithinTimeRemaining:",
        "B24@0:8q16",(IMP)onWithinRemaining,&withinRemIMP);
    Class edgeMeta=object_getClass(objc_getClass("_TtC25FBShortsScreenEdgeHelpers25FBShortsTapScreenEdgeUtil"));
    RKReplace(edgeMeta,"doubleTapToForwardOrRewindEnabledWithSession:adsFragment:isLiveVideo:isSponsored:",
        "B40@0:8@16@24B32B36",(IMP)edge,&edgeIMP);
    RKReplace(edgeMeta,"getJumpDurationInSecondsWithDuration:session:",
        "d32@0:8d16@24",(IMP)jump,&jumpIMP);
    RKReplace(edgeMeta,"tapScreenEdgeMinimumVideoDurationWithSession:",
        "d24@0:8@16",(IMP)minimum,&minIMP);
    RKReplace(edgeMeta,"tapToForwardMinimumVideoTimeRemainingWithSession:",
        "d24@0:8@16",(IMP)minimumRemaining,&minRemIMP);
    RKReplace(edgeMeta,"tapScreenEdgeWaitForAnimationToCompleteWithSession:",
        "B24@0:8@16",(IMP)noWaitAnim,&waitAnimIMP);
    RKReplace(edgeMeta,"tapScreenEdgeDelaySubsequentTapSecondsWithSession:",
        "d24@0:8@16",(IMP)noTapDelay,&delayTapIMP);
    RKReplace(edgeMeta,"inTapScreenEdgeEligibilityZoneWithSession:location:renderLocation:launchLocation:disableChaining:",
        "B60@0:8@16{CGPoint=dd}24@40Q48B56",(IMP)edgeZone,&zoneIMP);
    RKReplace(edgeMeta,"tapScreenEdgeDisableDoubleTapLikeActionWithSession:adsFragment:",
        "B32@0:8@16@24",(IMP)noLike,&likeIMP);
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    void (^pinAndGuard)(NSNotification *)=^(NSNotification *note){
        resumeGraceUntil=MAX(resumeGraceUntil,clockNow()+3.5);
        BOOL becoming=[note.name isEqual:UIApplicationDidBecomeActiveNotification] ||
                      [note.name isEqual:UIApplicationWillEnterForegroundNotification];
        for (RSPlaybackSession *s in sessions.allObjects) {
            if (!s.visible) continue;
            UIScrollView *scroll=obj(s.owner,"mainScrollView");
            if (![scroll isKindOfClass:UIScrollView.class]) continue;
            if (!becoming) {
                s.pinnedOffsetY=scroll.contentOffset.y;
                s.hasPinnedOffset=YES;
            } else if (RSOn(@"keepReels") && s.hasPinnedOffset) {
                restorePinnedIfNeeded(s,6);
            }
        }
    };
    for (NSString *n in @[UIApplicationWillResignActiveNotification,UIApplicationDidEnterBackgroundNotification,
                          UIApplicationWillEnterForegroundNotification,UIApplicationDidBecomeActiveNotification]) {
        [nc addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:pinAndGuard];
    }
    [nc addObserverForName:RSChanged object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note){
        NSString *key=note.object;
        if ([@[@"speed",@"background",@"resume"] containsObject:key]) {
            for (RSPlaybackSession *s in sessions.allObjects) [s configure];
        }
    }];
}
