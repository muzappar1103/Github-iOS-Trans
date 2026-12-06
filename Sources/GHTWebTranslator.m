//
//  GHTWebTranslator.m
//  GHTrans
//

#import "GHTWebTranslator.h"
#import "GHTCache.h"
#import "GHTConfig.h"
#import "GHTDeepSeekClient.h"
#import "GHTLanguage.h"
#import "GHTLog.h"
#import "GHTSettingsWindow.h"
#import <WebKit/WebKit.h>

static NSString * const kGHTCollectJS =
@"(function(){"
@"try{"
@"if(!document.body)return '[]';"
@"window.__ghtNodes=window.__ghtNodes||{};window.__ghtOriginal=window.__ghtOriginal||{};window.__ghtSeq=window.__ghtSeq||0;"
@"var skip={SCRIPT:1,STYLE:1,NOSCRIPT:1,CODE:1,PRE:1,KBD:1,SAMP:1,TEXTAREA:1,INPUT:1,SELECT:1,OPTION:1,SVG:1};"
@"var out=[],i=0;"
@"var walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT,null,false);"
@"var n;"
@"while((n=walker.nextNode())){"
@"var p=n.parentElement;if(!p||skip[p.tagName]||p.isContentEditable)continue;"
@"if(!p.getClientRects||p.getClientRects().length===0)continue;"
@"var raw=n.nodeValue||'';var t=raw.trim();"
@"if(t.length<2)continue;"
@"if(!/[A-Za-z]/.test(t))continue;"
@"if(/[\\u3400-\\u9FFF]/.test(t))continue;"
@"if(/^https?:\\/\\//i.test(t)||/^www\\./i.test(t))continue;"
@"if(/^[\\w.-]+\\.[A-Za-z]{2,}(\\/\\S*)?$/.test(t))continue;"
@"if(/^v?\\d+(\\.\\d+)+/.test(t))continue;"
@"if(/^[\\w.-]+\\.(png|jpe?g|gif|svg|json|ya?ml|toml|md|sh|py|js|ts|swift|m|h|zip|tar|gz|dmg|exe|apk|ipa|txt|lock|plist|xml|html?)$/i.test(t))continue;"
@"var k='w'+(window.__ghtSeq++);window.__ghtNodes[k]=n;window.__ghtOriginal[k]=raw;"
@"out.push({key:k,text:t});"
@"i++;"
@"}"
@"return JSON.stringify(out);"
@"}catch(e){return '[]';}"
@"})()";

static NSString * const kGHTApplyJSFormat =
@"(function(map){"
@"var nodes=window.__ghtNodes||{},n=0;"
@"for(var k in map){var node=nodes[k];if(!node)continue;"
@"var raw=node.nodeValue||'';"
@"var lead=(raw.match(/^\\s*/)||[''])[0];"
@"var trail=(raw.match(/\\s*$/)||[''])[0];"
@"node.nodeValue=lead+map[k]+trail;n++;"
@"}"
@"return n;"
@"})(%@)";

static NSString * const kGHTRestoreJS =
@"(function(){"
@"var nodes=window.__ghtNodes||{},originals=window.__ghtOriginal||{};"
@"for(var k in originals){if(nodes[k])nodes[k].nodeValue=originals[k];}"
@"window.__ghtNodes={};window.__ghtOriginal={};"
@"return true;"
@"})()";

@interface GHTWebTranslator ()
@property (nonatomic, strong) NSMutableSet<NSString *> *translatedPages;
@property (nonatomic, strong) NSMutableSet<NSString *> *pagesInFlight;
@end

@implementation GHTWebTranslator

+ (instancetype)shared {
    static GHTWebTranslator *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _translatedPages = [NSMutableSet set];
        _pagesInFlight = [NSMutableSet set];
    }
    return self;
}

#pragma mark - Web views

- (NSArray<WKWebView *> *)webViews {
    NSMutableArray<WKWebView *> *webViews = [NSMutableArray array];
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.hidden || window.alpha < 0.01) continue;
        if ([GHTWindowManager isPluginWindow:window]) continue;
        if (window.windowLevel > UIWindowLevelNormal + 1) continue;
        [self collectWebViewsIn:window into:webViews];
    }
    return webViews;
}

- (void)collectWebViewsIn:(UIView *)view into:(NSMutableArray<WKWebView *> *)webViews {
    if (!view || view.hidden || view.alpha < 0.01) return;
    if ([view isKindOfClass:WKWebView.class]) {
        WKWebView *webView = (WKWebView *)view;
        if (webView.bounds.size.width < 1 || webView.bounds.size.height < 1) return;
        NSString *host = webView.URL.host.lowercaseString ?: @"";
        BOOL isGitHub = [host containsString:@"github"] || [webView.URL.absoluteString containsString:@"github.localhost"];
        if (isGitHub) [webViews addObject:webView];
        return;
    }
    for (UIView *subview in view.subviews) {
        [self collectWebViewsIn:subview into:webViews];
    }
}

- (BOOL)hasTranslatableWebContent {
    return [self webViews].count > 0;
}

- (BOOL)isTranslatedForPage:(NSString *)pageSignature {
    return pageSignature.length > 0 && [self.translatedPages containsObject:pageSignature];
}

- (BOOL)hasAnyTranslatedPages {
    return self.translatedPages.count > 0;
}

#pragma mark - Translate

- (void)translatePage:(NSString *)pageSignature
               config:(GHTConfig *)config
           completion:(void (^)(NSUInteger, NSError *))completion {
    if (!completion) return;

    NSArray<WKWebView *> *webViews = [self webViews];
    if (webViews.count == 0 || pageSignature.length == 0) {
        completion(0, nil);
        return;
    }
    if ([self.pagesInFlight containsObject:pageSignature]) {
        completion(0, nil);
        return;
    }
    [self.pagesInFlight addObject:pageSignature];

    [self collectWithRetries:webViews
                       index:0
                   collected:[NSMutableArray array]
                    attempts:2
                      config:config
                  completion:^(NSArray<NSDictionary *> *collected) {
        [self translateCollected:collected
                            page:pageSignature
                          config:config
                      completion:completion];
    }];
}

// 正文 WebView 内容异步加载，刚进入页面立即点击时 body 可能还没有文本；
// 采集为空时延迟重试，最多 attempts 次。
- (void)collectWithRetries:(NSArray<WKWebView *> *)views
                     index:(NSUInteger)index
                 collected:(NSMutableArray<NSDictionary *> *)collected
                  attempts:(NSInteger)attempts
                    config:(GHTConfig *)config
                completion:(void (^)(NSArray<NSDictionary *> *))completion {
    if (index >= views.count) {
        if (collected.count > 0 || attempts <= 0) {
            completion(collected.copy);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if ([self webViews].count == 0) {
                completion(collected.copy);
                return;
            }
            [self collectWithRetries:[self webViews]
                               index:0
                           collected:collected
                            attempts:attempts - 1
                              config:config
                          completion:completion];
        });
        return;
    }

    WKWebView *webView = views[index];
    [webView evaluateJavaScript:kGHTCollectJS completionHandler:^(id result, NSError *error) {
        NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
        if ([result isKindOfClass:NSString.class]) {
            NSData *data = [(NSString *)result dataUsingEncoding:NSUTF8StringEncoding];
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            if ([json isKindOfClass:NSArray.class]) {
                for (id entry in json) {
                    if ([entry isKindOfClass:NSDictionary.class]) [items addObject:entry];
                }
            }
        }
        if (items.count > 0) {
            [collected addObject:@{@"view": webView, @"items": items}];
        }
        [self collectWithRetries:views index:index + 1 collected:collected attempts:attempts config:config completion:completion];
    }];
}

- (void)translateCollected:(NSArray<NSDictionary *> *)collected
                      page:(NSString *)pageSignature
                    config:(GHTConfig *)config
                completion:(void (^)(NSUInteger, NSError *))completion {
    if (collected.count == 0) {
        [self.pagesInFlight removeObject:pageSignature];
        completion(0, nil);
        return;
    }

    NSMutableDictionary<NSString *, NSString *> *known = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *pending = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    for (NSDictionary *group in collected) {
        for (NSDictionary *entry in group[@"items"]) {
            NSString *text = entry[@"text"];
            if (![text isKindOfClass:NSString.class] || text.length == 0) continue;

            NSString *cached = nil;
            if (config.cacheEnabled) {
                NSString *cacheKey = [GHTLanguage cacheKeyForText:text config:config];
                cached = [[GHTCache shared] translationForKey:cacheKey];
            }
            if (cached.length > 0) {
                known[text] = cached;
            } else if (![seen containsObject:text]) {
                [seen addObject:text];
                [pending addObject:text];
            }
        }
    }

    void (^finish)(NSError *) = ^(NSError *error) {
        NSUInteger applied = [self applyKnown:known toCollected:collected];
        [self.pagesInFlight removeObject:pageSignature];
        if (applied > 0) [self.translatedPages addObject:pageSignature];
        if (completion) completion(applied, error);
    };

    if (pending.count == 0) {
        finish(nil);
        return;
    }

    GHTDeepSeekClient *client = [[GHTDeepSeekClient alloc] initWithConfig:config];
    [client translateTexts:pending progress:nil completion:^(NSDictionary<NSString *,NSString *> *translations, NSError *error) {
        for (NSString *source in translations) {
            NSString *translation = translations[source];
            if (translation.length == 0) continue;
            known[source] = translation;
            if (config.cacheEnabled) {
                NSString *cacheKey = [GHTLanguage cacheKeyForText:source config:config];
                [[GHTCache shared] setTranslation:translation forKey:cacheKey];
            }
        }
        GHTLogInfo("web translation: %lu pending, %lu returned",
                   (unsigned long)pending.count, (unsigned long)translations.count);
        finish(error);
    }];
}

- (NSUInteger)applyKnown:(NSDictionary<NSString *, NSString *> *)known
            toCollected:(NSArray<NSDictionary *> *)collected {
    NSUInteger applied = 0;
    for (NSDictionary *group in collected) {
        WKWebView *webView = group[@"view"];
        NSArray<NSDictionary *> *items = group[@"items"];
        if (![webView isKindOfClass:WKWebView.class] || items.count == 0) continue;

        NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
        for (NSDictionary *entry in items) {
            NSString *key = entry[@"key"];
            NSString *text = entry[@"text"];
            NSString *translation = known[text];
            if (key.length > 0 && translation.length > 0) map[key] = translation;
        }
        if (map.count == 0) continue;

        NSData *data = [NSJSONSerialization dataWithJSONObject:map options:0 error:NULL];
        if (!data) continue;
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!json) continue;
        json = [json stringByReplacingOccurrencesOfString:@"\u2028" withString:@"\\u2028"];
        json = [json stringByReplacingOccurrencesOfString:@"\u2029" withString:@"\\u2029"];

        NSString *script = [NSString stringWithFormat:kGHTApplyJSFormat, json];
        [webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
            if (error) GHTLogError("web apply failed: %ld", (long)error.code);
        }];
        applied += map.count;
    }
    return applied;
}

#pragma mark - Collection diagnostics

// 诊断：对每个可见 WebView 实际执行采集 JS，报告节点数、样本与缓存命中情况。
- (void)runCollectionDiagnostics:(void (^)(NSString *summary))completion {
    [self runCollectionDiagnosticsAt:0
                              views:[self webViews]
                            samples:[NSMutableArray array]
                               into:[NSMutableString string]
                         completion:completion];
}

- (void)runCollectionDiagnosticsAt:(NSUInteger)index
                             views:(NSArray<WKWebView *> *)views
                           samples:(NSMutableArray<NSString *> *)samples
                              into:(NSMutableString *)out
                        completion:(void (^)(NSString *summary))completion {
    GHTConfig *config = GHTConfig.shared;
    if (out.length == 0) {
        [out appendFormat:@"webcheck cache=%d key=%@ model=%@\n",
         config.cacheEnabled ? 1 : 0,
         config.apiKey.length > 0 ? @"present" : @"none",
         config.model ?: @"?"];
        [out appendFormat:@"webcheck webviews=%lu\n", (unsigned long)views.count];
    }

    if (index >= views.count) {
        // 缓存污染探测：用首个样本查缓存，检查是否命中 mock 时代的【译】条目
        if (samples.count > 0 && config.cacheEnabled) {
            NSString *sample = samples[0];
            NSString *key = [GHTLanguage cacheKeyForText:sample config:config];
            NSString *cached = [[GHTCache shared] translationForKey:key];
            [out appendFormat:@"webcheck cache-probe text=\"%@\" hit=%d value=\"%@\"\n",
             sample, cached.length > 0 ? 1 : 0, cached ?: @""];
        }
        completion(out);
        return;
    }

    WKWebView *webView = views[index];
    [webView evaluateJavaScript:kGHTCollectJS completionHandler:^(id result, NSError *error) {
        NSString *label = [NSString stringWithFormat:@"webcheck webview#%lu url=%@",
                           (unsigned long)index, webView.URL.absoluteString ?: @"(nil)"];
        if (error) {
            [out appendFormat:@"%@ js_error=%@\n", label, error.localizedDescription];
        } else if ([result isKindOfClass:NSString.class]) {
            NSData *data = [(NSString *)result dataUsingEncoding:NSUTF8StringEncoding];
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            if ([json isKindOfClass:NSArray.class]) {
                [out appendFormat:@"%@ nodes=%lu\n", label, (unsigned long)((NSArray *)json).count];
                for (NSUInteger i = 0; i < ((NSArray *)json).count && i < 3; i++) {
                    NSString *text = json[i][@"text"] ?: @"";
                    [out appendFormat:@"  sample: %@\n", text];
                    if (samples.count < 3) [samples addObject:text];
                }
            } else {
                [out appendFormat:@"%@ bad_json\n", label];
            }
        } else {
            [out appendFormat:@"%@ nil_result\n", label];
        }
        [self runCollectionDiagnosticsAt:index + 1 views:views samples:samples into:out completion:completion];
    }];
}

#pragma mark - Restore

- (void)restorePage:(NSString *)pageSignature {
    if (pageSignature.length == 0) return;
    for (WKWebView *webView in [self webViews]) {
        [webView evaluateJavaScript:kGHTRestoreJS completionHandler:nil];
    }
    [self.translatedPages removeObject:pageSignature];
    [self.pagesInFlight removeObject:pageSignature];
}

- (void)restoreAll {
    for (WKWebView *webView in [self webViews]) {
        [webView evaluateJavaScript:kGHTRestoreJS completionHandler:nil];
    }
    [self.translatedPages removeAllObjects];
    [self.pagesInFlight removeAllObjects];
}

@end
