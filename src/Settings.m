#import "Studio.h"
#import <objc/message.h>

static UIColor *fbColor(CGFloat lr,CGFloat lg,CGFloat lb,CGFloat dr,CGFloat dg,CGFloat db) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle==UIUserInterfaceStyleDark)
            return [UIColor colorWithRed:dr green:dg blue:db alpha:1];
        return [UIColor colorWithRed:lr green:lg blue:lb alpha:1];
    }];
}
UIColor *RSFBSurface(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle==UIUserInterfaceStyleDark)
            return RSOn(@"oled")?UIColor.blackColor:[UIColor colorWithRed:.094 green:.098 blue:.102 alpha:1];
        return UIColor.whiteColor;
    }];
}
UIColor *RSFBText(void) {return fbColor(.020,.020,.020,.894,.902,.922);}
UIColor *RSFBSubtext(void) {return fbColor(.396,.404,.420,.690,.702,.722);}
UIColor *RSFBDivider(void) {return fbColor(.894,.902,.922,.227,.231,.235);}
UIColor *RSFBBlue(void) {return fbColor(.094,.467,.949,.176,.533,1.0);}

void RSApplyFBNavStyle(UIViewController *vc, id backTarget, SEL backAction) {
    UINavigationBarAppearance *nav=[UINavigationBarAppearance new];
    [nav configureWithOpaqueBackground];
    nav.backgroundColor=RSFBSurface();
    nav.shadowColor=UIColor.clearColor;
    nav.titleTextAttributes=@{
        NSForegroundColorAttributeName:RSFBText(),
        NSFontAttributeName:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]
    };
    UINavigationBar *bar=vc.navigationController.navigationBar;
    if (bar) {
        bar.standardAppearance=nav;
        bar.scrollEdgeAppearance=nav;
        bar.compactAppearance=nav;
        bar.tintColor=RSFBText();
        bar.translucent=NO;
    }
    vc.navigationItem.hidesBackButton=YES;
    if (@available(iOS 14.0, *))
        vc.navigationItem.backButtonDisplayMode=UINavigationItemBackButtonDisplayModeMinimal;
    if (backTarget && backAction) {
        UIImageSymbolConfiguration *backCfg=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIFontWeightMedium];
        UIBarButtonItem *back=[[UIBarButtonItem alloc]
            initWithImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:backCfg]
            style:UIBarButtonItemStylePlain target:backTarget action:backAction];
        back.tintColor=RSFBText();
        back.accessibilityLabel=@"Quay lại";
        vc.navigationItem.leftBarButtonItem=back;
    }
    vc.view.backgroundColor=RSFBSurface();
}
void RSApplyFBTableStyle(UITableView *tableView) {
    tableView.backgroundColor=RSFBSurface();
    tableView.separatorStyle=UITableViewCellSeparatorStyleNone;
    tableView.rowHeight=UITableViewAutomaticDimension;
    tableView.estimatedRowHeight=54;
    tableView.sectionFooterHeight=0;
    tableView.estimatedSectionFooterHeight=0;
    tableView.cellLayoutMarginsFollowReadableWidth=NO;
    if (@available(iOS 15.0, *)) tableView.sectionHeaderTopPadding=0;
    tableView.tableHeaderView=[[UIView alloc] initWithFrame:CGRectMake(0,0,0,CGFLOAT_MIN)];
    tableView.tableFooterView=[[UIView alloc] initWithFrame:CGRectMake(0,0,0,32)];
}
UIView *RSFBSectionHeader(NSString *titleText, NSString *subtitleText, BOOL firstSection) {
    UIView *container=[UIView new];
    container.backgroundColor=RSFBSurface();
    UILabel *title=[UILabel new];
    title.text=titleText;
    title.font=[UIFont systemFontOfSize:18.5 weight:UIFontWeightBold];
    title.textColor=RSFBText();
    title.numberOfLines=0;
    title.translatesAutoresizingMaskIntoConstraints=NO;
    [container addSubview:title];
    CGFloat topPad=firstSection?10:26;
    if (subtitleText.length) {
        UILabel *sub=[UILabel new];
        sub.text=subtitleText;
        sub.font=[UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
        sub.textColor=RSFBSubtext();
        sub.numberOfLines=0;
        sub.translatesAutoresizingMaskIntoConstraints=NO;
        [container addSubview:sub];
        [NSLayoutConstraint activateConstraints:@[
            [title.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16],
            [title.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16],
            [title.topAnchor constraintEqualToAnchor:container.topAnchor constant:topPad],
            [sub.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16],
            [sub.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16],
            [sub.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
            [sub.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-10]]];
    } else {
        [NSLayoutConstraint activateConstraints:@[
            [title.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16],
            [title.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16],
            [title.topAnchor constraintEqualToAnchor:container.topAnchor constant:topPad],
            [title.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-10]]];
    }
    return container;
}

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
@property(nonatomic,strong) UISwitch *toggle;
@end
@implementation RSNativeRowCell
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
        _titleLabel.numberOfLines=2;
        _titleLabel.translatesAutoresizingMaskIntoConstraints=NO;
        _valueLabel=[UILabel new];
        _valueLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        _valueLabel.textColor=RSFBSubtext();
        _valueLabel.translatesAutoresizingMaskIntoConstraints=NO;
        _toggle=[UISwitch new];
        _toggle.onTintColor=RSFBBlue();
        _toggle.translatesAutoresizingMaskIntoConstraints=NO;
        UIStackView *right=[[UIStackView alloc] initWithArrangedSubviews:@[_valueLabel,_toggle]];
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
            [_titleLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:13],
            [_titleLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-13],
            [right.leadingAnchor constraintGreaterThanOrEqualToAnchor:_titleLabel.trailingAnchor constant:12],
            [right.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16],
            [right.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor]]];
    }
    return self;
}
@end

@interface RSChoiceViewController : UITableViewController
@property(nonatomic,copy) NSString *headerTitle;
@property(nonatomic,copy) NSString *headerSubtitle;
@property(nonatomic,copy) NSArray<NSNumber *> *values;
@property(nonatomic,copy) NSArray<NSString *> *labels;
@property(nonatomic,strong) NSNumber *selected;
@property(nonatomic,copy) void (^onPick)(NSNumber *value);
@end
@implementation RSChoiceViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    RSApplyFBTableStyle(self.tableView);
    RSApplyFBNavStyle(self,self,@selector(goBack));
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    RSApplyFBNavStyle(self,self,@selector(goBack));
    self.tableView.backgroundColor=RSFBSurface();
}
- (void)goBack {[self.navigationController popViewControllerAnimated:YES];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {return 1;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {return self.values.count;}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
    return RSFBSectionHeader(self.headerTitle,self.headerSubtitle,YES);
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s {return UITableViewAutomaticDimension;}
- (CGFloat)tableView:(UITableView *)t estimatedHeightForHeaderInSection:(NSInteger)s {return 70;}
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s {return CGFLOAT_MIN;}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    RSNativeRowCell *cell=[t dequeueReusableCellWithIdentifier:@"RSChoice"] ?:
        [[RSNativeRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RSChoice"];
    cell.backgroundColor=RSFBSurface();
    cell.contentView.backgroundColor=RSFBSurface();
    NSNumber *val=self.values[ip.row];
    BOOL active=fabs(val.doubleValue-self.selected.doubleValue)<0.001;
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    cell.iconView.image=[UIImage systemImageNamed:active?@"checkmark.circle.fill":@"circle" withConfiguration:cfg];
    cell.iconView.tintColor=active?RSFBBlue():RSFBSubtext();
    cell.titleLabel.text=self.labels[ip.row];
    cell.titleLabel.textColor=RSFBText();
    cell.titleLabel.font=[UIFont systemFontOfSize:16 weight:active?UIFontWeightSemibold:UIFontWeightMedium];
    cell.valueLabel.hidden=YES;
    cell.toggle.hidden=YES;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    self.selected=self.values[ip.row];
    if (self.onPick) self.onPick(self.selected);
    [t reloadData];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface RSSettings:UITableViewController
@property(nonatomic,copy) NSArray *sections;
@end
@implementation RSSettings
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Cài đặt ReelKit";
    RSApplyFBTableStyle(self.tableView);
    RSApplyFBNavStyle(self,self,@selector(done));
    self.navigationItem.leftBarButtonItem.accessibilityLabel=@"Đóng";
    // Each section: @[title, subtitle, rows]
    // Each row: @[key, title, outlinedSymbol]
    self.sections=@[
        @[@"Trình phát video",
          @"Tùy chỉnh tốc độ phát, tua video và phát lại nền trên Facebook.",@[
            @[@"speed",@"Tốc độ phát",@"gauge.with.dots.needle.33percent"],
            @[@"timer",@"Hẹn giờ dừng",@"moon.zzz"],
            @[@"auto",@"Tự chuyển Reel",@"arrow.down.to.line"],
            @[@"seek",@"Chạm đúp trái/phải tua 10 giây",@"goforward.10"],
            @[@"background",@"Phát âm thanh nền",@"headphones"],
            @[@"resume",@"Ghi nhớ vị trí Reel",@"bookmark"],
            @[@"open",@"Mở lại Reel gần nhất",@"play.circle"],
            @[@"history",@"Lịch sử Reels đã xem",@"clock.arrow.circlepath"]]],
        @[@"Cửa sổ nhỏ",
          @"Tự mở PiP khi thoát app, kéo đổi vị trí, chụm 2 ngón đổi cỡ. Nhấn 1 lần hiện nút tua/tạm dừng, nhấn đúp quay lại Reel.",@[
            @[@"autoPiP",@"Tự mở PiP khi thoát app",@"pip.swap"],
            @[@"mini",@"Thu nhỏ khi đổi tab hoặc quay lại",@"pip.enter"],
            @[@"resetTile",@"Đặt lại vị trí và kích thước",@"arrow.counterclockwise"]]],
        @[@"Reels và tải xuống",
          @"Công cụ kiểm soát chất lượng tải, giao diện xem và chống làm mới tự động.",@[
            @[@"downloads",@"Hiện nút tải video và Tin",@"arrow.down.circle"],
            @[@"quickHD",@"Tải nhanh mặc định HD",@"bolt"],
            @[@"cleanReels",@"Chế độ lược giản (ẩn caption & nút)",@"eye.slash"],
            @[@"sdr",@"Tắt HDR khi phát video",@"sun.max"],
            @[@"keepReels",@"Chống tự làm mới Reels",@"pause.rectangle"],
            @[@"split",@"Chia đôi Home và Reels",@"rectangle.split.1x2"],
            @[@"splitButton",@"Hiện nút chia đôi trên Reels",@"rectangle.split.1x2.fill"]]],
        @[@"Đạn mạc (Danmaku)",
          @"Hiển thị bình luận thật bay ngang màn hình Reels kiểu Bilibili/Douyin. Mở mục bình luận của Reel để nạp thêm danh sách.",@[
            @[@"danmaku",@"Bật đạn mạc trên Reels",@"text.bubble"],
            @[@"danmakuRegion",@"Vùng hiển thị",@"rectangle.topthird.inset.filled"],
            @[@"danmakuOpacity",@"Độ mờ",@"circle.lefthalf.filled"],
            @[@"danmakuSpeed",@"Tốc độ bay",@"hare"],
            @[@"danmakuFontSize",@"Cỡ chữ",@"textformat.size"],
            @[@"danmakuAuthor",@"Hiện tên người bình luận",@"person.text.rectangle"]]],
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
        @[@"Quicksnap",
          @"Tải ảnh từ thư viện đã cắt chuẩn khung vuông Quicksnap (1:1) và bỏ chặn chụp màn hình.",@[
            @[@"qsGallery",@"Nút tải ảnh từ thư viện",@"photo.on.rectangle"],
            @[@"qsAllowScreenshot",@"Cho phép chụp màn hình Quicksnap",@"camera.viewfinder"]]],
        @[@"Tùy chọn",
          @"Tùy chỉnh giao diện, thanh tab và bảo mật liên kết của bạn trên Facebook.",@[
            @[@"oled",@"Giao diện đen OLED tuyệt đối",@"moon"],
            @[@"customTabs",@"Tùy chỉnh thanh tab",@"pin"],
            @[@"order",@"Ẩn và sắp xếp tab",@"slider.horizontal.3"],
            @[@"links",@"Bỏ mã theo dõi khi sao chép",@"link"]]]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:RSChanged object:nil];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    RSApplyFBNavStyle(self,self,@selector(done));
    self.navigationItem.leftBarButtonItem.accessibilityLabel=@"Đóng";
    self.tableView.backgroundColor=RSFBSurface();
}
- (void)changed:(NSNotification *)n {
    dispatch_async(dispatch_get_main_queue(),^{
        RSApplyFBNavStyle(self,self,@selector(done));
        self.navigationItem.leftBarButtonItem.accessibilityLabel=@"Đóng";
        self.tableView.backgroundColor=RSFBSurface();
        [self.tableView reloadData];
    });
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return self.sections.count;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {return [self.sections[s][2] count];}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
    NSArray *sec=self.sections[s];
    return RSFBSectionHeader(sec[0],sec[1],s==0);
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s {
    return UITableViewAutomaticDimension;
}
- (CGFloat)tableView:(UITableView *)t estimatedHeightForHeaderInSection:(NSInteger)s {
    return 72;
}
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s {
    return CGFLOAT_MIN;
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
    cell.backgroundColor=RSFBSurface();
    cell.contentView.backgroundColor=RSFBSurface();
    NSArray *row=self.sections[path.section][2][path.row];
    NSString *key=row[0],*title=row[1],*symbol=row[2];
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular];
    cell.iconView.image=[UIImage systemImageNamed:symbol withConfiguration:cfg];
    cell.iconView.tintColor=RSFBText();
    cell.titleLabel.text=title;
    cell.titleLabel.textColor=RSFBText();
    BOOL isNav=[@[@"speed",@"timer",@"order",@"history",@"open",@"resetTile",@"split",
                  @"danmakuRegion",@"danmakuOpacity",@"danmakuSpeed",@"danmakuFontSize"] containsObject:key];
    cell.toggle.hidden=isNav;
    cell.valueLabel.hidden=YES;
    if (isNav) {
        cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        if ([key isEqual:@"speed"]) {
            cell.valueLabel.text=[NSString stringWithFormat:@"%g×",RSNumber(key)];
            cell.valueLabel.hidden=NO;
        } else if ([key isEqual:@"timer"]) {
            cell.valueLabel.text=RSNumber(key)>0?[NSString stringWithFormat:@"%g phút",RSNumber(key)]:@"Tắt";
            cell.valueLabel.hidden=NO;
        } else if ([key isEqual:@"danmakuRegion"]) {
            int r=(int)llround(RSNumber(key));
            cell.valueLabel.text=r==1?@"Nửa trên":(r==2?@"Toàn màn":@"1/3 trên");
            cell.valueLabel.hidden=NO;
        } else if ([key isEqual:@"danmakuOpacity"]) {
            cell.valueLabel.text=[NSString stringWithFormat:@"%d%%",(int)llround(RSNumber(key)*100)];
            cell.valueLabel.hidden=NO;
        } else if ([key isEqual:@"danmakuSpeed"]) {
            cell.valueLabel.text=[NSString stringWithFormat:@"%g×",RSNumber(key)];
            cell.valueLabel.hidden=NO;
        } else if ([key isEqual:@"danmakuFontSize"]) {
            cell.valueLabel.text=[NSString stringWithFormat:@"%g pt",RSNumber(key)];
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
    if ([key isEqual:@"split"]) {
        [self dismissViewControllerAnimated:YES completion:^{
            dispatch_async(dispatch_get_main_queue(), ^{ RSPresentSplit(); });
        }];
        return;
    }
    BOOL speed=[key isEqual:@"speed"];
    NSArray<NSNumber *> *values=nil;
    NSMutableArray<NSString *> *labels=[NSMutableArray array];
    NSString *sub=nil;
    if (speed) {
        values=@[@0.5,@0.75,@1,@1.25,@1.5,@1.75,@2,@2.5,@3];
        for (NSNumber *v in values) [labels addObject:[NSString stringWithFormat:@"%@×",v]];
        sub=@"Áp dụng ngay khi đang xem Reels và video trên Facebook.";
    } else if ([key isEqual:@"timer"]) {
        values=@[@0,@5,@10,@15,@20,@30,@45,@60,@90,@120];
        for (NSNumber *v in values) [labels addObject:v.intValue?[NSString stringWithFormat:@"%@ phút",v]:@"Tắt"];
        sub=@"Tự động tạm dừng cả Reels và cửa sổ nhỏ khi hết giờ.";
    } else if ([key isEqual:@"danmakuRegion"]) {
        values=@[@0,@1,@2];
        [labels addObjectsFromArray:@[@"1/3 trên",@"Nửa trên",@"Toàn màn hình"]];
        sub=@"Chọn khu vực màn hình cho đạn mạc chạy ngang.";
    } else if ([key isEqual:@"danmakuOpacity"]) {
        values=@[@0.4,@0.6,@0.75,@0.88,@1.0];
        for (NSNumber *v in values) [labels addObject:[NSString stringWithFormat:@"%d%%",(int)llround(v.doubleValue*100)]];
        sub=@"Giảm độ mờ để ít che nội dung video.";
    } else if ([key isEqual:@"danmakuSpeed"]) {
        values=@[@0.6,@0.8,@1.0,@1.25,@1.5,@1.8];
        for (NSNumber *v in values) [labels addObject:[NSString stringWithFormat:@"%@×",v]];
        sub=@"Điều chỉnh tốc độ bình luận bay từ phải sang trái.";
    } else if ([key isEqual:@"danmakuFontSize"]) {
        values=@[@13,@15,@17,@19,@21];
        for (NSNumber *v in values) [labels addObject:[NSString stringWithFormat:@"%@ pt",v]];
        sub=@"Cỡ chữ bình luận hiển thị trên video.";
    } else return;
    RSChoiceViewController *picker=[[RSChoiceViewController alloc] initWithStyle:UITableViewStyleGrouped];
    picker.title=row[1];
    picker.headerTitle=row[1];
    picker.headerSubtitle=sub;
    picker.values=values;
    picker.labels=labels;
    picker.selected=@(RSNumber(key));
    picker.onPick=^(NSNumber *value){
        RSSet(key,value);
        if ([key isEqual:@"timer"]) RSSleepReset();
    };
    [self.navigationController pushViewController:picker animated:YES];
}
@end
@interface RSFBNavController : UINavigationController <UIGestureRecognizerDelegate>
@end
@implementation RSFBNavController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.interactivePopGestureRecognizer.delegate=self;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    return self.viewControllers.count>1;
}
@end

void RSPresent(UIViewController *vc) {
    if (!vc) vc=mainWindow().rootViewController;
    while (vc.presentedViewController) vc=vc.presentedViewController;
    if (!vc.viewIfLoaded.window || vc.isBeingDismissed || [vc isKindOfClass:UIAlertController.class] ||
        ([vc isKindOfClass:UINavigationController.class] && [((UINavigationController *)vc).viewControllers.firstObject isKindOfClass:RSSettings.class])) return;
    RSSettings *page=[[RSSettings alloc] initWithStyle:UITableViewStyleGrouped];
    RSFBNavController *nav=[[RSFBNavController alloc] initWithRootViewController:page];
    nav.modalPresentationStyle=UIModalPresentationFullScreen;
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