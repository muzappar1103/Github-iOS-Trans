//
//  GHTRegistry.m
//  GHTrans
//

#import "GHTRegistry.h"
#import "GHTRuntime.h"

@implementation GHTTextItem
- (UIView *)targetView {
    return self.label ?: self.textView;
}
@end

@interface GHTRegistry ()
@property (nonatomic, strong) NSMapTable<UIView *, GHTTextItem *> *map;
@end

@implementation GHTRegistry

+ (instancetype)shared {
    static GHTRegistry *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _map = [NSMapTable weakToStrongObjectsMapTable];
    }
    return self;
}

- (GHTTextItem *)adoptItem:(GHTTextItem *)item {
    UIView *target = item.targetView;
    if (!target) return item;

    GHTTextItem *existing = [self.map objectForKey:target];
    if (existing) {
        if (!existing.translated) {
            existing.plainText = item.plainText;
            existing.sourceAttributed = item.sourceAttributed;
            existing.sourceFont = item.sourceFont;
            existing.sourceColor = item.sourceColor;
            existing.plan = item.plan;
            existing.apiText = item.apiText;
            existing.pageSignature = item.pageSignature;
            existing.usesPlainText = item.usesPlainText;
        }
        return existing;
    }

    [self.map setObject:item forKey:target];
    return item;
}

- (GHTTextItem *)itemForLabel:(UILabel *)label {
    return [self itemForView:label];
}

- (GHTTextItem *)itemForView:(UIView *)view {
    if (!view) return nil;
    return [self.map objectForKey:view];
}

- (NSArray<GHTTextItem *> *)items {
    NSMutableArray *out = [NSMutableArray array];
    for (UIView *view in self.map) {
        GHTTextItem *item = [self.map objectForKey:view];
        if (item) [out addObject:item];
    }
    return out;
}

- (void)markTranslated:(GHTTextItem *)item {
    if (item) item.translated = YES;
}

- (void)restoreItem:(GHTTextItem *)item view:(UIView *)view {
    if (!item || !view) return;
 
    GHTBeginApply();
    if (item.textView) {
        UITextView *textView = item.textView;
        if (item.usesPlainText) {
            textView.text = item.plainText;
            if (item.sourceFont) textView.font = item.sourceFont;
            if (item.sourceColor) textView.textColor = item.sourceColor;
        } else if (item.sourceAttributed.length) {
            textView.attributedText = item.sourceAttributed;
            if (item.sourceFont) textView.font = item.sourceFont;
            if (item.sourceColor) textView.textColor = item.sourceColor;
        } else if (item.plainText.length) {
            textView.text = item.plainText;
        }
    } else if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        if (item.usesPlainText) {
            label.text = item.plainText;
            if (item.sourceFont) label.font = item.sourceFont;
            if (item.sourceColor) label.textColor = item.sourceColor;
        } else if (item.sourceAttributed.length) {
            label.attributedText = item.sourceAttributed;
            if (item.sourceFont) label.font = item.sourceFont;
            if (item.sourceColor) label.textColor = item.sourceColor;
        } else if (item.plainText.length) {
            label.text = item.plainText;
        }
    }
    GHTEndApply();

    item.translated = NO;
}

- (void)restoreAll {
    for (UIView *view in self.map) {
        GHTTextItem *item = [self.map objectForKey:view];
        if (!item) continue;
        [self restoreItem:item view:view];
    }
    [self.map removeAllObjects];
}

- (NSArray<GHTTextItem *> *)restoreItemsForPage:(NSString *)pageSignature {
    if (pageSignature.length == 0) return @[];

    NSMutableArray<GHTTextItem *> *restored = [NSMutableArray array];
    NSMutableArray<UIView *> *views = [NSMutableArray array];

    for (UIView *view in self.map) {
        GHTTextItem *item = [self.map objectForKey:view];
        if (!item || ![item.pageSignature isEqualToString:pageSignature]) continue;
        [self restoreItem:item view:view];
        [restored addObject:item];
        [views addObject:view];
    }

    for (UIView *view in views) {
        [self.map removeObjectForKey:view];
    }
    return restored.copy;
}

- (void)removeAll {
    [self.map removeAllObjects];
}

@end
