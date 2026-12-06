//
//  GHTFloatBall.m
//  GHTrans
//
//  悬浮液态翻译球：取代原导航栏注入方案。
//  单击 = 翻译/恢复；长按 = 打开设置；拖动 = 全屏移动并吸附最近边缘。
//  形变参数（水滴拉伸 / 撞边压缩 / 自动折叠）照搬小红书 XHSPhotoSave 项目。
//

#import "GHTFloatBall.h"
#import "GHTConfig.h"
#import "GHTLog.h"
#import "GHTRuntime.h"
#import "GHTSettingsWindow.h"
#import "GHTTranslator.h"
#import <QuartzCore/QuartzCore.h>
#import <roothide.h>

#pragma mark - Constants

static const CGFloat kFloatSide          = 48.0;
static const CGFloat kCollapsedSide      = 30.0;
static const CGFloat kCollapsedAlpha     = 0.90;
static const CGFloat kEdgeMargin         = 8.0;
static const NSTimeInterval kCollapseDelay = 3.0;
static const CGFloat kBlobStretch        = 0.13;
static const CGFloat kBlobAttractRange   = 84.0;
static const CGFloat kBlobImpactSquash   = 0.88;
static const NSInteger kFloatWindowTag   = 0x47484642; // 'GHFB'
const NSInteger GHTFloatWindowTag = 0x47484642;
static const NSTimeInterval kLongPressDuration = 0.45;

static NSString * const kPosXKey = @"GHTFloatBallX";
static NSString * const kPosYKey = @"GHTFloatBallY";

#pragma mark - Float window (recognised as plugin window)

@interface GHTFloatWindow : UIWindow
@end

#pragma mark - Globals

static GHTFloatWindow *gWindow = nil;
static UIButton       *gButton = nil;

static CGFloat gBaseScale  = 1.0;   // 折叠基础缩放
static CGFloat gPressScale = 1.0;   // 按下瞬间收缩
static CGFloat gSquashX    = 1.0;   // 水滴横向
static CGFloat gSquashY    = 1.0;   // 水滴纵向
static CGPoint gSmoothVel  = {0, 0};
static BOOL     gCollapsed = NO;
static NSInteger gCollapseGen = 0;
static BOOL     gInstalling = NO;
static BOOL     gDragging   = NO;

#pragma mark - Float window implementation (after globals so hitTest can see them)

@implementation GHTFloatWindow
- (BOOL)canBecomeKeyWindow { return NO; }

// 关键：默认 UIWindow 会让 rootView 吞掉全屏触摸，导致下层 GitHub 滑不动。
// 只让悬浮球（及其子视图）接收事件；命中全屏透明背景时返回 nil，事件穿透到下层 window。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (gCollapsed && gButton && !gButton.hidden) {
        CGRect hot = CGRectInset(gButton.frame, -12.0, -12.0);
        if (CGRectContainsPoint(hot, point)) return gButton;
    }
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit) return nil;
    if (!gButton) return nil;
    if (hit == self.rootViewController.view) return nil;
    return hit;
}
@end

#pragma mark - Transform helper (single source of truth)

static CGAffineTransform GHTFloatTransform(void) {
    CGFloat s = gBaseScale * gPressScale;
    return CGAffineTransformMakeScale(s * gSquashX, s * gSquashY);
}

static void GHTResetSquash(void) {
    gSquashX = 1.0;
    gSquashY = 1.0;
    gSmoothVel = CGPointZero;
}

#pragma mark - Drag squash (area-preserving, axis-aligned)

static void GHTUpdateDragSquash(CGPoint velocity, CGSize screen, CGPoint center) {
    gSmoothVel.x = gSmoothVel.x * 0.68 + velocity.x * 0.32;
    gSmoothVel.y = gSmoothVel.y * 0.68 + velocity.y * 0.32;
    CGFloat speed = hypot(gSmoothVel.x, gSmoothVel.y);
    CGFloat norm  = MIN(1.0, speed / 1500.0);
    CGFloat sx = 1.0, sy = 1.0;
    if (norm > 0.02) {
        CGFloat stretch = kBlobStretch * norm;
        if (fabs(gSmoothVel.x) >= fabs(gSmoothVel.y)) {
            sx = 1.0 + stretch;
            sy = 1.0 / (1.0 + stretch);
        } else {
            sy = 1.0 + stretch;
            sx = 1.0 / (1.0 + stretch);
        }
    }
    CGFloat edgeDist = MIN(center.x, screen.width - center.x);
    if (edgeDist < kBlobAttractRange) {
        CGFloat a = 1.0 - MAX(0.0, edgeDist) / kBlobAttractRange;
        a = a * a;
        sx *= (1.0 - 0.10 * a);
        sy *= (1.0 + 0.07 * a);
    }
    gSquashX = sx;
    gSquashY = sy;
}

static void GHTApplyShadow(BOOL lifted) {
    if (!gButton) return;
    gButton.layer.shadowOpacity = lifted ? 0.45f : 0.28f;
    gButton.layer.shadowRadius  = lifted ? 13.0  : 8.0;
    gButton.layer.shadowOffset  = CGSizeMake(0, lifted ? 6.0 : 2.0);
}

#pragma mark - Brand image (roothide path)

static UIImage *GHTBrandImage(void) {
    static UIImage *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = jbroot(@"/Library/Application Support/GHTrans/icon.png");
        cached = [UIImage imageWithContentsOfFile:path];
        if (cached) {
            GHTLogInfo("brand icon loaded from %{public}@", path);
        } else {
            GHTLogError("brand icon missing at %{public}@", path);
        }
    });
    return cached;
}

static UIImage *GHTCircularImage(UIImage *image, CGFloat side) {
    if (!image || side <= 0) return nil;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *clip = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, side, side)];
        [clip addClip];
        CGFloat scale = MAX(side / image.size.width, side / image.size.height);
        CGFloat w = image.size.width * scale;
        CGFloat h = image.size.height * scale;
        [image drawInRect:CGRectMake((side - w) / 2.0, (side - h) / 2.0, w, h)];
    }];
}

#pragma mark - Ripple (processing indicator)

static NSArray<CAShapeLayer *> *gRipples = nil;

// 两圈橙色波纹交错扩散：scale 1.0→2.0 + alpha 0.6→0，每圈 1.5s，相位差 0.75s。
static void GHTStartRipple(void) {
    if (!gButton || gRipples.count > 0) return;
    const CGFloat lineW = 2.0;

    NSMutableArray<CAShapeLayer *> *rings = [NSMutableArray array];
    for (NSInteger i = 0; i < 2; i++) {
        CAShapeLayer *ring = [CAShapeLayer layer];
        ring.frame = gButton.bounds;
        ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(gButton.bounds, lineW / 2.0, lineW / 2.0)].CGPath;
        ring.strokeColor = UIColor.systemOrangeColor.CGColor;
        ring.fillColor = UIColor.clearColor.CGColor;
        ring.lineWidth = lineW;
        ring.opacity = 0.0;

        CABasicAnimation *scaleAnim = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        scaleAnim.fromValue = @1.0;
        scaleAnim.toValue = @2.0;

        CABasicAnimation *fadeAnim = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fadeAnim.fromValue = @0.6;
        fadeAnim.toValue = @0.0;

        CAAnimationGroup *group = [CAAnimationGroup animation];
        group.animations = @[scaleAnim, fadeAnim];
        group.duration = 1.5;
        group.repeatCount = HUGE_VALF;
        group.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        group.removedOnCompletion = NO;
        group.timeOffset = i * 0.75; // 相位错开，前一圈扩散到一半时后一圈开始

        [ring addAnimation:group forKey:@"ripple"];
        [gButton.layer addSublayer:ring];
        [rings addObject:ring];
    }
    gRipples = rings;
}

static void GHTStopRipple(void) {
    for (CAShapeLayer *r in gRipples) [r removeFromSuperlayer];
    gRipples = nil;
}

#pragma mark - State

static void GHTRefreshStateInternal(void) {
    if (!gButton) return;
    GHTConfig *config = GHTConfig.shared;
    BOOL enabled = config.enabled;
    BOOL processing = GHTTranslator.shared.processing;
    BOOL translated = [GHTTranslator.shared isCurrentPageTranslated];

    UIColor *border = UIColor.whiteColor;
    CGFloat borderW = 1.0;
    CGFloat alpha = 1.0;
    if (!enabled) {
        border = UIColor.systemGray3Color;
        borderW = 1.0;
        alpha = 0.55;
    } else if (processing) {
        border = UIColor.systemOrangeColor;
        borderW = 2.0;
    } else if (translated) {
        border = UIColor.systemBlueColor;
        borderW = 2.0;
    }
    gButton.layer.borderColor = border.CGColor;
    gButton.layer.borderWidth = borderW;
    gButton.alpha = gCollapsed ? (alpha * kCollapsedAlpha) : alpha;

    if (processing && enabled) {
        GHTStartRipple();
    } else {
        GHTStopRipple();
    }

    if (!enabled) {
        gButton.accessibilityLabel = @"翻译已关闭";
        gButton.accessibilityValue = @"长按打开设置";
    } else if (processing) {
        gButton.accessibilityLabel = @"正在翻译";
        gButton.accessibilityValue = @"请稍候";
    } else if (translated) {
        gButton.accessibilityLabel = @"恢复英文原文";
        gButton.accessibilityValue = @"已翻译";
    } else {
        gButton.accessibilityLabel = @"翻译页面";
        gButton.accessibilityValue = @"未翻译";
    }
}

#pragma mark - Collapse / expand

static void GHTScheduleCollapse(void);

static void GHTCollapseIfPinned(void) {
    if (!gButton || !gWindow || gCollapsed || gDragging) return;
    CGFloat side = kFloatSide;
    CGFloat width = gWindow.bounds.size.width;
    CGFloat margin = kEdgeMargin;
    CGFloat originX = gButton.center.x - side / 2.0;
    CGFloat leftGap = originX - margin;
    CGFloat rightGap = (width - side - margin) - originX;
    BOOL pinnedLeft  = fabs(leftGap) < 4.0;
    BOOL pinnedRight = fabs(rightGap) < 4.0;
    if (!pinnedLeft && !pinnedRight) return;

    gCollapsed = YES;
    CGFloat scale = kCollapsedSide / kFloatSide;
    CGFloat centerX = pinnedLeft ? 0.0 : width;
    GHTApplyShadow(NO);
    GHTResetSquash();
    gBaseScale = scale;
    gPressScale = 1.0;
    [UIView animateWithDuration:0.34
                          delay:0
         usingSpringWithDamping:0.86
          initialSpringVelocity:0.15
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gButton.transform = GHTFloatTransform();
        gButton.center = CGPointMake(centerX, gButton.center.y);
        gButton.alpha = kCollapsedAlpha;
    } completion:nil];
}

static void GHTExpand(BOOL animated) {
    if (!gButton || !gWindow || !gCollapsed) return;
    CGFloat side = kFloatSide;
    CGFloat width = gWindow.bounds.size.width;
    CGFloat margin = kEdgeMargin;
    UIEdgeInsets inset = gWindow.safeAreaInsets;
    CGFloat minCenterY = inset.top + margin + side / 2.0;
    CGFloat maxCenterY = gWindow.bounds.size.height - inset.bottom - margin - side / 2.0;
    if (maxCenterY < minCenterY) maxCenterY = minCenterY;
    BOOL pinnedLeft = (gButton.center.x < width / 2.0);
    CGFloat centerX = pinnedLeft ? (margin + side / 2.0) : (width - margin - side / 2.0);
    CGFloat centerY = MAX(minCenterY, MIN(gButton.center.y, maxCenterY));
    gCollapsed = NO;
    gBaseScale = 1.0;
    gPressScale = 1.0;
    GHTResetSquash();
    void (^apply)(void) = ^{
        gButton.transform = GHTFloatTransform();
        gButton.center = CGPointMake(centerX, centerY);
        gButton.alpha = 1.0;
    };
    GHTApplyShadow(YES);
    if (animated) {
        [UIView animateWithDuration:0.40
                              delay:0
             usingSpringWithDamping:0.72
              initialSpringVelocity:0.55
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

static void GHTScheduleCollapse(void) {
    if (!gButton || !gWindow) return;
    gCollapseGen++;
    NSInteger gen = gCollapseGen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCollapseDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (gen != gCollapseGen) return;
        GHTCollapseIfPinned();
    });
}

#pragma mark - Gesture handler

@interface GHTFloatHandler : NSObject
+ (instancetype)shared;
@end

@implementation GHTFloatHandler

+ (instancetype)shared {
    static GHTFloatHandler *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (void)handleTap:(UIButton *)sender {
    if (gDragging) return;
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [gen prepare];
        [gen impactOccurred];
    }
    // 缩放脉冲
    gPressScale = 0.86;
    [UIView animateWithDuration:0.18
                          delay:0
         usingSpringWithDamping:0.55
          initialSpringVelocity:0.4
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gButton.transform = GHTFloatTransform();
    } completion:^(__unused BOOL f) {
        gPressScale = 1.0;
        [UIView animateWithDuration:0.28
                              delay:0
             usingSpringWithDamping:0.55
              initialSpringVelocity:0.4
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            gButton.transform = GHTFloatTransform();
        } completion:nil];
    }];

    [GHTTranslator.shared toggleCurrentPageTranslation];
    GHTRefreshStateInternal();
    GHTScheduleCollapse();
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen prepare];
        [gen impactOccurred];
    }

    // 计算球在 window 坐标系的「未形变」frame：center ± side/2，避免 transform 撑大
    if (gButton && gWindow) {
        CGFloat side = gButton.bounds.size.width;
        CGPoint centerInWindow = [gButton.superview convertPoint:gButton.center toView:nil];
        CGRect ballFrame = CGRectMake(centerInWindow.x - side / 2.0,
                                      centerInWindow.y - side / 2.0,
                                      side, side);
        // 球的主色（与菠萝图橙黄渐变一致的基色）
        UIColor *ballColor = [UIColor colorWithRed:1.0 green:0.62 blue:0.04 alpha:1.0];
        // morph 期间隐藏球本体，避免与 morph 视图重叠
        gButton.hidden = YES;
        [GHTWindowManager presentSettingsWithMorphFromBallFrame:ballFrame ballColor:ballColor];
        // 设置面板关闭后由 GHTSettingsWindow.dismissSettings 再恢复显示（见 GHTFloatBall refreshState）
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            gButton.hidden = NO;
        });
    } else {
        [GHTWindowManager presentSettings];
    }
    GHTScheduleCollapse();
}

- (void)handleTouchDown:(UIButton *)sender {
    GHTExpand(NO);
    gPressScale = 0.94;
    [UIView animateWithDuration:0.12
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gButton.transform = GHTFloatTransform();
    } completion:nil];
}

- (void)handleTouchUp:(UIButton *)sender {
    gPressScale = 1.0;
    [UIView animateWithDuration:0.34
                          delay:0
         usingSpringWithDamping:0.62
          initialSpringVelocity:0.45
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gButton.transform = GHTFloatTransform();
    } completion:nil];
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    if (!gWindow || !gButton) return;
    UIView *view = gesture.view;
    if (!view) return;
    CGSize bounds = gWindow.bounds.size;
    UIEdgeInsets inset = gWindow.safeAreaInsets;
    CGFloat margin = kEdgeMargin;
    CGFloat side = view.bounds.size.width;
    CGFloat minX = margin;
    CGFloat maxX = bounds.width - side - margin;
    CGFloat minY = inset.top + margin;
    CGFloat maxY = bounds.height - side - inset.bottom - margin;
    if (maxX < minX) maxX = minX;
    if (maxY < minY) maxY = minY;

    CGPoint translation = [gesture translationInView:view.superview];
    CGPoint center = CGPointMake(view.center.x + translation.x, view.center.y + translation.y);
    center.x = MAX(minX + side / 2.0, MIN(center.x, maxX + side / 2.0));
    center.y = MAX(minY + side / 2.0, MIN(center.y, maxY + side / 2.0));
    view.center = center;
    [gesture setTranslation:CGPointZero inView:view.superview];

    if (gesture.state == UIGestureRecognizerStateBegan) {
        gDragging = YES;
        gCollapseGen++;
        GHTExpand(NO);
        gSmoothVel = CGPointZero;
        GHTApplyShadow(YES);
        if (@available(iOS 10.0, *)) {
            UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
            [gen prepare];
            [gen impactOccurred];
        }
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        GHTUpdateDragSquash([gesture velocityInView:view.superview], bounds, center);
        view.transform = GHTFloatTransform();
    }
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled ||
        gesture.state == UIGestureRecognizerStateFailed) {

        CGFloat originX = view.center.x - side / 2.0;
        CGFloat leftGap = originX - minX;
        CGFloat rightGap = maxX - originX;
        BOOL snapLeft = (leftGap <= rightGap);
        CGFloat targetCenterX = snapLeft ? (minX + side / 2.0) : (maxX + side / 2.0);
        CGFloat distance = fabs(targetCenterX - view.center.x);
        CGFloat impactX = kBlobImpactSquash;
        CGFloat impactY = 1.0 / kBlobImpactSquash;

        void (^persist)(void) = ^{
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            [defaults setDouble:view.frame.origin.x forKey:kPosXKey];
            [defaults setDouble:view.frame.origin.y forKey:kPosYKey];
        };
        void (^bounce)(void) = ^{
            [UIView animateWithDuration:0.52
                                  delay:0
                 usingSpringWithDamping:0.42
                  initialSpringVelocity:0.55
                                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                gSquashX = 1.0;
                gSquashY = 1.0;
                view.transform = GHTFloatTransform();
            } completion:^(__unused BOOL f) {
                persist();
                gDragging = NO;
                GHTScheduleCollapse();
            }];
        };

        GHTApplyShadow(YES);
        CGFloat glide = 0.28 + MIN(0.22, distance / 1000.0);
        [UIView animateWithDuration:glide
                              delay:0
             usingSpringWithDamping:0.82
              initialSpringVelocity:0.25
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            view.center = CGPointMake(targetCenterX, view.center.y);
            gSquashX = impactX;
            gSquashY = impactY;
            view.transform = GHTFloatTransform();
        } completion:^(__unused BOOL f) {
            bounce();
        }];
    }
}

@end

#pragma mark - Install

static UIWindowScene *GHTActiveScene(void) {
    UIWindowScene *attached = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (!attached && ws.activationState != UISceneActivationStateUnattached) attached = ws;
    }
    return attached;
}

static BOOL GHTFloatWindowHealthy(void) {
    return gWindow && !gWindow.hidden && gButton && gButton.superview;
}

static void GHTTeardown(void) {
    GHTStopRipple();
    [gButton removeFromSuperview];
    gButton = nil;
    gWindow.hidden = YES;
    gWindow.rootViewController = nil;
    gWindow = nil;
    gCollapsed = NO;
}

static BOOL GHTInstallInternal(void) {
    if (GHTFloatWindowHealthy()) return YES;
    if (gButton || gWindow) GHTTeardown();

    UIWindowScene *scene = GHTActiveScene();
    if (!scene) {
        GHTLogError("float install skipped: no scene");
        return NO;
    }
    CGRect bounds = scene.coordinateSpace.bounds;
    if (bounds.size.width < 100 || bounds.size.height < 100) {
        GHTLogError("float install skipped: scene bounds not ready");
        return NO;
    }

    gWindow = [[GHTFloatWindow alloc] initWithWindowScene:scene];
    gWindow.frame = bounds;
    gWindow.windowLevel = UIWindowLevelNormal + 1;
    gWindow.backgroundColor = UIColor.clearColor;
    gWindow.tag = kFloatWindowTag;
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = UIColor.clearColor;
    gWindow.rootViewController = root;
    gWindow.hidden = NO;

    CGFloat side = kFloatSide;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    CGFloat x = [defaults doubleForKey:kPosXKey];
    CGFloat y = [defaults doubleForKey:kPosYKey];
    CGSize screen = gWindow.bounds.size;
    if (x <= 0 && y <= 0) {
        x = screen.width - side - kEdgeMargin;
        y = screen.height * 0.5;
    }
    {
        UIEdgeInsets inset = gWindow.safeAreaInsets;
        CGFloat margin = kEdgeMargin;
        CGFloat minX = margin;
        CGFloat maxX = screen.width - side - margin;
        CGFloat minY = inset.top + margin;
        CGFloat maxY = screen.height - side - inset.bottom - margin;
        if (maxX < minX) maxX = minX;
        if (maxY < minY) maxY = minY;
        x = MAX(minX, MIN(x, maxX));
        y = MAX(minY, MIN(y, maxY));
        x = ((x + side / 2.0) < screen.width / 2.0) ? minX : maxX;
    }
    button.frame = CGRectMake(x, y, side, side);

    UIImage *brand = GHTBrandImage();
    UIImage *circular = brand ? GHTCircularImage(brand, side * UIScreen.mainScreen.scale) : nil;
    if (circular) {
        [button setImage:circular forState:UIControlStateNormal];
        button.imageView.contentMode = UIViewContentModeScaleAspectFill;
        button.backgroundColor = UIColor.clearColor;
    } else {
        // Fallback：与旧导航栏一致的 SF Symbol
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold];
        UIImage *sf = [UIImage systemImageNamed:@"a.circle" withConfiguration:cfg];
        [button setImage:sf forState:UIControlStateNormal];
        button.tintColor = UIColor.whiteColor;
        button.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.58];
    }

    button.layer.cornerRadius = side / 2.0;
    button.layer.masksToBounds = NO; // 允许阴影；圆形裁剪由图片本身保证
    button.layer.borderWidth = 1.0;
    button.layer.borderColor = UIColor.whiteColor.CGColor;
    button.layer.shadowColor = UIColor.blackColor.CGColor;
    button.layer.shadowOpacity = 0.35;
    button.layer.shadowRadius = 11.0;
    button.layer.shadowOffset = CGSizeMake(0, 4);

    button.accessibilityLabel = @"翻译页面";
    button.accessibilityHint = @"轻点翻译当前页面，长按打开设置，拖动改变位置";

    GHTFloatHandler *handler = GHTFloatHandler.shared;
    [button addTarget:handler action:@selector(handleTap:)       forControlEvents:UIControlEventTouchUpInside];
    [button addTarget:handler action:@selector(handleTouchDown:) forControlEvents:UIControlEventTouchDown];
    [button addTarget:handler action:@selector(handleTouchUp:)   forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:handler action:@selector(handleLongPress:)];
    lp.minimumPressDuration = kLongPressDuration;
    [button addGestureRecognizer:lp];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:handler action:@selector(handlePan:)];
    [button addGestureRecognizer:pan];

    [gWindow.rootViewController.view addSubview:button];
    gButton = button;

    GHTRefreshStateInternal();
    GHTScheduleCollapse();
    GHTLogInfo("float ball installed at %.0f,%.0f", x, y);
    return YES;
}

#pragma mark - Public

@implementation GHTFloatBall

+ (void)installIfNeeded {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self installIfNeeded]; });
        return;
    }
    if (gInstalling) return;
    if (GHTFloatWindowHealthy()) {
        GHTRefreshStateInternal();
        return;
    }
    gInstalling = YES;
    @try {
        if (!GHTInstallInternal()) {
            [self retryLater];
        }
    } @catch (__unused NSException *e) {
        GHTLogError("float install exception");
        [self retryLater];
    } @finally {
        gInstalling = NO;
    }
}

+ (void)retryLater {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self installIfNeeded];
    });
}

+ (void)refreshState {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshState]; });
        return;
    }
    GHTRefreshStateInternal();
}

+ (BOOL)triggerTapProgrammatically {
    if (!gButton) return NO;
    void (^fire)(void) = ^{
        [gButton sendActionsForControlEvents:UIControlEventTouchUpInside];
    };
    if (NSThread.isMainThread) fire();
    else dispatch_sync(dispatch_get_main_queue(), fire);
    return YES;
}

@end
