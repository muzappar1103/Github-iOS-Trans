//
//  GHTDiagnostics.m
//  GHTrans
//

#import "GHTDiagnostics.h"
#import "GHTFloatBall.h"
#import "GHTConfig.h"
#import "GHTHUD.h"
#import "GHTRuntime.h"
#import "GHTScanner.h"
#import "GHTSettingsWindow.h"
#import "GHTTranslator.h"
#import "GHTWebTranslator.h"
#import <WebKit/WebKit.h>

#if GHT_DIAGNOSTICS

static NSString * const kGHTDiagToggle = @"com.muzappar.ghtrans.toggle";
static NSString * const kGHTDiagSettings = @"com.muzappar.ghtrans.settings";
static NSString * const kGHTDiagDismiss = @"com.muzappar.ghtrans.dismiss";
static NSString * const kGHTDiagState = @"com.muzappar.ghtrans.state";
static NSString * const kGHTDiagDump = @"com.muzappar.ghtrans.dump";
static NSString * const kGHTDiagWebCheck = @"com.muzappar.ghtrans.webcheck";

static void GHTAppendToDiagLog(NSString *text) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ghtrans-diag.log"];
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) {
        [data writeToFile:path atomically:YES];
        return;
    }
    @try {
        [handle seekToEndOfFile];
        [handle writeData:data];
    } @catch (__unused NSException *exception) {
    } @finally {
        [handle closeFile];
    }
}

void GHTWriteDiagnosticState(NSString *event) {
    GHTTranslator *translator = [GHTTranslator shared];
    NSString *line = [NSString stringWithFormat:
                      @"%@ event=%@ active=%d pageTranslated=%d processing=%d settings=%d mock=%d\n",
                      [NSDate date],
                      event ?: @"?",
                      translator.active ? 1 : 0,
                      [translator isCurrentPageTranslated] ? 1 : 0,
                      translator.processing ? 1 : 0,
                      [GHTWindowManager isSettingsVisible] ? 1 : 0,
                      0];

    GHTAppendToDiagLog(line);
}
#else

// 正式构建：不写任何诊断文件，仅保留空实现供调用点链接。
void GHTWriteDiagnosticState(NSString * __unused event) {}

#endif

#if GHT_DIAGNOSTICS

static NSString *GHTTrimForDump(NSString *text, NSUInteger maxLength) {
    if (text.length <= maxLength) return text ?: @"";
    return [[text substringToIndex:maxLength] stringByAppendingString:@"…"];
}

static void GHTDumpViewTree(UIView *view, NSMutableString *out, NSInteger depth) {
    if (!view || depth > 30) return;
    NSString *className = NSStringFromClass(view.class);
    BOOL interesting = [className containsString:@"Label"] ||
                       [className containsString:@"Text"] ||
                       [className containsString:@"SwiftUI"] ||
                       [className containsString:@"Web"] ||
                       [className containsString:@"TextView"];
    if (interesting) {
        [out appendFormat:@"%*s%@ frame=%@ hidden=%d alpha=%.2f",
         (int)(depth * 2), "", className, NSStringFromCGRect(view.frame), view.hidden, view.alpha];
        if ([view isKindOfClass:WKWebView.class]) {
            WKWebView *webView = (WKWebView *)view;
            [out appendFormat:@" url=%@ contentSize=%@",
             webView.URL.absoluteString ?: @"?",
             NSStringFromCGSize(webView.scrollView.contentSize)];
        }
        if ([view isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)view;
            [out appendFormat:@" text=\"%@\" font=%@",
             GHTTrimForDump(label.text ?: label.attributedText.string, 100),
             label.font.fontName ?: @"?"];
        } else if ([view isKindOfClass:UITextView.class]) {
            UITextView *textView = (UITextView *)view;
            [out appendFormat:@" text=\"%@\" font=%@",
             GHTTrimForDump(textView.text, 100),
             textView.font.fontName ?: @"?"];
        }
        if ([view respondsToSelector:@selector(accessibilityLabel)]) {
            NSString *accessibility = view.accessibilityLabel;
            if (accessibility.length > 0) {
                [out appendFormat:@" ax=\"%@\"", GHTTrimForDump(accessibility, 100)];
            }
        }
        [out appendString:@"\n"];
    }
    for (UIView *subview in view.subviews) {
        GHTDumpViewTree(subview, out, depth + 1);
    }
}

static void GHTDumpPage(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"== dump %@ ==\n", [NSDate date]];
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if ([GHTWindowManager isPluginWindow:window]) continue;
        [out appendFormat:@"WINDOW %@ level=%.0f hidden=%d\n",
         NSStringFromClass(window.class), window.windowLevel, window.hidden];
        GHTDumpViewTree(window, out, 1);
    }

    NSArray<GHTTextItem *> *items = [GHTScanner scanWithScope:GHTConfig.shared.scope config:GHTConfig.shared];
    [out appendFormat:@"SCANNER items=%lu\n", (unsigned long)items.count];
    for (GHTTextItem *item in items) {
        [out appendFormat:@"ITEM text=\"%@\" font=%@ page=%@\n",
         GHTTrimForDump(item.plainText, 120),
         item.sourceFont.fontName ?: @"?",
         item.pageSignature ?: @""];
    }

    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ghtrans-dump.txt"];
    [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static void GHTDiagnosticCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFNotificationName name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    NSString *notification = (__bridge NSString *)name;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([notification isEqualToString:kGHTDiagToggle]) {
            BOOL triggered = [GHTFloatBall triggerTapProgrammatically];
            if (!triggered) {
                [[GHTTranslator shared] toggleCurrentPageTranslation];
            }
        } else if ([notification isEqualToString:kGHTDiagSettings]) {
            [GHTWindowManager presentSettings];
        } else if ([notification isEqualToString:kGHTDiagDismiss]) {
            [GHTWindowManager dismissSettings];
        } else if ([notification isEqualToString:kGHTDiagDump]) {
            GHTDumpPage();
        } else if ([notification isEqualToString:kGHTDiagWebCheck]) {
            [[GHTWebTranslator shared] runCollectionDiagnostics:^(NSString *summary) {
                GHTAppendToDiagLog(summary);
            }];
        }
        GHTWriteDiagnosticState(notification);
    });
}

#endif

void GHTInstallDiagnostics(void) {
    GHTWriteDiagnosticState(@"launch");

#if GHT_DIAGNOSTICS
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    NSArray<NSString *> *names = @[kGHTDiagToggle, kGHTDiagSettings, kGHTDiagDismiss, kGHTDiagState, kGHTDiagDump, kGHTDiagWebCheck];
    for (NSString *name in names) {
        CFNotificationCenterAddObserver(center,
                                        NULL,
                                        GHTDiagnosticCallback,
                                        (__bridge CFStringRef)name,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
#endif
}
