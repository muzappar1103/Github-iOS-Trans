//
//  GHTSettingsViewController.m
//  GHTrans
//

#import "GHTSettingsViewController.h"
#import "GHTFloatBall.h"
#import "GHTCache.h"
#import "GHTConfig.h"
#import "GHTDeepSeekClient.h"
#import "GHTHUD.h"
#import "GHTRuntime.h"
#import "GHTSettingsWindow.h"
#import "GHTTextListEditorViewController.h"
#import "GHTTranslator.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - Cells

@interface GHTSwitchCell : UITableViewCell
@property (nonatomic, strong) UISwitch *toggle;
@property (nonatomic, strong) UILabel *titleLabel;
- (instancetype)initWithTitle:(NSString *)title;
@end

@implementation GHTSwitchCell

- (instancetype)initWithTitle:(NSString *)title {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _titleLabel = [UILabel new];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _titleLabel.text = title;
        _titleLabel.font = [UIFont systemFontOfSize:15.0];
        [self.contentView addSubview:_titleLabel];

        _toggle = [[UISwitch alloc] init];
        _toggle.translatesAutoresizingMaskIntoConstraints = NO;
        _toggle.onTintColor = UIColor.systemBlueColor;
        [self.contentView addSubview:_toggle];

        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [_titleLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_toggle.leadingAnchor constant:-10],

            [_toggle.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
            [_toggle.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_toggle.topAnchor constraintGreaterThanOrEqualToAnchor:self.contentView.topAnchor constant:8],
        ]];
    }
    return self;
}

@end

@interface GHTFieldCell : UITableViewCell <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *textField;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, copy, nullable) void (^onEndEditing)(NSString *text);
- (instancetype)initWithTitle:(NSString *)title;
@end

@implementation GHTFieldCell

- (instancetype)initWithTitle:(NSString *)title {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _titleLabel = [UILabel new];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _titleLabel.text = title;
        _titleLabel.font = [UIFont systemFontOfSize:15.0];
        [_titleLabel setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                     forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_titleLabel];

        _textField = [[UITextField alloc] init];
        _textField.translatesAutoresizingMaskIntoConstraints = NO;
        _textField.borderStyle = UITextBorderStyleNone;
        _textField.textAlignment = NSTextAlignmentRight;
        _textField.font = [UIFont systemFontOfSize:15.0];
        _textField.textColor = UIColor.secondaryLabelColor;
        _textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        _textField.autocorrectionType = UITextAutocorrectionTypeNo;
        _textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _textField.spellCheckingType = UITextSpellCheckingTypeNo;
        _textField.returnKeyType = UIReturnKeyDone;
        _textField.delegate = self;
        [_textField addTarget:self action:@selector(editingEnded) forControlEvents:UIControlEventEditingDidEnd];
        [self.contentView addSubview:_textField];

        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [_titleLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],

            [_textField.leadingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor constant:12],
            [_textField.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
            [_textField.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_textField.heightAnchor constraintEqualToConstant:38],
            [_textField.topAnchor constraintGreaterThanOrEqualToAnchor:self.contentView.topAnchor constant:4],
        ]];
    }
    return self;
}

- (void)editingEnded {
    if (self.onEndEditing) self.onEndEditing(self.textField.text ?: @"");
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

@end

#pragma mark - Table controller

typedef NS_ENUM(NSInteger, GHTSettingsSection) {
    GHTSettingsSectionGeneral = 0,
    GHTSettingsSectionAPI,
    GHTSettingsSectionCache,
    GHTSettingsSectionIgnore,
    GHTSettingsSectionMaintenance,
    GHTSettingsSectionCount
};

@interface GHTSettingsTableController : UITableViewController
@property (nonatomic, assign) BOOL dirty;
@property (nonatomic, copy, nullable) void (^onFinish)(void);
@property (nonatomic, copy, nullable) NSString *testStatus;
@property (nonatomic, strong, nullable) GHTDeepSeekClient *testClient;
@end

@interface GHTSettingsViewController ()
@property (nonatomic, strong) UIView *dimView;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIView *grabberView;
@property (nonatomic, strong) GHTSettingsTableController *tableController;
@property (nonatomic, assign) BOOL useMorphEnter;
@property (nonatomic, assign) CGRect morphBallFrame;
@property (nonatomic, strong) UIColor *morphBallColor;
@end

@implementation GHTSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    UIView *dim = [UIView new];
    dim.translatesAutoresizingMaskIntoConstraints = NO;
    dim.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.4];
    [self.view addSubview:dim];
    self.dimView = dim;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backgroundTapped)];
    [dim addGestureRecognizer:tap];

    // 底部 sheet 卡片：全宽、贴底、仅顶部圆角
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = UIColor.systemBackgroundColor;
    card.layer.cornerRadius = 24.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    card.clipsToBounds = YES;
    [self.view addSubview:card];
    self.cardView = card;

    // 顶部 grabber
    UIView *grabber = [UIView new];
    grabber.translatesAutoresizingMaskIntoConstraints = NO;
    grabber.backgroundColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    grabber.layer.cornerRadius = 2.5;
    [card addSubview:grabber];
    self.grabberView = grabber;

    // 下拉关闭手势
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleSheetPan:)];
    [card addGestureRecognizer:pan];

    GHTSettingsTableController *table = [[GHTSettingsTableController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    __weak typeof(self) weakSelf = self;
    table.onFinish = ^{ [weakSelf finish]; };

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:table];
    nav.navigationBar.prefersLargeTitles = NO;
    nav.view.translatesAutoresizingMaskIntoConstraints = NO;
    [self addChildViewController:nav];
    [card addSubview:nav.view];
    [nav didMoveToParentViewController:self];
    self.tableController = table;

    // 完成按钮已移除：面板可下拉关闭 / 点背景关闭，Done 冗余。

    NSLayoutConstraint *height = [card.heightAnchor constraintEqualToAnchor:self.view.heightAnchor multiplier:0.82];
    height.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [dim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [dim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [dim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [dim.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        // 底部 sheet 布局
        [card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [card.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        height,
        [card.heightAnchor constraintLessThanOrEqualToConstant:760],
        [card.heightAnchor constraintGreaterThanOrEqualToConstant:320],

        // grabber 位置
        [grabber.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [grabber.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
        [grabber.widthAnchor constraintEqualToConstant:36],
        [grabber.heightAnchor constraintEqualToConstant:5],

        // nav 位于 grabber 下方
        [nav.view.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [nav.view.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [nav.view.topAnchor constraintEqualToAnchor:grabber.bottomAnchor constant:4],
        [nav.view.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];

    // 初始状态：默认动画 或 morph 动画 在 viewDidAppear 决定
    self.cardView.alpha = 0.0;
    self.dimView.alpha = 0.0;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.useMorphEnter) {
        [self playMorphEnterAnimation];
    } else {
        [self playDefaultEnterAnimation];
    }
}

#pragma mark - Enter animations

- (void)playDefaultEnterAnimation {
    // 默认：从底部上滑 + dim 淡入
    self.cardView.alpha = 1.0;
    self.cardView.transform = CGAffineTransformMakeTranslation(0, self.cardView.bounds.size.height);
    [UIView animateWithDuration:0.42
                          delay:0
         usingSpringWithDamping:0.92
          initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.cardView.transform = CGAffineTransformIdentity;
        self.dimView.alpha = 1.0;
    } completion:nil];
}

- (void)playMorphEnterAnimation {
    // 用独立 morph view 做过场动画，cardView 自身的 auto layout 不动。
    // 流程：cardView 先隐藏 → morph view 从球 frame 变形到 sheet frame → 完成后显示 cardView + 移除 morph view。

    [self.view layoutIfNeeded];
    CGRect finalFrame = self.cardView.frame;
    UIColor *finalColor = self.cardView.backgroundColor;

    // 隐藏真实 sheet，动画结束后再显示；同时清掉上次 finish 残留的 transform
    self.cardView.alpha = 0.0;
    self.cardView.transform = CGAffineTransformIdentity;

    // 独立 morph view：从球形态开始
    UIView *morph = [[UIView alloc] initWithFrame:self.morphBallFrame];
    morph.backgroundColor = self.morphBallColor;
    morph.layer.cornerRadius = self.morphBallFrame.size.height / 2.0;
    morph.layer.cornerCurve = kCACornerCurveContinuous;
    morph.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    morph.clipsToBounds = YES;
    morph.layer.shadowColor = UIColor.blackColor.CGColor;
    morph.layer.shadowOpacity = 0.2;
    morph.layer.shadowRadius = 16.0;
    morph.layer.shadowOffset = CGSizeMake(0, 8);
    // 插入到 cardView 之下：cardView 淡入时会盖住 morph，避免双影
    [self.view insertSubview:morph belowSubview:self.cardView];

    // morph 动画加快到 0.5s
    [UIView animateWithDuration:0.5
                          delay:0
         usingSpringWithDamping:0.92
          initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseInOut
                     animations:^{
        morph.frame = finalFrame;
        morph.backgroundColor = finalColor;
        morph.layer.cornerRadius = 24.0;
        self.dimView.alpha = 1.0;
    } completion:^(__unused BOOL finished) {
        [morph removeFromSuperview];
    }];

    // morph 进行到一半时，并行让 sheet 内容淡入（不再等 morph 结束）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.2 animations:^{
            self.cardView.alpha = 1.0;
        }];
    });
}

#pragma mark - Pan to dismiss

- (void)handleSheetPan:(UIPanGestureRecognizer *)pan {
    CGPoint t = [pan translationInView:self.cardView];
    if (pan.state == UIGestureRecognizerStateChanged) {
        // 仅允许向下拖
        CGFloat dy = MAX(0, t.y);
        self.cardView.transform = CGAffineTransformMakeTranslation(0, dy);
        self.dimView.alpha = MAX(0.0, 1.0 - dy / 400.0);
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat dy = MAX(0, t.y);
        CGPoint v = [pan velocityInView:self.cardView];
        BOOL shouldDismiss = (dy > 120) || (v.y > 800);
        if (shouldDismiss) {
            [self finish];
        } else {
            [UIView animateWithDuration:0.3
                                  delay:0
                 usingSpringWithDamping:0.85
                  initialSpringVelocity:0.4
                                options:UIViewAnimationOptionCurveEaseOut
                             animations:^{
                self.cardView.transform = CGAffineTransformIdentity;
                self.dimView.alpha = 1.0;
            } completion:nil];
        }
    }
}

#pragma mark - Public morph entry

- (void)prepareForMorphEnterFromBallFrame:(CGRect)ballFrame ballColor:(UIColor *)color {
    self.useMorphEnter = YES;
    self.morphBallFrame = ballFrame;
    self.morphBallColor = color;
}

- (void)backgroundTapped {
    [self finish];
}

- (void)finish {
    [self.view endEditing:YES];
    BOOL shouldRefresh = self.tableController.dirty;
    // 退出动画：sheet 下滑 + dim 淡出
    [UIView animateWithDuration:0.28
                          delay:0
                        options:UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.cardView.transform = CGAffineTransformMakeTranslation(0, self.cardView.bounds.size.height);
        self.dimView.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        [GHTWindowManager dismissSettings];
        // 重置 transform / alpha，避免下次进入时残留
        self.cardView.transform = CGAffineTransformIdentity;
        self.cardView.alpha = 0.0;
        self.dimView.alpha = 0.0;
        if (shouldRefresh) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[GHTTranslator shared] refreshForCurrentSettings];
            });
        }
    }];
}

@end

#pragma mark - Settings table

@implementation GHTSettingsTableController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"翻译设置";
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 50.0;

    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(keyboardWillChange:)
                                               name:UIKeyboardWillChangeFrameNotification
                                             object:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.view endEditing:YES];
}

- (void)done {
    [self.view endEditing:YES];
    if (self.onFinish) self.onFinish();
}

- (void)keyboardWillChange:(NSNotification *)note {
    CGRect endFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect converted = [self.view convertRect:endFrame fromView:nil];
    CGFloat overlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(converted));
    UIEdgeInsets inset = UIEdgeInsetsMake(0, 0, overlap, 0);
    self.tableView.contentInset = inset;
    self.tableView.scrollIndicatorInsets = inset;
}

#pragma mark Data source

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return GHTSettingsSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case GHTSettingsSectionGeneral: return 2;
        case GHTSettingsSectionAPI: return 6;
        case GHTSettingsSectionCache: return 4;
        case GHTSettingsSectionIgnore: return 2;
        case GHTSettingsSectionMaintenance: return 3;
        default: return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case GHTSettingsSectionGeneral: return @"通用";
        case GHTSettingsSectionAPI: return @"DeepSeek API";
        case GHTSettingsSectionCache: return @"缓存";
        case GHTSettingsSectionIgnore: return @"忽略规则";
        case GHTSettingsSectionMaintenance: return @"维护";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch (section) {
        case GHTSettingsSectionIgnore:
            return @"忽略词至少 2 个字符；页面规则支持 * 通配符与 /正则/ 写法。";
        default:
            return nil;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    GHTConfig *config = GHTConfig.shared;
    NSInteger section = indexPath.section;
    NSInteger row = indexPath.row;

    if (section == GHTSettingsSectionGeneral) {
        GHTSwitchCell *cell = [[GHTSwitchCell alloc] initWithTitle:(row == 0 ? @"启用翻译" : @"实时翻译")];
        cell.toggle.on = (row == 0 ? config.enabled : config.autoTranslateOnNavigate);
        cell.toggle.tag = section * 100 + row;
        [cell.toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        return cell;
    }

    if (section == GHTSettingsSectionAPI) {
        if (row == 2) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"模型";
            cell.detailTextLabel.text = config.model ?: GHTModelDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (row == 5) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"测试连接";
            cell.textLabel.textColor = UIColor.systemBlueColor;
            cell.detailTextLabel.text = self.testStatus ?: @"未测试";
            if (self.testClient) {
                UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
                [spinner startAnimating];
                cell.accessoryView = spinner;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            return cell;
        }

        NSArray<NSString *> *titles = @[@"API Key", @"接口地址", @"超时（秒）", @"最大重试"];
        NSArray<NSString *> *placeholders = @[@"sk-…", @"https://api.deepseek.com", @"25", @"2"];
        NSArray<NSString *> *values = @[
            config.apiKey ?: @"",
            config.baseURL ?: @"",
            [NSString stringWithFormat:@"%.0f", config.timeout],
            [NSString stringWithFormat:@"%ld", (long)config.maxRetries],
        ];

        NSInteger fieldRow = (row < 2) ? row : row - 1; // 行 2 为模型列表行，字段行号需跳过
        GHTFieldCell *cell = [[GHTFieldCell alloc] initWithTitle:titles[fieldRow]];
        cell.textField.text = values[fieldRow];
        cell.textField.placeholder = placeholders[fieldRow];
        cell.textField.secureTextEntry = (fieldRow == 0);
        if (fieldRow == 2) cell.textField.keyboardType = UIKeyboardTypeDecimalPad;
        if (fieldRow == 3) cell.textField.keyboardType = UIKeyboardTypeNumberPad;
        if (fieldRow == 1) cell.textField.keyboardType = UIKeyboardTypeURL;

        __weak typeof(self) weakSelf = self;
        cell.onEndEditing = ^(NSString *text) {
            GHTConfig *cfg = GHTConfig.shared;
            NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            switch (fieldRow) {
                case 0:
                    cfg.apiKey = trimmed;
                    break;
                case 1:
                    cfg.baseURL = trimmed.length > 0 ? trimmed : @"https://api.deepseek.com";
                    break;
                case 2:
                    cfg.timeout = trimmed.doubleValue > 0 ? trimmed.doubleValue : 25.0;
                    break;
                case 3:
                    cfg.maxRetries = trimmed.integerValue;
                    break;
                default:
                    break;
            }
            [cfg persist];
            weakSelf.dirty = YES;
            weakSelf.testStatus = nil;
            [weakSelf.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:5 inSection:GHTSettingsSectionAPI]]
                                      withRowAnimation:UITableViewRowAnimationNone];
        };
        return cell;
    }

    if (section == GHTSettingsSectionCache) {
        if (row == 0) {
            GHTSwitchCell *cell = [[GHTSwitchCell alloc] initWithTitle:@"启用本地缓存"];
            cell.toggle.on = config.cacheEnabled;
            cell.toggle.tag = section * 100 + row;
            [cell.toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
            return cell;
        }
        if (row == 1) {
            GHTFieldCell *cell = [[GHTFieldCell alloc] initWithTitle:@"有效期（天）"];
            cell.textField.text = [NSString stringWithFormat:@"%ld", (long)config.cacheTTLDays];
            cell.textField.placeholder = @"30";
            cell.textField.keyboardType = UIKeyboardTypeNumberPad;
            __weak typeof(self) weakSelf = self;
            cell.onEndEditing = ^(NSString *text) {
                GHTConfig *cfg = GHTConfig.shared;
                NSInteger days = text.integerValue;
                cfg.cacheTTLDays = days > 0 ? days : 30;
                [cfg persist];
                weakSelf.dirty = YES;
                [weakSelf.tableView reloadData];
            };
            return cell;
        }
        if (row == 2) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"缓存条目";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 条", (unsigned long)[GHTCache shared].entryCount];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }

        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"清除翻译缓存";
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        return cell;
    }

    if (section == GHTSettingsSectionIgnore) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = (row == 0 ? @"忽略词" : @"忽略页面");
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 条",
                                     (unsigned long)((row == 0 ? config.ignoreWords : config.ignorePages).count)];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (row == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"恢复英文原文";
        cell.textLabel.textColor = UIColor.systemBlueColor;
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        return cell;
    }
    if (row == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = @"版本";
        cell.detailTextLabel.text = GHTVersionString;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = @"上次错误";
    NSString *error = GHTConfig.shared.lastError;
    cell.detailTextLabel.text = error.length > 0 ? error : @"无";
    cell.detailTextLabel.numberOfLines = 1;
    cell.accessoryType = error.length > 0 ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    GHTConfig *config = GHTConfig.shared;
    NSInteger section = indexPath.section;
    NSInteger row = indexPath.row;

    if (section == GHTSettingsSectionAPI) {
        if (row == 2) {
            [self presentModelPicker];
            return;
        }
        if (row == 5) {
            [self runConnectionTest];
            return;
        }
        return;
    }

    if (section == GHTSettingsSectionCache && row == 3) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清除翻译缓存？"
                                                                        message:@"清除后下次翻译需要重新请求 API。"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"清除" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
            [[GHTCache shared] removeAll];
            [self.tableView reloadData];
            [GHTHUD toast:@"翻译缓存已清除"];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    if (section == GHTSettingsSectionIgnore) {
        [self presentIgnoreEditorForRow:row];
        return;
    }

    if (section == GHTSettingsSectionMaintenance) {
        if (row == 0) {
            [[GHTTranslator shared] restore];
            [GHTHUD toast:@"已恢复英文原文"];
        } else if (row == 2) {
            NSString *message = config.lastError.length > 0 ? config.lastError : @"暂无错误记录";
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"上次错误"
                                                                            message:message
                                                                     preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        }
    }
}

#pragma mark Actions

- (void)switchChanged:(UISwitch *)sender {
    GHTConfig *config = GHTConfig.shared;
    NSInteger section = sender.tag / 100;
    NSInteger row = sender.tag % 100;

    if (section == GHTSettingsSectionGeneral) {
        if (row == 0) config.enabled = sender.isOn;
        else config.autoTranslateOnNavigate = sender.isOn;
        if (row == 0 && !sender.isOn) [[GHTTranslator shared] restore];
    } else if (section == GHTSettingsSectionCache) {
        config.cacheEnabled = sender.isOn;
    }

    [config persist];
    self.dirty = YES;
    [GHTFloatBall refreshState];
    [self.tableView reloadData];
}

- (void)presentModelPicker {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择模型"
                                                                    message:nil
                                                             preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSString *model in GHTModelOptions) {
        [sheet addAction:[UIAlertAction actionWithTitle:model
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            GHTConfig *cfg = GHTConfig.shared;
            cfg.model = model;
            [cfg persist];
            weakSelf.dirty = YES;
            weakSelf.testStatus = nil;
            [weakSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:GHTSettingsSectionAPI]
                             withRowAnimation:UITableViewRowAnimationNone];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *anchor = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:GHTSettingsSectionAPI]];
    sheet.popoverPresentationController.sourceView = anchor ?: self.tableView;
    sheet.popoverPresentationController.sourceRect = anchor ? anchor.bounds : self.tableView.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)runConnectionTest {
    if (self.testClient) return;

    GHTConfig *config = GHTConfig.shared;
    if (config.apiKey.length == 0) {
        [GHTHUD toast:@"请先填写 API Key"];
        return;
    }

    self.testStatus = @"测试中…";
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:5 inSection:GHTSettingsSectionAPI]]
                          withRowAnimation:UITableViewRowAnimationNone];

    GHTDeepSeekClient *client = [[GHTDeepSeekClient alloc] initWithConfig:config];
    self.testClient = client;

    __weak typeof(self) weakSelf = self;
    [client testConnection:^(BOOL success, NSString *message) {
        weakSelf.testClient = nil;
        weakSelf.testStatus = success ? @"成功" : @"失败";
        [weakSelf.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:5 inSection:GHTSettingsSectionAPI]]
                                  withRowAnimation:UITableViewRowAnimationNone];
        [GHTHUD toast:message];
    }];
}

- (void)presentIgnoreEditorForRow:(NSInteger)row {
    [self.view endEditing:YES];
    GHTConfig *config = GHTConfig.shared;
    BOOL isWords = (row == 0);
    GHTTextListEditorViewController *editor =
        [[GHTTextListEditorViewController alloc] initWithTitle:(isWords ? @"忽略词" : @"忽略页面")
                                                         items:(isWords ? config.ignoreWords : config.ignorePages)
                                                   placeholder:(isWords ? @"每行一个词，至少 2 个字符，例如：magpie" : @"每行一条规则，例如：*magpie* 或 /release/i")];
    __weak typeof(self) weakSelf = self;
    editor.onSave = ^(NSArray<NSString *> *items) {
        GHTConfig *cfg = GHTConfig.shared;
        if (isWords) cfg.ignoreWords = items;
        else cfg.ignorePages = items;
        [cfg persist];
        weakSelf.dirty = YES;
        [weakSelf.tableView reloadData];
    };
    [self.navigationController pushViewController:editor animated:YES];
}

@end
