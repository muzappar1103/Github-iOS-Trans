//
//  GHTSettingsWindow.m
//  GHTrans
//

#import "GHTSettingsWindow.h"
#import "GHTSettingsViewController.h"
#import "GHTFloatBall.h"

static const NSInteger kGHTSettingsWindowTag = 0x47485754; // 'GHWT'
static GHTSettingsWindow *sSettingsWindow = nil;

@implementation GHTSettingsWindow

- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeVisibleWithoutUserInteraction { return YES; }

@end

@implementation GHTWindowManager

+ (UIWindow *)hostWindow {
    UIWindow *keyWindow = nil;
    UIWindow *firstWindow = nil;

    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if (![candidate isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)candidate;
        if (windowScene.activationState != UISceneActivationStateForegroundActive &&
            windowScene.activationState != UISceneActivationStateForegroundInactive) {
            continue;
        }
        for (UIWindow *window in windowScene.windows) {
            if ([self isPluginWindow:window]) continue;
            if (!firstWindow) {
                firstWindow = window;
            }
            if (window.isKeyWindow) {
                keyWindow = window;
                break;
            }
        }
        if (keyWindow) break;
    }

    if (!keyWindow && !firstWindow) {
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            if ([self isPluginWindow:window]) continue;
            if (window.windowLevel > UIWindowLevelNormal + 1) continue;
            firstWindow = window;
            if (window.isKeyWindow) {
                keyWindow = window;
                break;
            }
        }
    }

    return keyWindow ?: firstWindow;
}

+ (UIWindow *)activeOverlayWindow {
    if (sSettingsWindow && !sSettingsWindow.hidden) return sSettingsWindow;
    return nil;
}

+ (void)presentSettings {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self presentSettings]; });
        return;
    }

    if (sSettingsWindow) {
        sSettingsWindow.hidden = NO;
        [sSettingsWindow makeKeyAndVisible];
        return;
    }

    UIWindow *host = [self hostWindow];
    if (!host) return;

    GHTSettingsWindow *window = nil;
    if (host.windowScene) {
        window = [[GHTSettingsWindow alloc] initWithWindowScene:host.windowScene];
    } else {
        window = [[GHTSettingsWindow alloc] initWithFrame:host.bounds];
    }
    window.frame = host.bounds;
    window.windowLevel = UIWindowLevelAlert + 5.0;
    window.backgroundColor = UIColor.clearColor;
    window.tag = kGHTSettingsWindowTag;
    window.rootViewController = [[GHTSettingsViewController alloc] init];
    window.hidden = NO;
    [window makeKeyAndVisible];

    sSettingsWindow = window;
}

+ (void)presentSettingsWithMorphFromBallFrame:(CGRect)ballFrame ballColor:(UIColor *)color {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self presentSettingsWithMorphFromBallFrame:ballFrame ballColor:color]; });
        return;
    }

    // 若已有设置面板，直接显示（不重复 morph）
    if (sSettingsWindow) {
        sSettingsWindow.hidden = NO;
        [sSettingsWindow makeKeyAndVisible];
        return;
    }

    UIWindow *host = [self hostWindow];
    if (!host) return;

    GHTSettingsWindow *window = nil;
    if (host.windowScene) {
        window = [[GHTSettingsWindow alloc] initWithWindowScene:host.windowScene];
    } else {
        window = [[GHTSettingsWindow alloc] initWithFrame:host.bounds];
    }
    window.frame = host.bounds;
    window.windowLevel = UIWindowLevelAlert + 5.0;
    window.backgroundColor = UIColor.clearColor;
    window.tag = kGHTSettingsWindowTag;

    GHTSettingsViewController *vc = [[GHTSettingsViewController alloc] init];
    // 把宿主 window 坐标系的球 frame 转换到设置 window 坐标系（两者同尺寸同原点，一般等价）
    CGRect frameInSettings = [host convertRect:ballFrame toWindow:window];
    [vc prepareForMorphEnterFromBallFrame:frameInSettings ballColor:color];
    window.rootViewController = vc;
    window.hidden = NO;
    [window makeKeyAndVisible];

    sSettingsWindow = window;
}

+ (void)dismissSettings {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self dismissSettings]; });
        return;
    }
    if (!sSettingsWindow) return;

    UIWindow *closing = sSettingsWindow;
    sSettingsWindow = nil;
    closing.hidden = YES;
    closing.rootViewController = nil;

    UIWindow *host = [self hostWindow];
    [host makeKeyWindow];
}

+ (BOOL)isSettingsVisible {
    return sSettingsWindow != nil && !sSettingsWindow.hidden;
}

+ (BOOL)isPluginWindow:(UIWindow *)window {
    if (!window) return NO;
    if ([window isKindOfClass:GHTSettingsWindow.class]) return YES;
    if (window.tag == kGHTSettingsWindowTag) return YES;
    if (window.tag == GHTFloatWindowTag) return YES;

    NSString *rootClass = NSStringFromClass(window.rootViewController.class);
    if ([rootClass containsString:@"GHTSettings"]) return YES;
    NSString *windowClass = NSStringFromClass(window.class);
    if ([windowClass isEqualToString:@"GHTFloatWindow"]) return YES;
    return NO;
}

@end
