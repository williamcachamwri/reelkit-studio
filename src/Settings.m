#import "Studio.h"
#import <objc/message.h>

static UIColor *fbColor(CGFloat lr,CGFloat lg,CGFloat lb,CGFloat dr,CGFloat dg,CGFloat db) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle==UIUserInterfaceStyleDark)
            return [UIColor colorWithRed:dr green:dg blue:db alpha:1];
        return [UIColor colorWithRed:lr green:lg blue:lb alpha:1];
    }];
}
static UIColor *fbSurface(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle==UIUserInterfaceStyleDark)
            return RSOn(@"oled")?UIColor.blackColor:[UIColor colorWithRed:.094 green:.098 blue:.102 alpha:1];
        return UIColor.whiteColor;
    }];
}
static UIColor *fbText(void) {return fbColor(.020,.020,.020,.894,.902,.922);}
static UIColor *fbSubtext(void) {return fbColor(.396,.404,.420,.690,.702,.722);}
static UIColor *fbDivider(void) {return fbColor(.894,.902,.922,.227,.231,.235);}
static UIColor *fbBlue(void) {return fbColor(.094,.467,.949,.176,.533,1.0);}

static UIWindow *mainWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if (scene.activationState==UISceneActivationStateForegroundActive && [scene isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) return w;
    return nil;
}
void RSNotice(NSString *message) {
    dispatch_async(dispatch_get_main_queue(),^{
        UIWindow *w=mainWindow(); if (!w || !message.length) return;
        UILabel *label=[UILabel new];label.numberOfLines=0;label.text=message;
        label.font=[UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        label.backgroundColor=[UIColor colorWithRed:.141 green:.145 blue:.149 alpha:.96];
        label.textColor=UIColor.whiteColor;
        label.layer.cornerRadius=12;label.clipsToBounds=YES;label.textAlignment=NSTextAlignmentCenter;
        CGFloat width=MIN(360,w.bounds.size.width-32),height=[label sizeThatFits:CGSizeMake(width-28,CGFLOAT_MAX)].height+24;
        label.frame=CGRectMake((w.bounds.size.width-width)/2,w.safeAreaInsets.top+18,width,height);
        [w addSubview:label];UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
        [UIView animateWithDuration:.25 delay:2.65 options:0 animations:^{label.alpha=0;} completion:^(BOOL done){[label removeFromSuperview];}];
    });
}

@interface RSNativeRowCell : UITableViewCell
@property(nonatomic,strong) UIImageView *iconView;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UILabel *valueLabel;
@property(nonatomic,strong) UIImageView *chevron;
@property(nonatomic,strong) UISwitch *toggle;
@end
@implementation RSNativeRowCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self=[super initWithStyle:style reuseIdentifier:rid])) {
        self.backgroundColor=fbSurface();
        UIView *sel=[UIView new];
        sel.backgroundColor=[fbDivider() colorWithAlphaComponent:.45];
        self.selectedBackgroundView=sel;
        _iconView=[UIImageView new];
        _iconView.contentMode=UIViewContentModeScaleAspectFit;
        _iconView.tintColor=fbText();
        _iconView.translatesAutoresizingMaskIntoConstraints=NO;
        _titleLabel=[UILabel new];
        _titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightRegular];
        _titleLabel.textColor=fbText();
        _titleLabel.numberOfLines=2;
        _titleLabel.translatesAutoresizingMaskIntoConstraints=NO;
        _valueLabel=[UILabel new];
        _valueLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        _valueLabel.textColor=fbSubtext();
        _valueLabel.translatesAutoresizingMaskIntoConstraints=NO;
        UIImageSymbolConfiguration *chevCfg=[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
        _chevron=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:chevCfg]];
        _chevron.tintColor=fbSubtext();
        _chevron.contentMode=UIViewContentModeScaleAspectFit;
        _chevron.translatesAutoresizingMaskIntoConstraints=NO;
        _toggle=[UISwitch new];
        _toggle.onTintColor=fbBlue();
        _toggle.translatesAutoresizingMaskIntoConstraints=NO;
        UIStackView *right=[[UIStackView alloc] initWithArrangedSubviews:@[_valueLabel,_chevron,_toggle]];
        right.axis=UILayoutConstraintAxisHorizontal;
        right.alignment=UIStackViewAlignmentCenter;
        right.spacing=8;
        right.translatesAutoresizingMaskIntoConstraints=NO;
        [right setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [right setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_iconView];
        [self.contentView addSubview:_titleLabel];
        [self.contentView addSubview:right];
        [NSLayoutConstraint activateConstraints:@[
            [_iconView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:26],
            [_iconView.heightAnchor constraintEqualToConstant:26],
            [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:14],
            [_titleLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:14],
            [_titleLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-14],
            [right.leadingAnchor constraintGreaterThanOrEqualToAnchor:_titleLabel.trailingAnchor constant:12],
            [right.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            [right.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_chevron.widthAnchor constraintEqualToConstant:10],
            [_chevron.heightAnchor constraintEqualToConstant:14]]];
    }
    return self;
}
@end

@interface RSSettings:UITableViewController
@property(nonatomic,copy) NSArray *sections;
@end
@implementation RSSettings
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Cài đặt ReelKit";
    self.tableView.backgroundColor=fbSurface();
    self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=54;
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding=0;
    self.tableView.tableFooterView=[[UIView alloc] initWithFrame:CGRectMake(0,0,0,32)];
    UINavigationBarAppearance *nav=[UINavigationBarAppearance new];
    [nav configureWithOpaqueBackground];
    nav.backgroundColor=fbSurface();
    nav.shadowColor=UIColor.clearColor;
    nav.titleTextAttributes=@{
        NSForegroundColorAttributeName:fbText(),
        NSFontAttributeName:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]
    };
    self.navigationController.navigationBar.standardAppearance=nav;
    self.navigationController.navigationBar.scrollEdgeAppearance=nav;
    self.navigationController.navigationBar.tintColor=fbText();
    UIImageSymbolConfiguration *backCfg=[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
    UIBarButtonItem *back=[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:backCfg]
        style:UIBarButtonItemStylePlain target:self action:@selector(done)];
    back.accessibilityLabel=@"Đóng";
    self.navigationItem.leftBarButtonItem=back;
    // Each section: @[title, subtitle, rows]
    // Each row: @[key, title, outlinedSymbol]
    self.sections=@[
        @[@"Trình phát video",
          @"Tùy chỉnh tốc độ phát, tua video và phát lại nền trên Facebook 579.",@[
            @[@"speed",@"Tốc độ phát",@"gauge.with.dots.needle.33percent"],
            @[@"timer",@"Hẹn giờ dừng",@"moon.zzz"],
            @[@"auto",@"Tự chuyển Reel",@"arrow.down.to.line"],
            @[@"seek",@"Chạm đúp trái/phải tua 10 giây",@"goforward.10"],
            @[@"background",@"Phát âm thanh nền",@"headphones"],
            @[@"resume",@"Ghi nhớ vị trí Reel",@"bookmark"],
            @[@"open",@"Mở lại Reel gần nhất",@"play.circle"],
            @[@"history",@"Lịch sử Reels đã xem",@"clock.arrow.circlepath"]]],
        @[@"Cửa sổ nhỏ",
          @"Kéo để di chuyển, chụm 2 ngón đổi cỡ. Nhấn 1 lần hiện nút tua/tạm dừng, nhấn đúp quay lại Reel.",@[
            @[@"mini",@"Thu nhỏ khi đổi tab hoặc quay lại",@"pip.enter"],
            @[@"resetTile",@"Đặt lại vị trí và kích thước",@"arrow.counterclockwise"]]],
        @[@"Reels và tải xuống",
          @"Công cụ kiểm soát chất lượng tải, giao diện xem và chống làm mới tự động.",@[
            @[@"downloads",@"Hiện nút tải video và Tin",@"arrow.down.circle"],
            @[@"quickHD",@"Tải nhanh mặc định HD",@"bolt"],
            @[@"cleanReels",@"Ẩn caption và nút tương tác",@"eye.slash"],
            @[@"sdr",@"Tắt HDR khi phát video",@"sun.max"],
            @[@"keepReels",@"Chống tự làm mới Reels",@"pause.rectangle"]]],
        @[@"Bảng tin và quảng cáo",
          @"Áp dụng cho nội dung tải tiếp theo. Bạn vẫn có thể kéo xuống để làm mới.",@[
            @[@"keepFeed",@"Giữ vị trí Bảng tin",@"list.bullet.rectangle"],
            @[@"pymk",@"Ẩn người có thể quen",@"person.2"],
            @[@"groups",@"Ẩn nhóm đề xuất",@"person.3"],
            @[@"suggested",@"Ẩn bài viết đề xuất",@"doc.text"],
            @[@"ad1",@"Ẩn quảng cáo Reels",@"play.rectangle"],
            @[@"ad2",@"Ẩn quảng cáo Bảng tin",@"newspaper"],
            @[@"ad4",@"Ẩn quảng cáo Watch",@"tv"],
            @[@"ad8",@"Ẩn quảng cáo Tin",@"circle.dashed"]]],
        @[@"Tùy chọn",
          @"Tùy chỉnh giao diện, thanh tab và bảo mật liên kết của bạn trên Facebook.",@[
            @[@"oled",@"Giao diện đen OLED tuyệt đối",@"moon"],
            @[@"customTabs",@"Tùy chỉnh thanh tab",@"pin"],
            @[@"order",@"Ẩn và sắp xếp tab",@"slider.horizontal.3"],
            @[@"links",@"Bỏ mã theo dõi khi sao chép",@"link"]]]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:RSChanged object:nil];
}
- (void)changed:(NSNotification *)n {
    dispatch_async(dispatch_get_main_queue(),^{
        self.tableView.backgroundColor=fbSurface();
        [self.tableView reloadData];
    });
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return self.sections.count;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {return [self.sections[s][2] count];}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
    NSArray *sec=self.sections[s];
    UIView *container=[UIView new];
    container.backgroundColor=fbSurface();
    UIView *divider=[UIView new];
    divider.backgroundColor=fbDivider();
    divider.hidden=(s==0);
    divider.translatesAutoresizingMaskIntoConstraints=NO;
    UILabel *title=[UILabel new];
    title.text=sec[0];
    title.font=[UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    title.textColor=fbText();
    title.translatesAutoresizingMaskIntoConstraints=NO;
    UILabel *sub=[UILabel new];
    sub.text=sec[1];
    sub.font=[UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
    sub.textColor=fbSubtext();
    sub.numberOfLines=0;
    sub.translatesAutoresizingMaskIntoConstraints=NO;
    [container addSubview:divider];
    [container addSubview:title];
    [container addSubview:sub];
    CGFloat topPad=(s==0)?14:22;
    [NSLayoutConstraint activateConstraints:@[
        [divider.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16],
        [divider.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16],
        [divider.topAnchor constraintEqualToAnchor:container.topAnchor constant:6],
        [divider.heightAnchor constraintEqualToConstant:0.7],
        [title.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16],
        [title.topAnchor constraintEqualToAnchor:container.topAnchor constant:topPad],
        [sub.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16],
        [sub.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16],
        [sub.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
        [sub.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-8]]];
    return container;
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s {
    return UITableViewAutomaticDimension;
}
- (CGFloat)tableView:(UITableView *)t estimatedHeightForHeaderInSection:(NSInteger)s {
    return 76;
}
- (void)toggle:(UISwitch *)sender {
    NSString *key=sender.accessibilityIdentifier;
    if ([key hasPrefix:@"ad"]) {
        unsigned bit=(unsigned)[[key substringFromIndex:2] intValue],mask=0;
        for (unsigned b=1;b<=RKStories;b<<=1) if (RKOn(b)) mask|=b;
        mask=sender.on?(mask|bit):(mask&~bit);
        RKSet(mask);[NSUserDefaults.standardUserDefaults setInteger:mask forKey:@"ReelKit579.filters"];
        [NSNotificationCenter.defaultCenter postNotificationName:RSChanged object:key];
    } else RSSet(key,@(sender.on));
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
    RSNativeRowCell *cell=[t dequeueReusableCellWithIdentifier:@"RSNative"] ?:
        [[RSNativeRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RSNative"];
    cell.backgroundColor=fbSurface();
    NSArray *row=self.sections[path.section][2][path.row];
    NSString *key=row[0],*title=row[1],*symbol=row[2];
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    cell.iconView.image=[UIImage systemImageNamed:symbol withConfiguration:cfg];
    cell.iconView.tintColor=fbText();
    cell.titleLabel.text=title;
    cell.titleLabel.textColor=fbText();
    BOOL isNav=[@[@"speed",@"timer",@"order",@"history",@"open",@"resetTile"] containsObject:key];
    cell.toggle.hidden=isNav;
    cell.chevron.hidden=!isNav;
    cell.valueLabel.hidden=YES;
    if (isNav) {
        cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        if ([key isEqual:@"speed"]) {
            cell.valueLabel.text=[NSString stringWithFormat:@"%g×",RSNumber(key)];
            cell.valueLabel.hidden=NO;
        } else if ([key isEqual:@"timer"]) {
            cell.valueLabel.text=RSNumber(key)>0?[NSString stringWithFormat:@"%g phút",RSNumber(key)]:@"Tắt";
            cell.valueLabel.hidden=NO;
        }
    } else {
        cell.selectionStyle=UITableViewCellSelectionStyleNone;
        cell.toggle.accessibilityIdentifier=key;
        cell.toggle.accessibilityLabel=title;
        cell.toggle.on=[key hasPrefix:@"ad"]?RKOn((unsigned)[[key substringFromIndex:2] intValue]):RSOn(key);
        [cell.toggle removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
        [cell.toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
    }
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    NSArray *row=self.sections[p.section][2][p.row];NSString *key=row[0];
    if ([key isEqual:@"open"]) {
        if (!RSOn(@"resume")) {RSNotice(@"Bật Ghi nhớ vị trí Reel rồi xem một video trước.");return;}
        [self dismissViewControllerAnimated:YES completion:^{RSOpenLast();}];return;
    }
    if ([key isEqual:@"order"]) {
        UIViewController *controller=RSTabsController();
        if (controller) [self.navigationController pushViewController:controller animated:YES];
        return;
    }
    if ([key isEqual:@"history"]) {
        UIViewController *controller=RSHistoryController();
        if (controller) [self.navigationController pushViewController:controller animated:YES];
        return;
    }
    if ([key isEqual:@"resetTile"]) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ReelKit579.tile"];
        [NSNotificationCenter.defaultCenter postNotificationName:@"RSResetTile" object:nil];
        RSNotice(@"Đã đặt lại cửa sổ nhỏ.");return;
    }
    BOOL speed=[key isEqual:@"speed"];
    if (!speed && ![key isEqual:@"timer"]) return;
    NSArray *values=speed?@[@0.5,@0.75,@1,@1.25,@1.5,@1.75,@2,@2.5,@3]:@[@0,@5,@10,@15,@20,@30,@45,@60,@90,@120];
    UIAlertController *sheet=[UIAlertController alertControllerWithTitle:row[1] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *value in values) {
        NSString *title=speed?[NSString stringWithFormat:@"%@×",value]:(value.intValue?[NSString stringWithFormat:@"%@ phút",value]:@"Tắt");
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            RSSet(key,value);if (!speed) RSSleepReset();
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView=t;sheet.popoverPresentationController.sourceRect=[t rectForRowAtIndexPath:p];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end
void RSPresent(UIViewController *vc) {
    if (!vc) vc=mainWindow().rootViewController;
    while (vc.presentedViewController) vc=vc.presentedViewController;
    if (!vc.viewIfLoaded.window || vc.isBeingDismissed || [vc isKindOfClass:UIAlertController.class] ||
        ([vc isKindOfClass:UINavigationController.class] && [((UINavigationController *)vc).viewControllers.firstObject isKindOfClass:RSSettings.class])) return;
    RSSettings *page=[[RSSettings alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:page];
    nav.modalPresentationStyle=UIModalPresentationPageSheet;
    nav.sheetPresentationController.prefersGrabberVisible=YES;
    nav.sheetPresentationController.detents=@[UISheetPresentationControllerDetent.largeDetent];
    [vc presentViewController:nav animated:YES completion:nil];
}
@interface RSTabGesture:NSObject
@end
@implementation RSTabGesture
+ (void)held:(UILongPressGestureRecognizer *)g {
    if (g.state==UIGestureRecognizerStateBegan) RSPresent(g.view.window.rootViewController);
}
@end
static IMP tabAppeared;
static char gestureKey;
static void tabVisible(UIViewController *vc,SEL cmd,BOOL animated) {
    ((void(*)(id,SEL,BOOL))tabAppeared)(vc,cmd,animated);
    if (!RKMatch(vc,"tabBar","@16@0:8")) return;
    UIView *bar=((id(*)(id,SEL))objc_msgSend)(vc,sel_registerName("tabBar"));
    if (![bar isKindOfClass:UIView.class] || objc_getAssociatedObject(bar,&gestureKey)) return;
    UILongPressGestureRecognizer *g=[[UILongPressGestureRecognizer alloc] initWithTarget:RSTabGesture.class action:@selector(held:)];
    g.numberOfTouchesRequired=2;g.minimumPressDuration=.7;g.cancelsTouchesInView=YES;
    [bar addGestureRecognizer:g];objc_setAssociatedObject(bar,&gestureKey,g,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
void RSInstallSettings(void) {
    RKReplace(objc_getClass("FBTabBarViewController"),"viewDidAppear:","v20@0:8B16",(IMP)tabVisible,&tabAppeared);
}