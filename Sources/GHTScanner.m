//
//  GHTScanner.m
//  GHTrans
//

#import "GHTScanner.h"
#import "GHTLanguage.h"
#import "GHTRichText.h"
#import "GHTSettingsWindow.h"

static const NSInteger kGHTHUDTag = 0x47485448; // 'GHTH'
static const NSInteger kGHTOverlayTag = 0x47484F56; // 'GHOV'

@implementation GHTScanner

#pragma mark - Scan

+ (NSArray<GHTTextItem *> *)scanWithScope:(GHTScope)scope config:(GHTConfig *)config {
    NSMutableArray<GHTTextItem *> *items = [NSMutableArray array];
    NSMutableSet<UIView *> *seen = [NSMutableSet set];
    NSString *pageSignature = [self pageSignature] ?: @"";

    for (UIWindow *window in [self candidateWindows]) {
        if (window.isHidden || window.alpha < 0.01) continue;
        if ([GHTWindowManager isPluginWindow:window]) continue;
        if (window.windowLevel > UIWindowLevelNormal + 1) continue;
        [self walkView:window window:window scope:scope config:config items:items seen:seen];
    }

    for (GHTTextItem *item in items) {
        item.pageSignature = pageSignature;
    }

    [items sortUsingComparator:^NSComparisonResult(GHTTextItem *a, GHTTextItem *b) {
        UILabel *la = a.label;
        UILabel *lb = b.label;
        if (!la || !lb) return NSOrderedSame;
        CGRect ra = [la convertRect:la.bounds toView:nil];
        CGRect rb = [lb convertRect:lb.bounds toView:nil];
        if (fabs(ra.origin.y - rb.origin.y) > 1.0) {
            return ra.origin.y < rb.origin.y ? NSOrderedAscending : NSOrderedDescending;
        }
        if (ra.origin.x < rb.origin.x) return NSOrderedAscending;
        if (ra.origin.x > rb.origin.x) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    return items;
}

+ (NSArray<UIWindow *> *)candidateWindows {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (![windows containsObject:window]) [windows addObject:window];
        }
    }
    if (windows.count == 0) {
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            if (![windows containsObject:window]) [windows addObject:window];
        }
    }
    return windows;
}

+ (void)walkView:(UIView *)view
          window:(UIWindow *)window
           scope:(GHTScope)scope
          config:(GHTConfig *)config
           items:(NSMutableArray<GHTTextItem *> *)items
            seen:(NSMutableSet<UIView *> *)seen {
    if (!view || view.hidden || view.alpha < 0.01) return;

    NSString *className = NSStringFromClass(view.class);
    if ([className hasPrefix:@"GHT"] || view.tag == kGHTHUDTag || view.tag == kGHTOverlayTag) return;
    // GitHub 的仓库名/用户名元数据行统一由 LinkableTextView 承载，按扩展的范围跳过。
    if ([className containsString:@"LinkableTextView"]) return;

    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        if (![seen containsObject:label] && [self view:label matchesScope:scope]) {
            GHTTextItem *item = [self itemForLabel:label config:config];
            if (item) {
                [items addObject:item];
                [seen addObject:label];
            }
        }
        for (UIView *subview in view.subviews) {
            [self walkView:subview window:window scope:scope config:config items:items seen:seen];
        }
        return;
    }

    if ([view isKindOfClass:UITextView.class]) {
        UITextView *textView = (UITextView *)view;
        // 可编辑输入框不参与翻译（评论框、搜索框等）
        if (textView.isEditable) return;
        if (![seen containsObject:textView] && [self view:textView matchesScope:scope]) {
            GHTTextItem *item = [self itemForTextView:textView config:config];
            if (item) {
                [items addObject:item];
                [seen addObject:textView];
            }
        }
        // 不进入 UITextView 内部的 _UITextLayoutView / 私有 Label，避免重复翻译
        return;
    }

    for (UIView *subview in view.subviews) {
        [self walkView:subview window:window scope:scope config:config items:items seen:seen];
    }
}

#pragma mark - Item

+ (GHTTextItem *)itemForLabel:(UILabel *)label config:(GHTConfig *)config {
    if (!label) return nil;

    NSAttributedString *source = label.attributedText;
    BOOL usesPlainText = (source.length == 0);
    if (usesPlainText) {
        NSString *text = label.text;
        if (text.length == 0) return nil;
        NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
        if (label.font) attrs[NSFontAttributeName] = label.font;
        if (label.textColor) attrs[NSForegroundColorAttributeName] = label.textColor;
        source = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    }

    NSString *plain = source.string;
    if (plain.length == 0) return nil;
    if ([self isInsideChrome:label] && [GHTLanguage isLikelyHandleOrRepo:plain]) return nil;
    // 仓库/用户链接的 UIButtonLabel（如 yetone、magpie）不翻译。
    if ([NSStringFromClass(label.class) isEqualToString:@"UIButtonLabel"] &&
        [GHTLanguage isLikelyHandleOrRepo:plain]) return nil;
    if (![GHTLanguage isTranslatableText:plain font:label.font config:config]) return nil;

    GHTRichTextPlan *plan = [GHTRichTextPlan planWithAttributedString:source];
    NSString *apiText = plan.apiText.length > 0 ? plan.apiText : plain;
    if (![GHTLanguage isTranslatableText:apiText font:label.font config:config]) return nil;

    GHTTextItem *item = [GHTTextItem new];
    item.label = label;
    item.plainText = plain;
    item.sourceAttributed = source;
    item.sourceFont = label.font;
    item.sourceColor = label.textColor;
    item.plan = plan;
    item.apiText = apiText;
    item.usesPlainText = usesPlainText;
    return item;
}

+ (GHTTextItem *)itemForTextView:(UITextView *)textView config:(GHTConfig *)config {
    if (!textView || textView.isEditable) return nil;

    NSAttributedString *source = textView.attributedText;
    BOOL usesPlainText = (source.length == 0);
    if (usesPlainText) {
        NSString *text = textView.text;
        if (text.length == 0) return nil;
        NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
        UIFont *font = textView.font ?: [UIFont systemFontOfSize:17];
        attrs[NSFontAttributeName] = font;
        if (textView.textColor) attrs[NSForegroundColorAttributeName] = textView.textColor;
        source = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    }

    UIFont *font = textView.font ?: [UIFont systemFontOfSize:17];
    NSString *plain = source.string;
    if (plain.length == 0) return nil;
    if ([self isInsideChrome:textView] && [GHTLanguage isLikelyHandleOrRepo:plain]) return nil;
    if (![GHTLanguage isTranslatableText:plain font:font config:config]) return nil;

    GHTRichTextPlan *plan = [GHTRichTextPlan planWithAttributedString:source];
    NSString *apiText = plan.apiText.length > 0 ? plan.apiText : plain;
    if (![GHTLanguage isTranslatableText:apiText font:font config:config]) return nil;

    GHTTextItem *item = [GHTTextItem new];
    item.textView = textView;
    item.plainText = plain;
    item.sourceAttributed = source;
    item.sourceFont = font;
    item.sourceColor = textView.textColor;
    item.plan = plan;
    item.apiText = apiText;
    item.usesPlainText = usesPlainText;
    return item;
}

#pragma mark - Scope

+ (BOOL)label:(UILabel *)label matchesScope:(GHTScope)scope {
    return [self view:label matchesScope:scope];
}

+ (BOOL)view:(UIView *)view matchesScope:(GHTScope)scope {
    if (!view) return NO;
    if (view.bounds.size.width < 1.0 || view.bounds.size.height < 1.0) return NO;
    if (!view.window) return NO;
    if ([GHTWindowManager isPluginWindow:view.window]) return NO;

    switch (scope) {
        case GHTScopeChrome:
            return [self isInsideChrome:view];
        case GHTScopePage:
            return [self isVisibleInWindow:view requireIntersection:NO];
        case GHTScopeVisible:
        default:
            return [self isVisibleInWindow:view requireIntersection:YES];
    }
}

+ (BOOL)isVisibleInWindow:(UIView *)view requireIntersection:(BOOL)requireIntersection {
    if (!view.window) return NO;
    if (!requireIntersection) return YES;

    CGRect frame = [view convertRect:view.bounds toView:view.window];
    if (CGRectIsEmpty(frame) || CGRectIsNull(frame)) return NO;
    return CGRectIntersectsRect(frame, view.window.bounds);
}

+ (BOOL)isInsideChrome:(UIView *)view {
    UIView *superview = view.superview;
    while (superview) {
        if ([superview isKindOfClass:UINavigationBar.class] ||
            [superview isKindOfClass:UITabBar.class] ||
            [superview isKindOfClass:UIToolbar.class]) {
            return YES;
        }
        superview = superview.superview;
    }
    return NO;
}

#pragma mark - Page signature

+ (NSString *)pageSignature {
    UIWindow *host = [GHTWindowManager hostWindow];
    UIViewController *root = host.rootViewController;
    if (!root) return nil;

    UIViewController *top = [self topViewControllerFrom:root];
    if (!top) return nil;

    NSString *className = NSStringFromClass(top.class) ?: @"UIViewController";
    NSString *title = top.navigationItem.title ?: top.title ?: @"";
    if (title.length == 0) {
        // SwiftUI 页面通常把标题放在子控制器或导航栏 topItem 上
        UIViewController *child = top.childViewControllers.firstObject;
        title = child.navigationItem.title ?: child.title ?: @"";
    }
    if (title.length == 0) {
        title = top.navigationController.navigationBar.topItem.title ?: @"";
    }
    return [NSString stringWithFormat:@"%@|%@", className, title];
}

+ (NSString *)cachedPageSignature {
    static NSString *cached = nil;
    static CFAbsoluteTime timestamp = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!cached || now - timestamp > 0.4) {
        cached = [self pageSignature];
        timestamp = now;
    }
    return cached;
}

+ (UIViewController *)topViewControllerFrom:(UIViewController *)viewController {
    UIViewController *current = viewController;
    while (current) {
        UIViewController *presented = current.presentedViewController;
        if (presented && !presented.isBeingDismissed) {
            current = presented;
            continue;
        }
        if ([current isKindOfClass:UINavigationController.class]) {
            UIViewController *visible = ((UINavigationController *)current).visibleViewController;
            if (visible && visible != current) {
                current = visible;
                continue;
            }
        }
        if ([current isKindOfClass:UITabBarController.class]) {
            UIViewController *selected = ((UITabBarController *)current).selectedViewController;
            if (selected && selected != current) {
                current = selected;
                continue;
            }
        }
        if ([current isKindOfClass:UISplitViewController.class]) {
            UIViewController *last = ((UISplitViewController *)current).viewControllers.lastObject;
            if (last && last != current) {
                current = last;
                continue;
            }
        }
        break;
    }
    return current;
}

@end
