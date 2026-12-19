// ReelKit Studio, Facebook 579 (1068430959). The test target has no UIKit.
#ifdef RS_FEED_TEST
#import "Core.h"
extern BOOL RSOn(NSString *name);
#else
#import "Studio.h"
#endif
#import <objc/message.h>

static id readField(id obj,const char *name) {
    if (!RKMatch(obj,name,"@16@0:8")) return nil;
    return ((id(*)(id,SEL))objc_msgSend)(obj,sel_registerName(name));
}

// Some model getters are dynamically forwarded. Accept only zero-argument
// object getters and never use arbitrary key paths or scan post text.
static NSString *token(id model,const char *name) {
    SEL sel=sel_registerName(name);
    if (![model respondsToSelector:sel]) return nil;
    if (!RKMatch(model,name,"@16@0:8")) {
        NSMethodSignature *sig=[model methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments!=2 || *sig.methodReturnType!='@') return nil;
    }
    id value=((id(*)(id,SEL))objc_msgSend)(model,sel);
    return [value isKindOfClass:NSString.class]?value:nil;
}
static _Thread_local BOOL processing;
BOOL RSFilterModel(id model) {
    if (!model || processing) return NO;
    processing=YES;
    @try {
        BOOL friends=RSOn(@"pymk"),groups=RSOn(@"groups"),posts=RSOn(@"suggested");
        if (!friends && !groups && !posts) return NO;
        NSString *kind=NSStringFromClass(object_getClass(model));
        if (friends && [kind hasSuffix:@"PeopleYouMayKnowFeedUnit"]) return YES;
        if (groups && [kind hasSuffix:@"GroupsYouShouldJoinFeedUnit"]) return YES;
        if (posts && ([kind hasSuffix:@"PagesYouMayLikeFeedUnit"] ||
                      [kind hasSuffix:@"SuggestedPostFeedUnit"])) return YES;
        // Connections, users and unit items are children, not feed rows.
        if ([kind hasSuffix:@"FeedUnitItem"] || [kind hasSuffix:@"Connection"] ||
            [kind hasSuffix:@"UsersEdge"]) return NO;
        NSString *category=token(model,"category");
        NSString *upperCat=category.uppercaseString;
        if (friends && ([upperCat isEqual:@"PYMK_FEED"] || [upperCat isEqual:@"PYMK"])) return YES;
        if (groups && [upperCat isEqual:@"GROUPS_YOU_SHOULD_JOIN"]) return YES;
        if (posts && ([upperCat isEqual:@"SUGGESTED_POST"] || [upperCat isEqual:@"SUGGESTED_FOR_YOU"] ||
                      [upperCat isEqual:@"FEED_UNIT_SUGGESTED"] || [upperCat isEqual:@"ENGAGEMENT_QP"] ||
                      [upperCat isEqual:@"ENGAGEMENT"] || [upperCat isEqual:@"RECOMMENDED"] ||
                      [upperCat isEqual:@"DISCOVER"])) return YES;
        if (posts && ([kind hasSuffix:@"FeedUnit"] || [kind hasSuffix:@"FeedStory"])) {
            NSString *unitType=token(model,"feedUnitType").uppercaseString;
            if ([unitType isEqual:@"SUGGESTED_POST"] || [unitType isEqual:@"RECOMMENDED"] ||
                [unitType isEqual:@"SUGGESTED_FOR_YOU"] || [unitType containsString:@"SUGGEST"]) return YES;
        }
        return NO;
    } @catch (NSException *exception) {
        return NO;
    } @finally {processing=NO;}
}

static IMP originalAppear;
static char observedFeed;
// Scope to the existing feed visibility tracker. Leave normal loading,
// pagination, tab reselect, pull to refresh and error recovery alone.
static BOOL onFeedAppear(id tracker, SEL selector,id lastDate,BOOL hasError,NSInteger caller) {
    BOOL seen=objc_getAssociatedObject(tracker,&observedFeed)!=nil;
    if (!seen) objc_setAssociatedObject(tracker,&observedFeed,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (RSOn(@"keepFeed") && !hasError) {
        id vc=readField(tracker,"newsFeedViewControllerRefresher");
        const char *method="isFeedShowingContent";
        BOOL displays=RKMatch(vc,method,"B16@0:8") ?
            ((BOOL(*)(id,SEL))objc_msgSend)(vc,sel_registerName(method)) : seen && lastDate!=nil;
        if (displays) return NO;
    }
    return ((BOOL(*)(id,SEL,id,BOOL,NSInteger))originalAppear)(tracker,selector,lastDate,hasError,caller);
}

static NSString *const orderKey=@"RS579.tabOrder";
static NSString *const hiddenKey=@"RS579.hiddenTabs";
static NSString *stringKey(id value) {
    if ([value isKindOfClass:NSNumber.class]) value=[value stringValue];
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}
static NSString *tabKey(id item) {
    return stringKey(readField(readField(item,"menuItem"),"bookmarkID")) ?:
           stringKey(readField(item,"identifier")) ?: stringKey(readField(item,"accessibilityIdentifier"));
}
static NSArray<NSString *> *keysFor(NSArray *items) {
    if (![items isKindOfClass:NSArray.class] || items.count<2) return nil;
    NSMutableArray *result=[NSMutableArray array];
    for (id item in items) {
        NSString *key=tabKey(item);
        if (!key || [result containsObject:key]) return nil;
        [result addObject:key];
    }
    return result;
}
static NSArray *orderedKeys(NSArray *available, NSArray *order) {
    NSMutableArray *result=[NSMutableArray array];
    for (id key in order)
        if ([available containsObject:key] && ![result containsObject:key]) [result addObject:key];
    for (id key in available)
        if (![result containsObject:key]) [result addObject:key];
    return result;
}
static NSArray *visibleItems(NSArray *items, NSArray *order, NSArray *hidden, id active) {
    NSArray *ids=keysFor(items);
    if (!ids) return items;
    NSString *selected=tabKey(active);
    NSMutableArray *result=[NSMutableArray array];
    for (NSString *key in orderedKeys(ids,order)) {
        if ([hidden containsObject:key] && ![key isEqual:ids.firstObject] && ![key isEqual:selected]) continue;
        [result addObject:items[[ids indexOfObject:key]]];
    }
    return result.count>=2 ? result : items;
}

static char fullBar;
static NSMapTable<Class,NSValue *> *baseSetMap,*baseAnimatedMap;
static __weak id recentBar;
static _Thread_local BOOL applying;
static IMP lookupTabIMP(NSMapTable<Class,NSValue *> *map,id obj) {
    Class c=object_getClass(obj);
    while (c) {
        NSValue *v=[map objectForKey:c];
        if (v) return (IMP)v.pointerValue;
        c=class_getSuperclass(c);
    }
    return NULL;
}
static NSArray *displayed(id bar, NSArray *items) {
    if (!RSOn(@"customTabs")) return items;
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    return visibleItems(items,[prefs stringArrayForKey:orderKey],[prefs stringArrayForKey:hiddenKey],
                        readField(bar,"selectedItem"));
}
static NSArray *capture(id bar,NSArray *items) {
    if (!keysFor(items)) {
        objc_setAssociatedObject(bar,&fullBar,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return items;
    }
    recentBar=bar;
    objc_setAssociatedObject(bar,&fullBar,[items copy],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return displayed(bar,items);
}
static void barSet(id bar,SEL sel,NSArray *items) {
    IMP orig=lookupTabIMP(baseSetMap,bar);
    NSArray *result=applying?items:capture(bar,items);
    if (orig) ((void(*)(id,SEL,id))orig)(bar,sel,result);
}
static void barAnimated(id bar,SEL sel,NSArray *items,BOOL animate) {
    IMP orig=lookupTabIMP(baseAnimatedMap,bar);
    BOOL before=applying;
    applying=YES;
    @try {
        NSArray *result=before?items:capture(bar,items);
        if (orig) ((void(*)(id,SEL,id,BOOL))orig)(bar,sel,result,animate);
    } @finally { applying=before; }
}
static void applyTabs(void) {
    id bar=recentBar;
    NSArray *all=objc_getAssociatedObject(bar,&fullBar);
    IMP orig=lookupTabIMP(baseSetMap,bar);
    if (!all.count || !orig || applying) return;
    NSArray *desired=displayed(bar,all);
    if ([desired isEqual:readField(bar,"items")]) return;
    applying=YES;
    @try {
        ((void(*)(id,SEL,id))orig)(bar,sel_registerName("setItems:"),desired);
    } @finally {applying=NO;}
}

void RSInstallFeed(void) {
    RKReplace(objc_getClass("FBFeedViewVisibilityTracker"),
        "_doFeedAppearRefreshWithLastBackgroundDate:feedHasError:refreshCaller:",
        "B36@0:8@16B24q28",(IMP)onFeedAppear,&originalAppear);
    NSPointerFunctionsOptions ko=NSPointerFunctionsOpaqueMemory|NSPointerFunctionsOpaquePersonality;
    baseSetMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    baseAnimatedMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    for (NSString *name in @[@"FBTabBar",@"FBFloatingTabBar",@"FBNativeTabBar"]) {
        Class tab=objc_getClass(name.UTF8String);
        if (!tab) continue;
        IMP saved=NULL;
        if (RKReplace(tab,"setItems:","v24@0:8@16",(IMP)barSet,&saved) && saved) {
            [baseSetMap setObject:[NSValue valueWithPointer:saved] forKey:tab];
            IMP animSaved=NULL;
            if (RKReplace(tab,"setItems:animated:","v28@0:8@16B24",(IMP)barAnimated,&animSaved) && animSaved)
                [baseAnimatedMap setObject:[NSValue valueWithPointer:animSaved] forKey:tab];
        }
    }
#ifndef RS_FEED_TEST
    [NSNotificationCenter.defaultCenter addObserverForName:RSChanged object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note){applyTabs();}];
#endif
}

#ifndef RS_FEED_TEST
@interface RS579TabRowCell : UITableViewCell
@property(nonatomic,strong) UIImageView *iconView;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UILabel *statusLabel;
@end
@implementation RS579TabRowCell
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
        _statusLabel=[UILabel new];
        _statusLabel.font=[UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        _statusLabel.textColor=RSFBSubtext();
        _statusLabel.translatesAutoresizingMaskIntoConstraints=NO;
        [_statusLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_iconView];
        [self.contentView addSubview:_titleLabel];
        [self.contentView addSubview:_statusLabel];
        [NSLayoutConstraint activateConstraints:@[
            [_iconView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:26],
            [_iconView.heightAnchor constraintEqualToConstant:26],
            [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:14],
            [_titleLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:14],
            [_titleLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-14],
            [_statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_titleLabel.trailingAnchor constant:12],
            [_statusLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
            [_statusLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor]]];
    }
    return self;
}
@end

@interface RS579TabsController : UITableViewController
@property(nonatomic,copy) NSArray<NSString *> *original;
@property(nonatomic,copy) NSDictionary<NSString *,NSString *> *names;
@property(nonatomic,strong) NSMutableArray<NSString *> *order;
@property(nonatomic,strong) NSMutableSet<NSString *> *hidden;
@end
@implementation RS579TabsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Thanh tab";
    RSApplyFBTableStyle(self.tableView);
    RSApplyFBNavStyle(self,self,@selector(goBack));
    UIBarButtonItem *reset=[[UIBarButtonItem alloc] initWithTitle:@"Đặt lại"
        style:UIBarButtonItemStylePlain target:self action:@selector(resetOrder)];
    reset.tintColor=RSFBText();
    [reset setTitleTextAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:15 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
    self.navigationItem.rightBarButtonItem=reset;
    self.tableView.editing=YES;
    self.tableView.allowsSelectionDuringEditing=YES;
}
- (void)goBack {[self.navigationController popViewControllerAnimated:YES];}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    RSApplyFBNavStyle(self,self,@selector(goBack));
    self.tableView.backgroundColor=RSFBSurface();
    id bar=recentBar;
    NSArray *items=objc_getAssociatedObject(bar,&fullBar);
    self.original=keysFor(items) ?: @[];
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    self.order=[orderedKeys(self.original,[prefs stringArrayForKey:orderKey]) mutableCopy];
    self.hidden=[NSMutableSet setWithArray:[prefs stringArrayForKey:hiddenKey] ?: @[]];
    NSMutableDictionary *names=[NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<self.original.count;i++) {
        id item=items[i];
        names[self.original[i]]=stringKey(readField(item,"title")) ?:
            stringKey(readField(readField(item,"menuItem"),"displayName")) ?:
            stringKey(readField(item,"accessibilityLabel")) ?: [NSString stringWithFormat:@"Tab %lu",(unsigned long)i+1];
    }
    self.names=names;
    [self.hidden removeObject:self.original.firstObject ?: @""];
    [self.tableView reloadData];
}
- (void)saveTabs {
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs setObject:self.order forKey:orderKey];
    [prefs setObject:self.hidden.allObjects forKey:hiddenKey];
    applyTabs();
}
- (void)resetOrder {
    self.order=[self.original mutableCopy];
    [self.hidden removeAllObjects];
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs removeObjectForKey:orderKey];
    [prefs removeObjectForKey:hiddenKey];
    applyTabs();
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {return 1;}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {return self.order.count;}
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)section {
    NSString *sub=!self.order.count
        ? @"Chưa tìm thấy thanh tab. Quay lại Bảng tin rồi mở lại mục này."
        : (RSOn(@"customTabs") ? @"Chạm để ẩn hoặc hiện. Kéo tay nắm để đổi thứ tự. Giữ ít nhất hai tab, gồm tab đầu tiên ban đầu." :
            @"Kéo để sắp xếp, chạm để ẩn hoặc hiện. Bật tùy chỉnh thanh tab trong ReelKit để áp dụng.");
    return RSFBSectionHeader(@"Ẩn và sắp xếp tab",sub,YES);
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)section {return UITableViewAutomaticDimension;}
- (CGFloat)tableView:(UITableView *)tv estimatedHeightForHeaderInSection:(NSInteger)section {return 72;}
- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)section {return CGFLOAT_MIN;}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    RS579TabRowCell *cell=[tv dequeueReusableCellWithIdentifier:@"RS579Tab"] ?:
        [[RS579TabRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RS579Tab"];
    cell.backgroundColor=RSFBSurface();
    cell.contentView.backgroundColor=RSFBSurface();
    NSString *key=self.order[ip.row];
    BOOL hidden=[self.hidden containsObject:key],pinned=[key isEqual:self.original.firstObject];
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    cell.iconView.image=[UIImage systemImageNamed:pinned?@"lock":hidden?@"eye.slash":@"eye" withConfiguration:cfg];
    cell.iconView.tintColor=hidden?RSFBSubtext():RSFBText();
    cell.titleLabel.text=self.names[key];
    cell.titleLabel.textColor=hidden?RSFBSubtext():RSFBText();
    cell.statusLabel.text=pinned?@"Luôn hiện":hidden?@"Ẩn":@"Hiện";
    cell.statusLabel.textColor=RSFBSubtext();
    cell.showsReorderControl=YES;
    cell.accessibilityValue=pinned?@"Luôn hiện":hidden?@"Ẩn":@"Hiện";
    return cell;
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return UITableViewCellEditingStyleNone;
}
- (BOOL)tableView:(UITableView *)tv shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip {return NO;}
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip {return YES;}
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)src toIndexPath:(NSIndexPath *)dst {
    NSString *key=self.order[src.row];
    [self.order removeObjectAtIndex:src.row];
    [self.order insertObject:key atIndex:dst.row];
    [self saveTabs];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSString *key=self.order[ip.row];
    if ([key isEqual:self.original.firstObject]) {RSNotice(@"Tab đầu tiên luôn hiển thị.");return;}
    if ([self.hidden containsObject:key]) [self.hidden removeObject:key];
    else {
        NSUInteger remaining=0;
        for (NSString *item in self.order) if (![self.hidden containsObject:item]) remaining++;
        if (remaining<=2) {RSNotice(@"Cần giữ ít nhất hai tab.");return;}
        [self.hidden addObject:key];
    }
    [self saveTabs];
    [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
}
@end
UIViewController *RSTabsController(void) {
    return [[RS579TabsController alloc] initWithStyle:UITableViewStyleGrouped];
}
#endif
