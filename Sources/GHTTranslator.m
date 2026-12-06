//
//  GHTTranslator.m
//  GHTrans
//

#import "GHTTranslator.h"
#import "GHTFloatBall.h"
#import "GHTCache.h"
#import "GHTConfig.h"
#import "GHTDeepSeekClient.h"
#import "GHTDiagnostics.h"
#import "GHTHUD.h"
#import "GHTLanguage.h"
#import "GHTLog.h"
#import "GHTRegistry.h"
#import "GHTRichText.h"
#import "GHTRuntime.h"
#import "GHTScanner.h"
#import "GHTSettingsWindow.h"
#import "GHTWebTranslator.h"

@interface GHTTranslator ()
@property (nonatomic, assign, readwrite) BOOL active;
@property (nonatomic, assign, readwrite) BOOL processing;

@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *translations;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSAttributedString *> *appliedAttrByPlain;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *appliedTextByPlain;

@property (nonatomic, strong) NSMutableArray<GHTTextItem *> *pendingItems;
@property (nonatomic, strong) NSMutableSet<NSString *> *pendingKeys;
@property (nonatomic, strong) NSMutableSet<NSString *> *translatedPages;
@property (nonatomic, strong) NSMutableSet<NSString *> *suppressedPages;
@property (nonatomic, copy, nullable) NSString *sessionPageSignature;
@property (nonatomic, strong, nullable) NSTimer *flushTimer;
@property (nonatomic, strong, nullable) GHTDeepSeekClient *client;
@property (nonatomic, assign) NSInteger generation;
@end

@implementation GHTTranslator

+ (instancetype)shared {
    static GHTTranslator *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _translations = [NSMutableDictionary dictionary];
        _appliedAttrByPlain = [NSMutableDictionary dictionary];
        _appliedTextByPlain = [NSMutableDictionary dictionary];
        _pendingItems = [NSMutableArray array];
        _pendingKeys = [NSMutableSet set];
        _translatedPages = [NSMutableSet set];
        _suppressedPages = [NSMutableSet set];
    }
    return self;
}

#pragma mark - Hook fast path

- (NSString *)translatedPlainTextForSource:(NSString *)text {
    if (!self.active || text.length == 0) return nil;
    if (!GHTConfig.shared.enabled) return nil;
    return self.appliedTextByPlain[[self fastPathKeyForPage:[GHTScanner cachedPageSignature] text:text]];
}

- (NSAttributedString *)translatedAttributedForSource:(NSString *)text {
    if (!self.active || text.length == 0) return nil;
    if (!GHTConfig.shared.enabled) return nil;
    return self.appliedAttrByPlain[[self fastPathKeyForPage:[GHTScanner cachedPageSignature] text:text]];
}

- (NSString *)fastPathKeyForPage:(NSString *)page text:(NSString *)text {
    if (text.length == 0) return nil;
    return [NSString stringWithFormat:@"%@\x1f%@", page ?: @"", text];
}

#pragma mark - Entry points

- (void)translateCurrentPage {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self translateCurrentPage]; });
        return;
    }

    GHTConfig *config = GHTConfig.shared;
    if (!config.enabled) {
        [GHTHUD toast:@"翻译已在设置中关闭，长按图标可打开设置"];
        return;
    }

    if (self.processing) {
        [GHTHUD toast:@"正在翻译，请稍候"];
        return;
    }

    NSString *signature = [GHTScanner pageSignature];
    if ([config isPageIgnored:signature]) {
        [GHTHUD toast:@"当前页面在忽略列表中"];
        return;
    }

    if (signature.length > 0) {
        [self.suppressedPages removeObject:signature];
    }

    if (config.apiKey.length == 0) {
        // 首次使用：提示长按图标进入设置配置 Key 与模型，不自动弹窗打断。
        [GHTHUD toast:@"首次使用：长按翻译图标打开设置，配置 DeepSeek API Key 与模型"];
        return;
    }

    NSArray<GHTTextItem *> *scanned = [GHTScanner scanWithScope:config.scope config:config];
    BOOL hasWebContent = [[GHTWebTranslator shared] hasTranslatableWebContent];
    if (scanned.count == 0 && !hasWebContent) {
        [GHTHUD toast:self.active ? @"本页没有新的英文内容" : @"未找到可翻译的英文内容"];
        return;
    }

    self.active = YES;
    if (signature.length > 0) {
        [self.translatedPages addObject:signature];
        self.sessionPageSignature = signature;
    }

    BOOL webOnly = (scanned.count == 0);
    if (hasWebContent) {
        if (webOnly) [GHTHUD showProgress:@"正在翻译网页正文…"];
        __weak typeof(self) weakSelf = self;
        [[GHTWebTranslator shared] translatePage:signature config:config completion:^(NSUInteger count, NSError *error) {
            if (count > 0) {
                [GHTFloatBall refreshState];
                GHTWriteDiagnosticState(@"web-translate-complete");
            } else if (webOnly) {
                // 翻译失败时取消“已翻译”标记，保证下一次单击仍走翻译而不是恢复。
                [weakSelf.translatedPages removeObject:signature];
                [GHTFloatBall refreshState];
            }
            if (!webOnly) return;
            [GHTHUD hide];
            if (error) {
                [GHTHUD toast:[NSString stringWithFormat:@"网页正文翻译失败：%@", error.localizedDescription]];
            } else if (count > 0) {
                [GHTHUD toast:[NSString stringWithFormat:@"网页正文已翻译：%lu 段", (unsigned long)count]];
            } else {
                [GHTHUD toast:@"网页正文没有可翻译的英文"];
            }
        }];
    }

    if (scanned.count == 0) return;

    NSMutableArray<GHTTextItem *> *pending = [NSMutableArray array];
    NSMutableSet<NSString *> *pendingKeys = [NSMutableSet set];
    NSUInteger cacheHits = 0;

    for (GHTTextItem *item in scanned) {
        GHTTextItem *adopted = [[GHTRegistry shared] adoptItem:item];
        NSString *translation = [self translationForApiText:adopted.apiText allowDisk:YES];
        if (translation.length > 0) {
            [self applyTranslation:translation toItem:adopted];
            cacheHits++;
        } else if (![pendingKeys containsObject:adopted.apiText]) {
            [pendingKeys addObject:adopted.apiText];
            [pending addObject:adopted];
        }
    }

    if (pending.count == 0) {
        [GHTFloatBall refreshState];
        [GHTHUD toast:[NSString stringWithFormat:@"已应用 %lu 条缓存译文", (unsigned long)cacheHits]];
        return;
    }

    [self translateItems:pending cacheHits:cacheHits silent:NO];
}

#pragma mark - Toggle / page state

- (void)toggleCurrentPageTranslation {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self toggleCurrentPageTranslation]; });
        return;
    }

    if (self.processing) {
        [GHTHUD toast:@"正在翻译，请稍候"];
        return;
    }

    if ([self isCurrentPageTranslated]) {
        [self restoreCurrentPage];
    } else {
        [self translateCurrentPage];
    }
}

- (BOOL)isCurrentPageTranslated {
    if (!self.active) return NO;

    NSString *signature = [GHTScanner pageSignature];
    if (signature.length == 0) return NO;
    if ([self.suppressedPages containsObject:signature]) return NO;
    if ([[GHTWebTranslator shared] isTranslatedForPage:signature]) return YES;
    if (![self.translatedPages containsObject:signature]) return NO;

    for (GHTTextItem *item in [[GHTRegistry shared] items]) {
        if (item.translated && [item.pageSignature isEqualToString:signature]) return YES;
    }
    return NO;
}

- (BOOL)isPageSuppressed:(NSString *)signature {
    return signature.length > 0 && [self.suppressedPages containsObject:signature];
}

- (void)restoreCurrentPage {
    if (self.processing) {
        [GHTHUD toast:@"正在翻译，请稍候"];
        return;
    }

    NSString *signature = [GHTScanner pageSignature];
    if (signature.length == 0) {
        [self restore];
        return;
    }

    BOOL webWasTranslated = [[GHTWebTranslator shared] isTranslatedForPage:signature];
    [[GHTWebTranslator shared] restorePage:signature];

    NSArray<GHTTextItem *> *restored = [[GHTRegistry shared] restoreItemsForPage:signature];

    for (GHTTextItem *item in restored) {
        if (item.plainText.length > 0) {
            BOOL sharedByOtherPage = NO;
            for (GHTTextItem *other in [[GHTRegistry shared] items]) {
                if (other.translated && [other.plainText isEqualToString:item.plainText]) {
                    sharedByOtherPage = YES;
                    break;
                }
            }
            if (!sharedByOtherPage) {
                NSString *key = [self fastPathKeyForPage:item.pageSignature text:item.plainText];
                if (key) {
                    [self.appliedTextByPlain removeObjectForKey:key];
                    [self.appliedAttrByPlain removeObjectForKey:key];
                }
            }
        }
    }

    // 移除该页尚未完成的增量任务
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
    [self.pendingItems enumerateObjectsUsingBlock:^(GHTTextItem *item, NSUInteger idx, BOOL *stop) {
        if ([item.pageSignature isEqualToString:signature]) [indexes addIndex:idx];
    }];
    [self.pendingItems removeObjectsAtIndexes:indexes];
    [self.pendingKeys removeAllObjects];
    for (GHTTextItem *item in self.pendingItems) {
        if (item.apiText.length > 0) [self.pendingKeys addObject:item.apiText];
    }

    [self.translatedPages removeObject:signature];
    [self.suppressedPages addObject:signature];

    if (self.translatedPages.count == 0 && ![[GHTWebTranslator shared] hasAnyTranslatedPages]) {
        self.active = NO;
        [self.flushTimer invalidate];
        self.flushTimer = nil;
        [self.translations removeAllObjects];
        [self.appliedTextByPlain removeAllObjects];
        [self.appliedAttrByPlain removeAllObjects];
    }

    [GHTHUD toast:webWasTranslated ? @"已恢复网页正文英文" : @"已恢复英文原文"];
    [GHTFloatBall refreshState];
    GHTWriteDiagnosticState(@"restore-page");
}

- (void)observeLabel:(UILabel *)label plainText:(NSString *)text {
    [self observeView:label plainText:text isTextView:NO];
}

- (void)observeTextView:(UITextView *)textView plainText:(NSString *)text {
    [self observeView:textView plainText:text isTextView:YES];
}

- (void)observeView:(UIView *)view plainText:(NSString *)text isTextView:(BOOL)isTextView {
    if (!NSThread.isMainThread) return;
    if (text.length == 0) return;
    if (GHTIsApplying()) return;
    if (view.tag == 0x47484F56) return; // 插件浮层，不参与翻译

    GHTConfig *config = GHTConfig.shared;
    if (!config.enabled) return;
    if (view.window && [GHTWindowManager isPluginWindow:view.window]) return;

    // 实时模式：active 自动置 YES，无需先点翻译按钮；手动模式仍要求已开启过翻译会话。
    if (config.autoTranslateOnNavigate) {
        self.active = YES;
    } else if (!self.active) {
        return;
    }

    // 会话页面隔离：默认不自动翻译用户未主动翻译过的新页面。
    NSString *currentPage = [GHTScanner cachedPageSignature];
    if (currentPage.length > 0 && [self.suppressedPages containsObject:currentPage]) return;
    if (currentPage.length > 0) {
        if (![self.translatedPages containsObject:currentPage]) {
            if (config.autoTranslateOnNavigate) {
                [self.translatedPages addObject:currentPage];
                self.sessionPageSignature = currentPage;
            } else {
                return;
            }
        } else {
            self.sessionPageSignature = currentPage;
        }
    }

    GHTTextItem *existing = [[GHTRegistry shared] itemForView:view];
    if (existing.translated && text.length > 0 && ![existing.plainText isEqualToString:text]) {
        // 单元格复用：同一个视图换成了新文案，回收旧记录后重新翻译。
        [self recycleItem:existing];
    }
    if (existing.translated) {
        return;
    }

    if ([self.appliedTextByPlain objectForKey:[self fastPathKeyForPage:currentPage text:text]] ||
        [self.appliedAttrByPlain objectForKey:[self fastPathKeyForPage:currentPage text:text]]) return;
    if (view.window && ![GHTScanner view:view matchesScope:config.scope]) return;

    GHTTextItem *item = nil;
    if (isTextView) {
        item = [GHTScanner itemForTextView:(UITextView *)view config:config];
    } else {
        item = [GHTScanner itemForLabel:(UILabel *)view config:config];
    }
    if (!item) return;
    item.pageSignature = currentPage ?: @"";

    GHTTextItem *adopted = [[GHTRegistry shared] adoptItem:item];
    NSString *translation = [self translationForApiText:adopted.apiText allowDisk:NO];
    if (translation.length > 0) {
        [self applyTranslation:translation toItem:adopted];
        [GHTFloatBall refreshState];
        return;
    }

    if ([self.pendingKeys containsObject:adopted.apiText]) return;
    [self.pendingKeys addObject:adopted.apiText];
    [self.pendingItems addObject:adopted];
    [self scheduleFlush];
}

- (NSString *)appliedTextForSource:(NSString *)text {
    return self.appliedTextByPlain[text];
}

- (NSAttributedString *)appliedAttributedForSource:(NSString *)text {
    return self.appliedAttrByPlain[text];
}

- (void)recycleItem:(GHTTextItem *)item {
    if (!item) return;
    item.translated = NO;
}

#pragma mark - Batch translation

- (void)scheduleFlush {
    [self.flushTimer invalidate];
    __weak typeof(self) weakSelf = self;
    // 实时模式下防抖压到 0.2s；手动模式保持 0.45s，减少中途打断
    NSTimeInterval delay = GHTConfig.shared.autoTranslateOnNavigate ? 0.20 : 0.45;
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(__unused NSTimer *timer) {
        [weakSelf flushPending];
    }];
    self.flushTimer = timer;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

- (void)flushPending {
    if (self.processing) {
        if (self.pendingItems.count > 0) [self scheduleFlush];
        return;
    }
    if (self.pendingItems.count == 0) return;

    NSArray<GHTTextItem *> *items = self.pendingItems.copy;
    [self.pendingItems removeAllObjects];
    [self.pendingKeys removeAllObjects];

    [self translateItems:items cacheHits:0 silent:YES];
}

- (void)translateItems:(NSArray<GHTTextItem *> *)items
             cacheHits:(NSUInteger)cacheHits
                silent:(BOOL)silent {
    if (self.processing) {
        for (GHTTextItem *item in items) {
            if ([self.pendingKeys containsObject:item.apiText]) continue;
            [self.pendingKeys addObject:item.apiText];
            [self.pendingItems addObject:item];
        }
        [self scheduleFlush];
        return;
    }

    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (GHTTextItem *item in items) {
        if (item.apiText.length == 0) continue;
        if ([seen containsObject:item.apiText]) continue;
        [seen addObject:item.apiText];
        [texts addObject:item.apiText];
    }
    if (texts.count == 0) return;

    GHTConfig *config = GHTConfig.shared;
    self.processing = YES;
    [GHTFloatBall refreshState];
    NSInteger generation = self.generation;

    if (!silent) [GHTHUD showProgress:@"正在翻译…"];

    GHTDeepSeekClient *client = [[GHTDeepSeekClient alloc] initWithConfig:config];
    self.client = client;

    __weak typeof(self) weakSelf = self;
    [client translateTexts:texts
                  progress:^(NSInteger completed, NSInteger total) {
        if (silent) return;
        [GHTHUD updateProgress:[NSString stringWithFormat:@"翻译中 %ld/%ld", (long)completed, (long)total]];
    } completion:^(NSDictionary<NSString *,NSString *> *translations, NSError *error) {
        GHTTranslator *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (generation != strongSelf.generation) return;

        strongSelf.processing = NO;
        strongSelf.client = nil;

        for (NSString *source in translations) {
            NSString *translation = translations[source];
            if (translation.length == 0) continue;
            strongSelf.translations[source] = translation;
            if (config.cacheEnabled) {
                NSString *key = [GHTLanguage cacheKeyForText:source config:config];
                [[GHTCache shared] setTranslation:translation forKey:key];
            }
        }

        [strongSelf applyAllTrackedItems];
        [GHTFloatBall refreshState];
        GHTWriteDiagnosticState(@"translate-complete");
        NSString *errorCode = error ? [NSString stringWithFormat:@"%ld", (long)error.code] : @"none";
        GHTLogInfo("translation finished: %lu results, error=%{public}@",
                   (unsigned long)translations.count, errorCode);

        if (!silent) {
            [GHTHUD hide];
            if (error) {
                [GHTHUD toast:[NSString stringWithFormat:@"%@（已成功 %lu 条）",
                               error.localizedDescription, (unsigned long)translations.count]];
                if (error.code != GHTAPIErrorCancelled) {
                    config.lastError = error.localizedDescription;
                    [config persist];
                }
            } else {
                [GHTHUD toast:[NSString stringWithFormat:@"翻译完成：%lu 条（缓存命中 %lu）",
                               (unsigned long)translations.count, (unsigned long)cacheHits]];
            }
        }

        [strongSelf flushPending];
    }];
}

#pragma mark - Apply

- (NSString *)translationForApiText:(NSString *)apiText allowDisk:(BOOL)allowDisk {
    if (apiText.length == 0) return nil;
    NSString *memory = self.translations[apiText];
    if (memory.length > 0) return memory;
    if (!allowDisk) return nil;

    GHTConfig *config = GHTConfig.shared;
    if (!config.cacheEnabled) return nil;

    NSString *key = [GHTLanguage cacheKeyForText:apiText config:config];
    NSString *translation = [[GHTCache shared] translationForKey:key];
    if (translation.length > 0) {
        self.translations[apiText] = translation;
    }
    return translation;
}

- (NSUInteger)applyAllTrackedItems {
    NSUInteger newlyApplied = 0;
    for (GHTTextItem *item in [[GHTRegistry shared] items]) {
        if (!item.targetView) continue;
        NSString *translation = self.translations[item.apiText];
        if (translation.length == 0) continue;
        BOOL wasTranslated = item.translated;
        [self applyTranslation:translation toItem:item];
        if (!wasTranslated && item.translated) newlyApplied++;
    }
    return newlyApplied;
}

- (void)applyTranslation:(NSString *)translation toItem:(GHTTextItem *)item {
    UIView *target = item.targetView;
    if (!target || translation.length == 0) return;

    NSAttributedString *final = [self finalAttributedForItem:item translation:translation];
    if (!final) return;

    [self rememberFastPathForItem:item final:final];
    if (item.textView) {
        UITextView *textView = item.textView;
        if (item.usesPlainText) {
            if (![textView.text isEqualToString:final.string]) {
                GHTBeginApply();
                textView.text = final.string;
                GHTEndApply();
            }
        } else {
            if ([textView.attributedText isEqualToAttributedString:final]) return;
            GHTBeginApply();
            textView.attributedText = final;
            GHTEndApply();
        }
    } else {
        UILabel *label = item.label;
        if (!label) return;
        if (item.usesPlainText) {
            if (![label.text isEqualToString:final.string]) {
                GHTBeginApply();
                label.text = final.string;
                GHTEndApply();
            }
        } else {
            if ([label.attributedText isEqualToAttributedString:final]) return;
            [self applyInPlace:final toItem:item];
        }
    }

    item.translated = YES;
}

- (void)applyInPlace:(NSAttributedString *)final toItem:(GHTTextItem *)item {
    if (!final) return;
    GHTBeginApply();
    if (item.textView) item.textView.attributedText = final;
    else item.label.attributedText = final;
    GHTEndApply();
}

- (void)rememberFastPathForItem:(GHTTextItem *)item final:(NSAttributedString *)final {
    if (item.plainText.length == 0) return;

    if (self.appliedTextByPlain.count > 3000) [self.appliedTextByPlain removeAllObjects];
    if (self.appliedAttrByPlain.count > 3000) [self.appliedAttrByPlain removeAllObjects];

    NSString *key = [self fastPathKeyForPage:item.pageSignature text:item.plainText];
    if (!key) return;
    self.appliedTextByPlain[key] = final.string;
    self.appliedAttrByPlain[key] = final;
}

- (NSAttributedString *)finalAttributedForItem:(GHTTextItem *)item translation:(NSString *)translation {
    NSDictionary<NSAttributedStringKey, id> *base = [self baseAttributesForItem:item];

    if (item.plan) {
        return [item.plan rebuildWithTranslation:translation baseAttributes:base];
    }

    if (item.sourceAttributed.length > 0) {
        NSMutableAttributedString *result = [item.sourceAttributed mutableCopy];
        [result replaceCharactersInRange:NSMakeRange(0, result.length) withString:translation];
        [self applyBaseAttributes:base toAttributed:result];
        return result;
    }

    return [[NSAttributedString alloc] initWithString:translation attributes:base];
}

- (void)applyBaseAttributes:(NSDictionary<NSAttributedStringKey, id> *)base
               toAttributed:(NSMutableAttributedString *)attributed {
    if (attributed.length == 0 || base.count == 0) return;
    [attributed addAttributes:base range:NSMakeRange(0, attributed.length)];
}

- (NSDictionary<NSAttributedStringKey, id> *)baseAttributesForItem:(GHTTextItem *)item {
    NSDictionary *sourceAttrs = nil;
    if (item.sourceAttributed.length > 0) {
        sourceAttrs = [item.sourceAttributed attributesAtIndex:0 effectiveRange:NULL];
    }

    UIFont *font = sourceAttrs[NSFontAttributeName] ?: item.sourceFont ?: [UIFont systemFontOfSize:17];
    UIColor *color = sourceAttrs[NSForegroundColorAttributeName] ?: item.sourceColor ?: UIColor.labelColor;

    NSMutableDictionary *base = [NSMutableDictionary dictionary];
    base[NSFontAttributeName] = font;
    base[NSForegroundColorAttributeName] = color;
    if (sourceAttrs[NSParagraphStyleAttributeName]) {
        base[NSParagraphStyleAttributeName] = sourceAttrs[NSParagraphStyleAttributeName];
    }
    if (sourceAttrs[NSKernAttributeName]) {
        base[NSKernAttributeName] = sourceAttrs[NSKernAttributeName];
    }
    // 链接/附件由 GHTRichText 的占位符单独保留，不能扩散到整段译文
    [base removeObjectForKey:NSLinkAttributeName];
    [base removeObjectForKey:NSAttachmentAttributeName];
    return base;
}

#pragma mark - Auto translate (moved from GHTBarInjector)

static CFAbsoluteTime sLastSigCheckTime = 0;
static NSString *sLastPageSignature = nil;

- (void)maybeAutoTranslate {
    GHTConfig *config = GHTConfig.shared;
    if (!config.autoTranslateOnNavigate) {
        sLastPageSignature = nil;
        return;
    }
    // 实时模式：active 自动置 YES，无需先点翻译按钮
    self.active = YES;

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - sLastSigCheckTime < 0.5) return;
    sLastSigCheckTime = now;

    NSString *signature = [GHTScanner pageSignature];
    if (signature.length == 0 || [signature isEqualToString:sLastPageSignature]) return;
    if ([self isPageSuppressed:signature]) return;
    sLastPageSignature = [signature copy];

    // 实时模式：延迟 0.2s 二次确认页面稳定后即翻（原 0.6s 是为兼容快速切页，可压缩）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!GHTConfig.shared.autoTranslateOnNavigate || !self.active) return;
        NSString *current = [GHTScanner pageSignature];
        if (![current isEqualToString:signature]) return;
        if ([self isPageSuppressed:current]) return;
        [self translateCurrentPage];
    });
}

#pragma mark - Restore / refresh

- (void)restore {
    self.generation++;
    self.active = NO;
    self.processing = NO;

    [self.client cancel];
    self.client = nil;

    [self.flushTimer invalidate];
    self.flushTimer = nil;
    [self.pendingItems removeAllObjects];
    [self.pendingKeys removeAllObjects];
    [self.translatedPages removeAllObjects];
    [self.suppressedPages removeAllObjects];
    self.sessionPageSignature = nil;

    [self.translations removeAllObjects];
    [self.appliedAttrByPlain removeAllObjects];
    [self.appliedTextByPlain removeAllObjects];

    [[GHTRegistry shared] restoreAll];
    [[GHTWebTranslator shared] restoreAll];
    [GHTHUD hide];
    [GHTFloatBall refreshState];
    GHTWriteDiagnosticState(@"restore-all");
}

- (void)refreshForCurrentSettings {
    GHTConfig *config = GHTConfig.shared;
    // 实时模式下即使从未点过翻译按钮，开关变化也要触发一次当前页翻译
    if (!self.active && !config.autoTranslateOnNavigate) return;
    if (!config.enabled) {
        [self restore];
        [GHTHUD toast:@"翻译已关闭，已恢复英文原文"];
        return;
    }

    [self restore];
    self.active = YES;
    [self translateCurrentPage];
}

@end
