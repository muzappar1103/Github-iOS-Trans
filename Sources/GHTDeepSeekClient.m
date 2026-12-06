//
//  GHTDeepSeekClient.m
//  GHTrans
//

#import "GHTDeepSeekClient.h"
#import "GHTConfig.h"
#import "GHTLanguage.h"
#import "GHTLog.h"
#import <math.h>
#import <stdlib.h>

NSString * const GHTAPIErrorDomain = @"com.muzappar.ghtrans.api";

static const NSUInteger kGHTMaxItemsPerChunk = 20;
static const NSUInteger kGHTMaxCharsPerChunk = 2600;

static NSString * const kGHTSystemPrompt =
@"你是专业的软件界面本地化译者，负责把 GitHub 移动端界面中的英文翻译成简体中文。\n"
@"要求：\n"
@"1. 只翻译用户提供的 items，不增删内容，不输出解释。\n"
@"2. 占位符形如 ⟦G0⟧、⟦L0⟧，必须原样保留，不得翻译、改写、增删或调整顺序。\n"
@"3. 代码、命令、URL、文件路径、版本号、用户名、产品名保持原样。\n"
@"4. 术语遵循 GitHub 官方简体中文习惯：Repository→仓库，Release→发行版，Issue→议题，"
@"Pull Request→拉取请求，Fork→复刻，Star→星标，Watch→关注。\n"
@"5. 译文简洁自然，适合移动端 UI；不要添加原文没有的标点或符号。\n"
@"6. 返回严格 JSON：{\"items\":[{\"id\":<整数>,\"text\":\"<译文>\"}]}，"
@"ids 与输入一一对应且顺序一致。";

@interface GHTAPIContext : NSObject
@property (nonatomic, strong) NSArray<NSArray<NSString *> *> *chunks;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *results;
@property (nonatomic, strong, nullable) NSError *firstError;
@property (nonatomic, assign) NSUInteger index;
@property (nonatomic, assign) NSUInteger completed;
@property (nonatomic, assign) NSUInteger total;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, assign) BOOL disableResponseFormat;
@property (nonatomic, copy) void (^progress)(NSInteger, NSInteger);
@property (nonatomic, copy) void (^completion)(NSDictionary *, NSError *);
@end

@implementation GHTAPIContext
@end

@interface GHTDeepSeekClient ()
@property (nonatomic, strong) GHTConfig *config;
@property (nonatomic, copy) NSString *apiKey;
@property (nonatomic, copy) NSString *baseURL;
@property (nonatomic, copy) NSString *model;
@property (nonatomic, assign) NSTimeInterval timeout;
@property (nonatomic, assign) NSInteger maxRetries;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong, nullable) GHTAPIContext *activeContext;
@end

@implementation GHTDeepSeekClient

- (instancetype)initWithConfig:(GHTConfig *)config {
    self = [super init];
    if (self) {
        _config = config;
        _apiKey = [config.apiKey copy] ?: @"";
        _baseURL = [config.baseURL copy] ?: @"https://api.deepseek.com";
        _model = [config.model copy] ?: @"deepseek-v4-flash";
        _timeout = MAX(5.0, config.timeout);
        _maxRetries = MAX(0, config.maxRetries);

        NSURLSessionConfiguration *sessionConfig = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        sessionConfig.timeoutIntervalForRequest = _timeout;
        sessionConfig.timeoutIntervalForResource = _timeout * 2.0 + 10.0;
        sessionConfig.HTTPShouldSetCookies = NO;
        sessionConfig.HTTPCookieStorage = nil;
        sessionConfig.URLCache = nil;
        sessionConfig.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        sessionConfig.HTTPMaximumConnectionsPerHost = 2;
        sessionConfig.waitsForConnectivity = NO;
        _session = [NSURLSession sessionWithConfiguration:sessionConfig];
    }
    return self;
}

#pragma mark - Public

- (void)translateTexts:(NSArray<NSString *> *)texts
              progress:(void (^)(NSInteger, NSInteger))progress
            completion:(void (^)(NSDictionary<NSString *, NSString *> *, NSError *))completion {
    if (!completion) return;

    NSArray<NSString *> *unique = [self normalizedTexts:texts];
    if (unique.count == 0) {
        completion(@{}, nil);
        return;
    }

    if (self.apiKey.length == 0) {
        completion(@{}, [self errorWithCode:GHTAPIErrorMissingKey
                                    message:@"请先在设置中填写 DeepSeek API Key"]);
        return;
    }

    if (self.cancelled) {
        completion(@{}, [self errorWithCode:GHTAPIErrorCancelled message:@"已取消"]);
        return;
    }

    GHTAPIContext *ctx = [GHTAPIContext new];
    ctx.chunks = [self chunksForTexts:unique];
    ctx.results = [NSMutableDictionary dictionary];
    ctx.total = unique.count;
    ctx.progress = progress;
    ctx.completion = completion;
    self.activeContext = ctx;

    [self runContext:ctx];
}

- (void)testConnection:(void (^)(BOOL, NSString *))completion {
    if (!completion) return;

    NSString *probe = @"Hello, GitHub!";
    [self translateTexts:@[probe] progress:nil completion:^(NSDictionary<NSString *,NSString *> *translations, NSError *error) {
        if (error) {
            completion(NO, error.localizedDescription ?: @"连接失败");
            return;
        }
        NSString *sample = translations[probe] ?: @"";
        if (sample.length == 0) {
            completion(NO, @"连接成功，但未返回有效译文");
            return;
        }
        completion(YES, [NSString stringWithFormat:@"连接成功，模型返回：%@", sample]);
    }];
}

- (void)cancel {
    self.cancelled = YES;
    GHTAPIContext *ctx = self.activeContext;
    if (ctx) {
        ctx.cancelled = YES;
        [self finishContext:ctx
                      error:[self errorWithCode:GHTAPIErrorCancelled message:@"已取消"]];
    }
    [self.session invalidateAndCancel];
}

#pragma mark - Orchestration

- (NSArray<NSString *> *)normalizedTexts:(NSArray<NSString *> *)texts {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id value in texts) {
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *text = value;
        if ([text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) continue;
        if ([seen containsObject:text]) continue;
        [seen addObject:text];
        [out addObject:text];
    }
    return out;
}

- (NSArray<NSArray<NSString *> *> *)chunksForTexts:(NSArray<NSString *> *)texts {
    NSMutableArray *chunks = [NSMutableArray array];
    NSMutableArray<NSString *> *current = [NSMutableArray array];
    NSUInteger chars = 0;

    for (NSString *text in texts) {
        BOOL wouldOverflow = (current.count > 0) &&
                             (current.count >= kGHTMaxItemsPerChunk ||
                              chars + text.length > kGHTMaxCharsPerChunk);
        if (wouldOverflow) {
            [chunks addObject:current.copy];
            [current removeAllObjects];
            chars = 0;
        }
        [current addObject:text];
        chars += text.length;
    }
    if (current.count > 0) [chunks addObject:current.copy];
    return chunks;
}

- (void)runContext:(GHTAPIContext *)ctx {
    if (ctx.finished || ctx.cancelled) return;
    if (ctx.index >= ctx.chunks.count) {
        [self finishContext:ctx error:ctx.firstError];
        return;
    }

    NSArray<NSString *> *chunk = ctx.chunks[ctx.index];
    [self requestChunk:chunk context:ctx attempt:0];
}

#pragma mark - Request

- (void)requestChunk:(NSArray<NSString *> *)chunk
             context:(GHTAPIContext *)ctx
             attempt:(NSInteger)attempt {
    if (ctx.finished || ctx.cancelled || self.cancelled) return;

    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, NSArray<NSDictionary<NSString *, NSString *> *> *> *tokensByID = [NSMutableDictionary dictionary];

    for (NSUInteger i = 0; i < chunk.count; i++) {
        NSString *text = chunk[i];
        NSArray<NSDictionary<NSString *, NSString *> *> *tokens = nil;
        NSString *protectedText = [GHTLanguage protectedText:text config:self.config tokens:&tokens];
        [items addObject:@{@"id": @(i), @"text": protectedText ?: text}];
        tokensByID[@(i)] = tokens ?: @[];
    }

    NSMutableDictionary *payload = [@{
        @"model": self.model,
        @"messages": @[
            @{@"role": @"system", @"content": kGHTSystemPrompt},
            @{@"role": @"user", @"content": [self JSONStringForObject:@{@"items": items}] ?: @"{\"items\":[]}"},
        ],
        @"temperature": @0.8,
        @"stream": @NO,
        @"max_tokens": @3072,
    } mutableCopy];

    if (!ctx.disableResponseFormat) {
        payload[@"response_format"] = @{@"type": @"json_object"};
    }

    NSError *requestError = nil;
    NSURLRequest *request = [self requestWithPayload:payload error:&requestError];
    if (!request) {
        [self finishContext:ctx error:requestError];
        return;
    }

    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                                                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ctx.finished || ctx.cancelled || self.cancelled) return;

            if (error) {
                [self handleTransportError:error chunk:chunk context:ctx attempt:attempt tokensByID:tokensByID];
                return;
            }

            NSInteger status = 200;
            if ([response isKindOfClass:NSHTTPURLResponse.class]) {
                status = ((NSHTTPURLResponse *)response).statusCode;
            }

            if (status != 200) {
                [self handleHTTPStatus:status data:data chunk:chunk context:ctx attempt:attempt tokensByID:tokensByID];
                return;
            }

            NSError *parseError = nil;
            NSDictionary<NSNumber *, NSString *> *parsed = [self parseResponseData:data expectedCount:chunk.count error:&parseError];
            if (!parsed) {
                [self retryOrAdvanceChunk:chunk context:ctx attempt:attempt error:parseError tokensByID:tokensByID];
                return;
            }

            [self mergeParsed:parsed chunk:chunk context:ctx tokensByID:tokensByID];
        });
    }];
    [task resume];
}

- (NSURLRequest *)requestWithPayload:(NSDictionary *)payload error:(NSError **)error {
    NSURL *url = [self endpointURLWithError:error];
    if (!url) return nil;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = self.timeout;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", self.apiKey] forHTTPHeaderField:@"Authorization"];

    NSError *jsonError = nil;
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonError];
    if (!request.HTTPBody) {
        if (error) *error = jsonError ?: [self errorWithCode:GHTAPIErrorInvalidConfig message:@"请求序列化失败"];
        return nil;
    }
    return request;
}

- (NSURL *)endpointURLWithError:(NSError **)error {
    NSString *base = [self.baseURL stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (base.length == 0) base = @"https://api.deepseek.com";
    if (![base containsString:@"://"]) base = [@"https://" stringByAppendingString:base];

    NSURLComponents *components = [NSURLComponents componentsWithString:base];
    if (!components.host.length) {
        if (error) *error = [self errorWithCode:GHTAPIErrorInvalidConfig message:@"接口地址无效，请检查设置"];
        return nil;
    }

    NSString *scheme = components.scheme.lowercaseString ?: @"";
    BOOL local = [components.host isEqualToString:@"localhost"] ||
                 [components.host isEqualToString:@"127.0.0.1"] ||
                 [components.host hasSuffix:@".local"];
    if (![scheme isEqualToString:@"https"] && !local) {
        if (error) *error = [self errorWithCode:GHTAPIErrorInvalidConfig
                                        message:@"出于安全考虑，接口地址必须是 HTTPS（本地调试地址除外）"];
        return nil;
    }

    NSString *path = components.path ?: @"";
    if (![path hasSuffix:@"/chat/completions"]) {
        if ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
        path = [path stringByAppendingString:@"/chat/completions"];
    }
    components.path = path;

    if (!components.URL) {
        if (error) *error = [self errorWithCode:GHTAPIErrorInvalidConfig message:@"接口地址无法解析"];
        return nil;
    }
    return components.URL;
}

#pragma mark - Response handling

- (void)handleTransportError:(NSError *)error
                       chunk:(NSArray<NSString *> *)chunk
                     context:(GHTAPIContext *)ctx
                     attempt:(NSInteger)attempt
                  tokensByID:(NSDictionary<NSNumber *, NSArray<NSDictionary<NSString *, NSString *> *> *> *)tokensByID {
    if (error.code == NSURLErrorCancelled) return;

    GHTAPIErrorCode code = GHTAPIErrorNetwork;
    NSString *message = [NSString stringWithFormat:@"网络错误：%@", error.localizedDescription ?: @"未知"];
    if (error.code == NSURLErrorTimedOut) {
        code = GHTAPIErrorTimeout;
        message = [NSString stringWithFormat:@"请求超时（%.0f 秒），请检查网络或调大超时", self.timeout];
    }

    NSError *mapped = [self errorWithCode:code message:message];
    [self retryOrAdvanceChunk:chunk context:ctx attempt:attempt error:mapped tokensByID:tokensByID];
}

- (void)handleHTTPStatus:(NSInteger)status
                    data:(NSData *)data
                   chunk:(NSArray<NSString *> *)chunk
                 context:(GHTAPIContext *)ctx
                 attempt:(NSInteger)attempt
              tokensByID:(NSDictionary<NSNumber *, NSArray<NSDictionary<NSString *, NSString *> *> *> *)tokensByID {
    NSString *serverMessage = [self serverErrorMessageFromData:data];

    // 某些代理/模型不支持 response_format，降级重试一次
    if (status == 400 && !ctx.disableResponseFormat &&
        [serverMessage.lowercaseString containsString:@"response_format"]) {
        ctx.disableResponseFormat = YES;
        [self requestChunk:chunk context:ctx attempt:attempt];
        return;
    }

    GHTAPIErrorCode code = GHTAPIErrorServer;
    NSString *message = [NSString stringWithFormat:@"服务暂不可用（%ld）", (long)status];

    if (status == 401) {
        code = GHTAPIErrorUnauthorized;
        message = @"API Key 无效（401），请检查后重试";
    } else if (status == 402) {
        code = GHTAPIErrorInsufficientBalance;
        message = @"账户余额不足（402），请充值后重试";
    } else if (status == 403) {
        code = GHTAPIErrorUnauthorized;
        message = @"访问被拒绝（403），请检查 Key 权限";
    } else if (status == 404) {
        code = GHTAPIErrorInvalidConfig;
        message = @"接口不存在（404），请检查接口地址";
    } else if (status == 429) {
        code = GHTAPIErrorRateLimited;
        message = @"请求过于频繁（429），请稍后重试";
    } else if (status >= 500) {
        code = GHTAPIErrorServer;
        message = [NSString stringWithFormat:@"服务暂不可用（%ld），请稍后重试", (long)status];
    } else if (status == 400 || status == 422) {
        code = GHTAPIErrorInvalidConfig;
        message = serverMessage.length > 0
            ? [NSString stringWithFormat:@"请求被拒绝（%ld）：%@", (long)status, serverMessage]
            : [NSString stringWithFormat:@"请求被拒绝（%ld），请检查模型与参数", (long)status];
    } else if (serverMessage.length > 0) {
        message = [NSString stringWithFormat:@"服务错误（%ld）：%@", (long)status, serverMessage];
    }

    NSError *mapped = [self errorWithCode:code message:message];

    BOOL fatal = (status == 400 || status == 401 || status == 402 || status == 403 ||
                  status == 404 || status == 422);
    if (fatal) {
        [self finishContext:ctx error:mapped];
        return;
    }

    [self retryOrAdvanceChunk:chunk context:ctx attempt:attempt error:mapped tokensByID:tokensByID];
}

- (void)retryOrAdvanceChunk:(NSArray<NSString *> *)chunk
                    context:(GHTAPIContext *)ctx
                    attempt:(NSInteger)attempt
                      error:(NSError *)error
                 tokensByID:(NSDictionary<NSNumber *, NSArray<NSDictionary<NSString *, NSString *> *> *> *)tokensByID {
    if (ctx.finished || ctx.cancelled) return;

    if (!ctx.firstError) ctx.firstError = error;

    if (attempt < self.maxRetries) {
        NSTimeInterval delay = 0.8 * pow(2.0, attempt) + (arc4random_uniform(400) / 1000.0);
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf requestChunk:chunk context:ctx attempt:attempt + 1];
        });
        return;
    }

    ctx.index++;
    [self runContext:ctx];
}

- (void)mergeParsed:(NSDictionary<NSNumber *, NSString *> *)parsed
              chunk:(NSArray<NSString *> *)chunk
            context:(GHTAPIContext *)ctx
         tokensByID:(NSDictionary<NSNumber *, NSArray<NSDictionary<NSString *, NSString *> *> *> *)tokensByID {
    NSUInteger merged = 0;

    for (NSUInteger i = 0; i < chunk.count; i++) {
        NSString *raw = parsed[@(i)];
        if (raw.length == 0) continue;

        NSString *restored = [GHTLanguage restoredText:raw tokens:tokensByID[@(i)] ?: @[]];
        if (restored.length == 0) continue;

        NSString *source = chunk[i];
        ctx.results[source] = restored;
        merged++;
    }

    if (merged < chunk.count && !ctx.firstError) {
        ctx.firstError = [self errorWithCode:GHTAPIErrorBadResponse
                                     message:[NSString stringWithFormat:@"模型返回不完整（%lu/%lu 条），已跳过异常条目",
                                              (unsigned long)merged, (unsigned long)chunk.count]];
    }

    ctx.completed += chunk.count;
    if (ctx.progress) ctx.progress((NSInteger)ctx.completed, (NSInteger)ctx.total);

    ctx.index++;
    [self runContext:ctx];
}

- (NSDictionary<NSNumber *, NSString *> *)parseResponseData:(NSData *)data
                                              expectedCount:(NSUInteger)expectedCount
                                                       error:(NSError **)error {
    if (data.length == 0) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"模型返回为空"];
        return nil;
    }

    NSError *jsonError = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
    if (![root isKindOfClass:NSDictionary.class]) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"响应不是合法 JSON"];
        return nil;
    }

    NSDictionary *rootDict = root;
    id apiError = rootDict[@"error"];
    if ([apiError isKindOfClass:NSDictionary.class]) {
        NSString *msg = apiError[@"message"] ?: @"接口返回错误";
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:msg];
        return nil;
    }

    id choices = rootDict[@"choices"];
    if (![choices isKindOfClass:NSArray.class] || [choices count] == 0) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"响应缺少 choices"];
        return nil;
    }

    NSDictionary *choice = choices[0];
    if (![choice isKindOfClass:NSDictionary.class]) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"choices 格式异常"];
        return nil;
    }

    NSString *finishReason = choice[@"finish_reason"];
    if ([finishReason isEqualToString:@"length"]) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"输出被截断，请减少单次文本量"];
        return nil;
    }

    NSDictionary *message = choice[@"message"];
    NSString *content = [message isKindOfClass:NSDictionary.class] ? message[@"content"] : nil;
    if (![content isKindOfClass:NSString.class] || content.length == 0) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"响应缺少译文内容"];
        return nil;
    }

    NSString *jsonText = [self JSONObjectTextFromModelContent:content];
    if (jsonText.length == 0) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"模型输出中没有 JSON"];
        return nil;
    }

    id payload = [NSJSONSerialization JSONObjectWithData:[jsonText dataUsingEncoding:NSUTF8StringEncoding]
                                                options:0
                                                  error:&jsonError];
    if (!payload) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"模型输出的 JSON 无法解析"];
        return nil;
    }

    NSArray *items = nil;
    if ([payload isKindOfClass:NSArray.class]) {
        items = payload;
    } else if ([payload isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = payload;
        if ([dict[@"items"] isKindOfClass:NSArray.class]) items = dict[@"items"];
        else if ([dict[@"translations"] isKindOfClass:NSArray.class]) items = dict[@"translations"];
        else if ([dict[@"data"] isKindOfClass:NSArray.class]) items = dict[@"data"];
    }

    if (![items isKindOfClass:NSArray.class] || items.count == 0) {
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse message:@"模型输出缺少 items"];
        return nil;
    }

    NSMutableDictionary<NSNumber *, NSString *> *byID = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *ordered = [NSMutableArray array];
    BOOL idsValid = YES;

    for (NSUInteger i = 0; i < items.count; i++) {
        id item = items[i];
        if (![item isKindOfClass:NSDictionary.class]) { idsValid = NO; continue; }
        NSDictionary *dict = item;
        id textValue = dict[@"text"] ?: dict[@"translation"] ?: dict[@"zh"];
        if (![textValue isKindOfClass:NSString.class]) { idsValid = NO; continue; }
        NSString *text = [textValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length == 0) { idsValid = NO; continue; }

        id idValue = dict[@"id"];
        NSInteger identifier = -1;
        if ([idValue isKindOfClass:NSNumber.class]) identifier = [idValue integerValue];
        else if ([idValue isKindOfClass:NSString.class]) identifier = [(NSString *)idValue integerValue];

        if (identifier < 0 || identifier >= (NSInteger)expectedCount) {
            idsValid = NO;
        } else {
            byID[@(identifier)] = text;
        }
        [ordered addObject:text];
    }

    if (!idsValid || byID.count != expectedCount) {
        // 按顺序回退映射（部分模型不返回 id 或 id 不规范）
        if (ordered.count == expectedCount) {
            NSMutableDictionary *fallback = [NSMutableDictionary dictionary];
            for (NSUInteger i = 0; i < ordered.count; i++) {
                fallback[@(i)] = ordered[i];
            }
            return fallback;
        }
        if (error) *error = [self errorWithCode:GHTAPIErrorBadResponse
                                        message:[NSString stringWithFormat:@"译文数量不匹配（期望 %lu，实际 %lu）",
                                                 (unsigned long)expectedCount, (unsigned long)ordered.count]];
        return nil;
    }

    return byID;
}

- (NSString *)JSONObjectTextFromModelContent:(NSString *)content {
    NSString *text = [content stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text hasPrefix:@"```"]) {
        NSRange newline = [text rangeOfString:@"\n"];
        if (newline.location != NSNotFound) text = [text substringFromIndex:newline.location + 1];
        if ([text hasSuffix:@"```"]) text = [text substringToIndex:text.length - 3];
        text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }

    NSRange objectStart = [text rangeOfString:@"{"];
    NSRange arrayStart = [text rangeOfString:@"["];
    NSRange start = objectStart;
    NSRange end = [text rangeOfString:@"}" options:NSBackwardsSearch];

    if (arrayStart.location != NSNotFound &&
        (objectStart.location == NSNotFound || arrayStart.location < objectStart.location)) {
        start = arrayStart;
        end = [text rangeOfString:@"]" options:NSBackwardsSearch];
    }

    if (start.location == NSNotFound || end.location == NSNotFound || end.location <= start.location) {
        return nil;
    }
    return [text substringWithRange:NSMakeRange(start.location, end.location - start.location + 1)];
}

- (NSString *)serverErrorMessageFromData:(NSData *)data {
    if (data.length == 0) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![json isKindOfClass:NSDictionary.class]) return nil;
    id error = ((NSDictionary *)json)[@"error"];
    if ([error isKindOfClass:NSDictionary.class]) {
        id message = ((NSDictionary *)error)[@"message"];
        if ([message isKindOfClass:NSString.class]) return message;
    }
    id message = ((NSDictionary *)json)[@"message"];
    return [message isKindOfClass:NSString.class] ? (NSString *)message : nil;
}

- (NSString *)JSONStringForObject:(id)object {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    if (!data) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

- (void)finishContext:(GHTAPIContext *)ctx error:(NSError *)error {
    if (!ctx || ctx.finished) return;
    ctx.finished = YES;
    if (self.activeContext == ctx) self.activeContext = nil;

    void (^completion)(NSDictionary *, NSError *) = ctx.completion;
    if (completion) {
        completion(ctx.results.copy ?: @{}, error);
    }
}

- (NSError *)errorWithCode:(GHTAPIErrorCode)code message:(NSString *)message {
    GHTLogError("API error code=%ld", (long)code);
    return [NSError errorWithDomain:GHTAPIErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"未知错误"}];
}

@end
