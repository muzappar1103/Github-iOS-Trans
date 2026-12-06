//
//  GHTTextListEditorViewController.m
//  GHTrans
//

#import "GHTTextListEditorViewController.h"

@interface GHTTextListEditorViewController () <UITextViewDelegate>
@property (nonatomic, copy) NSString *editorTitle;
@property (nonatomic, copy) NSArray<NSString *> *initialItems;
@property (nonatomic, copy) NSString *placeholderText;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *placeholderLabel;
@property (nonatomic, assign) BOOL didSave;
@end

@implementation GHTTextListEditorViewController

- (instancetype)initWithTitle:(NSString *)title
                        items:(NSArray<NSString *> *)items
                  placeholder:(NSString *)placeholder {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _editorTitle = [title copy];
        _initialItems = [items copy] ?: @[];
        _placeholderText = [placeholder copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.editorTitle;
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(save)];

    UITextView *textView = [UITextView new];
    textView.translatesAutoresizingMaskIntoConstraints = NO;
    textView.font = [UIFont monospacedSystemFontOfSize:14.0 weight:UIFontWeightRegular];
    textView.textColor = UIColor.labelColor;
    textView.backgroundColor = UIColor.clearColor;
    textView.textContainerInset = UIEdgeInsetsMake(16, 14, 24, 14);
    textView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    textView.autocorrectionType = UITextAutocorrectionTypeNo;
    textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    textView.smartQuotesType = UITextSmartQuotesTypeNo;
    textView.smartDashesType = UITextSmartDashesTypeNo;
    textView.delegate = self;
    textView.text = [self.initialItems componentsJoinedByString:@"\n"];
    [self.view addSubview:textView];
    self.textView = textView;

    UILabel *placeholder = [UILabel new];
    placeholder.translatesAutoresizingMaskIntoConstraints = NO;
    placeholder.text = self.placeholderText;
    placeholder.textColor = UIColor.placeholderTextColor;
    placeholder.font = [UIFont systemFontOfSize:14.0];
    placeholder.numberOfLines = 0;
    placeholder.userInteractionEnabled = NO;
    [self.view addSubview:placeholder];
    self.placeholderLabel = placeholder;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [textView.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],

        [placeholder.leadingAnchor constraintEqualToAnchor:textView.leadingAnchor constant:19],
        [placeholder.trailingAnchor constraintEqualToAnchor:textView.trailingAnchor constant:-19],
        [placeholder.topAnchor constraintEqualToAnchor:textView.topAnchor constant:16],
    ]];

    [self updatePlaceholder];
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
    if (!self.didSave && self.isMovingFromParentViewController) {
        [self commit];
    }
}

- (void)keyboardWillChange:(NSNotification *)note {
    CGRect endFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect converted = [self.view convertRect:endFrame fromView:nil];
    CGFloat overlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(converted));
    UIEdgeInsets inset = UIEdgeInsetsMake(0, 0, overlap, 0);
    self.textView.contentInset = inset;
    self.textView.scrollIndicatorInsets = inset;
}

- (void)updatePlaceholder {
    self.placeholderLabel.hidden = self.textView.text.length > 0;
}

- (void)textViewDidChange:(UITextView *)textView {
    [self updatePlaceholder];
}

- (void)save {
    [self commit];
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)commit {
    if (self.didSave) return;
    self.didSave = YES;

    NSMutableArray<NSString *> *items = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *line in [self.textView.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0) continue;
        if ([trimmed hasPrefix:@"#"]) continue;
        if ([seen containsObject:trimmed]) continue;
        [seen addObject:trimmed];
        [items addObject:trimmed];
    }

    if (self.onSave) self.onSave(items.copy);
}

@end
