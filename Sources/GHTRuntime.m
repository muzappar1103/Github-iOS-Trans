//
//  GHTRuntime.m
//  GHTrans
//

#import "GHTRuntime.h"
#import "GHTFloatBall.h"
#import "GHTCache.h"
#import "GHTConfig.h"
#import "GHTDiagnostics.h"
#import "GHTLog.h"
#import "GHTTranslator.h"
#import <objc/runtime.h>

NSString * const GHTVersionString = @"1.1.0";
NSString * const GHTTargetBundleID = @"com.github.stormbreaker.prod";

static BOOL GHTIsTargetApplication(void) {
    static BOOL isTarget = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        isTarget = [bundleID isEqualToString:GHTTargetBundleID];
    });
    return isTarget;
}

static _Thread_local NSInteger sApplyDepth = 0;

void GHTBeginApply(void) {
    sApplyDepth++;
}

void GHTEndApply(void) {
    sApplyDepth = MAX(0, sApplyDepth - 1);
}

BOOL GHTIsApplying(void) {
    return sApplyDepth > 0;
}

static IMP gOriginalSetText = NULL;
static IMP gOriginalSetAttributedText = NULL;
static IMP gOriginalTextViewSetText = NULL;
static IMP gOriginalTextViewSetAttributedText = NULL;

static void GHTLabelSetText(UILabel *self, SEL _cmd, NSString *text) {
    if (!NSThread.isMainThread) {
        ((void (*)(id, SEL, NSString *))gOriginalSetText)(self, _cmd, text);
        return;
    }

    if (!GHTIsApplying() && text.length > 0) {
        NSString *translated = [[GHTTranslator shared] translatedPlainTextForSource:text];
        if (translated.length > 0) {
            GHTBeginApply();
            ((void (*)(id, SEL, NSString *))gOriginalSetText)(self, _cmd, translated);
            GHTEndApply();
            return;
        }
    }

    ((void (*)(id, SEL, NSString *))gOriginalSetText)(self, _cmd, text);

    if (!GHTIsApplying() && text.length > 0) {
        [[GHTTranslator shared] observeLabel:self plainText:text];
        [[GHTTranslator shared] maybeAutoTranslate];
    }
}

static void GHTLabelSetAttributedText(UILabel *self, SEL _cmd, NSAttributedString *attributedText) {
    if (!NSThread.isMainThread) {
        ((void (*)(id, SEL, NSAttributedString *))gOriginalSetAttributedText)(self, _cmd, attributedText);
        return;
    }

    if (!GHTIsApplying() && attributedText.length > 0) {
        NSAttributedString *translated = [[GHTTranslator shared] translatedAttributedForSource:attributedText.string];
        if (translated.length > 0) {
            GHTBeginApply();
            ((void (*)(id, SEL, NSAttributedString *))gOriginalSetAttributedText)(self, _cmd, translated);
            GHTEndApply();
            return;
        }
    }

    ((void (*)(id, SEL, NSAttributedString *))gOriginalSetAttributedText)(self, _cmd, attributedText);

    if (!GHTIsApplying() && attributedText.length > 0) {
        [[GHTTranslator shared] observeLabel:self plainText:attributedText.string];
        [[GHTTranslator shared] maybeAutoTranslate];
    }
}

static void GHTTextViewSetText(UITextView *self, SEL _cmd, NSString *text) {
    if (!NSThread.isMainThread || self.isEditable) {
        ((void (*)(id, SEL, NSString *))gOriginalTextViewSetText)(self, _cmd, text);
        return;
    }

    if (!GHTIsApplying() && text.length > 0) {
        NSString *translated = [[GHTTranslator shared] translatedPlainTextForSource:text];
        if (translated.length > 0) {
            GHTBeginApply();
            ((void (*)(id, SEL, NSString *))gOriginalTextViewSetText)(self, _cmd, translated);
            GHTEndApply();
            return;
        }
    }

    ((void (*)(id, SEL, NSString *))gOriginalTextViewSetText)(self, _cmd, text);

    if (!GHTIsApplying() && text.length > 0) {
        [[GHTTranslator shared] observeTextView:self plainText:text];
        [[GHTTranslator shared] maybeAutoTranslate];
    }
}

static void GHTTextViewSetAttributedText(UITextView *self, SEL _cmd, NSAttributedString *attributedText) {
    if (!NSThread.isMainThread || self.isEditable) {
        ((void (*)(id, SEL, NSAttributedString *))gOriginalTextViewSetAttributedText)(self, _cmd, attributedText);
        return;
    }

    if (!GHTIsApplying() && attributedText.length > 0) {
        NSAttributedString *translated = [[GHTTranslator shared] translatedAttributedForSource:attributedText.string];
        if (translated.length > 0) {
            GHTBeginApply();
            ((void (*)(id, SEL, NSAttributedString *))gOriginalTextViewSetAttributedText)(self, _cmd, translated);
            GHTEndApply();
            return;
        }
    }

    ((void (*)(id, SEL, NSAttributedString *))gOriginalTextViewSetAttributedText)(self, _cmd, attributedText);

    if (!GHTIsApplying() && attributedText.length > 0) {
        [[GHTTranslator shared] observeTextView:self plainText:attributedText.string];
        [[GHTTranslator shared] maybeAutoTranslate];
    }
}

static void GHTInstallHooks(void) {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;

    Class labelClass = NSClassFromString(@"UILabel");
    if (labelClass) {
        Method setText = class_getInstanceMethod(labelClass, @selector(setText:));
        if (setText) {
            gOriginalSetText = method_setImplementation(setText, (IMP)GHTLabelSetText);
        }
        Method setAttributed = class_getInstanceMethod(labelClass, @selector(setAttributedText:));
        if (setAttributed) {
            gOriginalSetAttributedText = method_setImplementation(setAttributed, (IMP)GHTLabelSetAttributedText);
        }
    }

    Class textViewClass = NSClassFromString(@"UITextView");
    if (textViewClass) {
        Method setText = class_getInstanceMethod(textViewClass, @selector(setText:));
        if (setText) {
            gOriginalTextViewSetText = method_setImplementation(setText, (IMP)GHTTextViewSetText);
        }
        Method setAttributed = class_getInstanceMethod(textViewClass, @selector(setAttributedText:));
        if (setAttributed) {
            gOriginalTextViewSetAttributedText = method_setImplementation(setAttributed, (IMP)GHTTextViewSetAttributedText);
        }
    }
}

__attribute__((constructor))
static void GHTInitialize(void) {
    @autoreleasepool {
        // 双重保险：即使过滤器 plist 被误配，也不在其他进程中安装任何钩子。
        if (!GHTIsTargetApplication()) return;

        [[GHTConfig shared] reload];
        GHTInstallHooks();
        GHTInstallDiagnostics();
        GHTLogInfo("hooks installed in %{public}@", GHTTargetBundleID);

        // 悬浮球：启动 + 激活时尝试安装；scene 未就绪时内部自动重试。
        [GHTFloatBall installIfNeeded];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            [GHTFloatBall installIfNeeded];
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            [GHTFloatBall installIfNeeded];
        }];

        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            [[GHTCache shared] flush];
        }];

        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            [[GHTCache shared] flush];
        }];
    }
}
