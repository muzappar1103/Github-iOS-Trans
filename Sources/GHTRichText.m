//
//  GHTRichText.m
//  GHTrans
//

#import "GHTRichText.h"
#import "GHTLanguage.h"

static NSRegularExpression *GHTLinkTokenRegex(void) {
    static NSRegularExpression *re;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"⟦L(\\d+)⟧" options:0 error:NULL];
    });
    return re;
}

@implementation GHTSegment
@end

@interface GHTRichTextPlan ()
@property (nonatomic, copy, readwrite) NSString *apiText;
@property (nonatomic, strong) NSArray<GHTSegment *> *segments;
@property (nonatomic, strong) NSArray<GHTSegment *> *protectedSegments;
@end

@implementation GHTRichTextPlan

+ (instancetype)planWithAttributedString:(NSAttributedString *)attributed {
    if (attributed.length == 0) return nil;

    NSMutableArray<NSValue *> *protectedRanges = [NSMutableArray array];
    [attributed enumerateAttributesInRange:NSMakeRange(0, attributed.length)
                                   options:0
                                usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range, BOOL *stop) {
        BOOL protect = NO;
        if (attrs[NSLinkAttributeName] != nil) protect = YES;
        if (attrs[NSAttachmentAttributeName] != nil) protect = YES;
        UIFont *font = attrs[NSFontAttributeName];
        if ([GHTLanguage isMonospacedFont:font]) protect = YES;
        if (protect) [protectedRanges addObject:[NSValue valueWithRange:range]];
    }];

    if (protectedRanges.count == 0) return nil;

    // 合并连续/重叠区间
    NSMutableArray<NSValue *> *merged = [NSMutableArray array];
    NSRange current = protectedRanges.firstObject.rangeValue;
    for (NSUInteger i = 1; i < protectedRanges.count; i++) {
        NSRange next = protectedRanges[i].rangeValue;
        if (next.location <= NSMaxRange(current)) {
            current = NSUnionRange(current, next);
        } else {
            [merged addObject:[NSValue valueWithRange:current]];
            current = next;
        }
    }
    [merged addObject:[NSValue valueWithRange:current]];

    NSMutableArray<GHTSegment *> *segments = [NSMutableArray array];
    NSMutableArray<GHTSegment *> *protectedSegments = [NSMutableArray array];
    NSMutableString *apiText = [NSMutableString string];
    NSUInteger cursor = 0;
    NSInteger tokenIndex = 0;

    for (NSValue *value in merged) {
        NSRange range = value.rangeValue;
        if (range.location > cursor) {
            NSRange plainRange = NSMakeRange(cursor, range.location - cursor);
            GHTSegment *seg = [GHTSegment new];
            seg.isProtected = NO;
            seg.original = [attributed attributedSubstringFromRange:plainRange];
            [segments addObject:seg];
            [apiText appendString:seg.original.string];
        }

        GHTSegment *seg = [GHTSegment new];
        seg.isProtected = YES;
        seg.token = [NSString stringWithFormat:@"⟦L%ld⟧", (long)tokenIndex++];
        seg.original = [attributed attributedSubstringFromRange:range];
        [segments addObject:seg];
        [protectedSegments addObject:seg];
        [apiText appendString:seg.token];

        cursor = NSMaxRange(range);
    }

    if (cursor < attributed.length) {
        GHTSegment *seg = [GHTSegment new];
        seg.isProtected = NO;
        seg.original = [attributed attributedSubstringFromRange:NSMakeRange(cursor, attributed.length - cursor)];
        [segments addObject:seg];
        [apiText appendString:seg.original.string];
    }

    // 只有占位符、没有可翻译英文时不做计划
    NSString *probe = [apiText stringByReplacingOccurrencesOfString:@"⟦L\\d+⟧"
                                                         withString:@""
                                                            options:NSRegularExpressionSearch
                                                              range:NSMakeRange(0, apiText.length)];
    if (![probe rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]].length) return nil;

    GHTRichTextPlan *plan = [GHTRichTextPlan new];
    plan.apiText = apiText.copy;
    plan.segments = segments.copy;
    plan.protectedSegments = protectedSegments.copy;
    return plan;
}

- (NSAttributedString *)rebuildWithTranslation:(NSString *)translation
                                baseAttributes:(NSDictionary<NSAttributedStringKey, id> *)baseAttributes {
    if (translation.length == 0 || self.protectedSegments.count == 0) return nil;
    if (baseAttributes.count == 0) {
        baseAttributes = @{NSFontAttributeName: [UIFont systemFontOfSize:17]};
    }

    NSString *trimmed = [translation stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return nil;

    NSRegularExpression *re = GHTLinkTokenRegex();
    NSArray<NSTextCheckingResult *> *matches = [re matchesInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)];
    if (matches.count != self.protectedSegments.count) return nil;

    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSMutableIndexSet *seen = [NSMutableIndexSet indexSet];
    NSUInteger cursor = 0;

    for (NSTextCheckingResult *match in matches) {
        if (match.range.location < cursor) return nil;
        if (match.range.location > cursor) {
            NSString *plain = [trimmed substringWithRange:NSMakeRange(cursor, match.range.location - cursor)];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:plain attributes:baseAttributes]];
        }

        NSRange idxRange = [match rangeAtIndex:1];
        if (idxRange.location == NSNotFound) return nil;
        NSInteger idx = [[trimmed substringWithRange:idxRange] integerValue];
        if (idx < 0 || idx >= (NSInteger)self.protectedSegments.count) return nil;

        GHTSegment *segment = self.protectedSegments[idx];
        NSString *expected = segment.token;
        NSString *actual = [trimmed substringWithRange:match.range];
        if (![expected isEqualToString:actual]) return nil;
        if ([seen containsIndex:idx]) return nil;
        [seen addIndex:idx];

        if (segment.original.length) [out appendAttributedString:segment.original];
        cursor = NSMaxRange(match.range);
    }

    if (seen.count != self.protectedSegments.count) return nil;
    if (cursor < trimmed.length) {
        NSString *tail = [trimmed substringFromIndex:cursor];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:tail attributes:baseAttributes]];
    }

    if (out.length == 0) return nil;
    return out.copy;
}

@end
