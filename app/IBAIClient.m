#import "IBAIClient.h"

static NSString *const IBDeepSeekDefaultBase = @"https://api.deepseek.com";
static NSString *const IBGeminiDefaultBase = @"https://generativelanguage.googleapis.com/v1beta/models";
static NSString *const IBAIUserAgent = @"IBrowse/2.1 (iOS 9; iPad)";

@interface IBAIClient () <NSURLSessionDataDelegate>

@property (nonatomic, assign, readwrite, getter=isStreaming) BOOL streaming;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, copy) NSString *provider;
@property (nonatomic, copy) IBAIDeltaHandler onDelta;
@property (nonatomic, copy) IBAIDoneHandler onDone;
@property (nonatomic, copy) IBAIErrorHandler onError;

@property (nonatomic, strong) NSMutableData *lineBuffer;
@property (nonatomic, strong) NSMutableString *eventData;
@property (nonatomic, strong) NSMutableData *errorBody;
@property (nonatomic, assign) NSInteger statusCode;
@property (nonatomic, assign) BOOL unexpectedResponse;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, copy) NSString *finishReason;

@end

@implementation IBAIClient

+ (NSArray *)defaultModelsForProvider:(NSString *)provider {
    if ([provider isEqualToString:@"gemini"]) {
        return @[@"gemini-2.5-flash", @"gemini-2.5-pro"];
    }
    return @[@"deepseek-chat", @"deepseek-reasoner"];
}

+ (NSString *)providerDisplayName:(NSString *)provider {
    if ([provider isEqualToString:@"gemini"]) { return @"Gemini"; }
    if ([provider isEqualToString:@"deepseek"]) { return @"DeepSeek"; }
    return @"IA";
}

+ (NSString *)userAgent {
    return IBAIUserAgent;
}

/* Las URLs de prueba solo se aceptan con -IBAISelfTest; en uso normal
   siempre se habla con los dominios oficiales de DeepSeek y Gemini. */
+ (NSString *)selfTestBaseForKey:(NSString *)key {
    if (![[[NSProcessInfo processInfo] arguments] containsObject:@"-IBAISelfTest"]) { return nil; }
    id raw = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    if (![raw isKindOfClass:[NSString class]]) { return nil; }
    NSString *value = [(NSString *)raw stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *lower = [value lowercaseString];
    if (![lower hasPrefix:@"http://"] && ![lower hasPrefix:@"https://"]) { return nil; }
    while ([value hasSuffix:@"/"]) { value = [value substringToIndex:value.length - 1]; }
    return value.length > 0 ? value : nil;
}

+ (NSString *)deepSeekBase {
    return [self selfTestBaseForKey:@"IBAITestDeepSeekBase"] ?: IBDeepSeekDefaultBase;
}

+ (NSString *)geminiBase {
    return [self selfTestBaseForKey:@"IBAITestGeminiBase"] ?: IBGeminiDefaultBase;
}

+ (NSURLSessionConfiguration *)ephemeralConfiguration {
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForRequest = 180.0;
    config.timeoutIntervalForResource = 1800.0;
    config.HTTPShouldSetCookies = NO;
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.HTTPAdditionalHeaders = @{
        @"User-Agent": IBAIUserAgent,
        @"Accept-Language": @"es-ES,es;q=0.9,en;q=0.6"
    };
    return config;
}

#pragma mark - Mensajes de error

+ (NSString *)shortText:(NSString *)text maxLength:(NSUInteger)maxLength {
    if (![text isKindOfClass:[NSString class]] || text.length == 0) { return @""; }
    NSArray *parts = [text componentsSeparatedByCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *part in parts) {
        if (part.length) { [words addObject:part]; }
    }
    NSString *clean = [words componentsJoinedByString:@" "];
    if (clean.length <= maxLength) { return clean; }
    return [[clean substringToIndex:maxLength] stringByAppendingString:@"…"];
}

+ (NSString *)invalidKeyMessage {
    return @"Clave API no válida. Revisa que esté bien copiada y siga activa en tu proveedor.";
}

+ (NSString *)tlsMessage {
    return @"No se pudo establecer una conexión segura (TLS) con el proveedor. "
            "En iOS 9 pueden faltar certificados raíz modernos: instala el perfil "
            "de certificados y vuelve a intentarlo.";
}

+ (NSString *)messageForNetworkError:(NSError *)error {
    if (![error.domain isEqualToString:NSURLErrorDomain]) {
        NSString *text = error.localizedDescription;
        return text.length ? text : @"No se pudo conectar con el proveedor.";
    }
    switch (error.code) {
        case NSURLErrorTimedOut:
            return @"El proveedor tardó demasiado en responder. Comprueba tu conexión e inténtalo de nuevo.";
        case NSURLErrorNotConnectedToInternet:
        case NSURLErrorNetworkConnectionLost:
        case NSURLErrorDataNotAllowed:
        case NSURLErrorInternationalRoamingOff:
        case NSURLErrorCallIsActive:
            return @"Sin conexión a Internet. Comprueba el WiFi del iPad e inténtalo de nuevo.";
        case NSURLErrorCannotFindHost:
        case NSURLErrorCannotConnectToHost:
        case NSURLErrorDNSLookupFailed:
            return @"No se pudo conectar con el proveedor. Comprueba tu conexión WiFi e inténtalo de nuevo.";
        case NSURLErrorSecureConnectionFailed:
        case NSURLErrorServerCertificateHasBadDate:
        case NSURLErrorServerCertificateUntrusted:
        case NSURLErrorServerCertificateHasUnknownRoot:
        case NSURLErrorServerCertificateNotYetValid:
        case NSURLErrorClientCertificateRejected:
        case NSURLErrorClientCertificateRequired:
            return [self tlsMessage];
        default: {
            NSString *text = [self shortText:error.localizedDescription maxLength:140];
            if (text.length) {
                return [NSString stringWithFormat:@"No se pudo conectar con el proveedor: %@", text];
            }
            return @"No se pudo conectar con el proveedor.";
        }
    }
}

+ (NSString *)detailFromErrorObject:(NSDictionary *)errorObject {
    if (![errorObject isKindOfClass:[NSDictionary class]]) { return @""; }
    NSString *message = errorObject[@"message"];
    if ([message isKindOfClass:[NSString class]] && message.length) {
        return [self shortText:message maxLength:180];
    }
    return @"";
}

+ (NSString *)messageForHTTPStatus:(NSInteger)status
                             body:(NSString *)body
                         provider:(NSString *)provider {
    NSString *detail = @"";
    NSString *reason = @"";
    NSString *apiCode = @"";
    if (body.length) {
        NSData *data = [body dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            id err = parsed[@"error"];
            if ([err isKindOfClass:[NSDictionary class]]) {
                detail = [self detailFromErrorObject:err];
                id reasonValue = err[@"reason"];
                if ([reasonValue isKindOfClass:[NSString class]]) { reason = reasonValue; }
                id codeValue = err[@"code"];
                if ([codeValue isKindOfClass:[NSString class]]) { apiCode = codeValue; }
                id statusValue = err[@"status"];
                if ([statusValue isKindOfClass:[NSString class]] && apiCode.length == 0) {
                    apiCode = statusValue;
                }
                NSArray *details = err[@"details"];
                if ([details isKindOfClass:[NSArray class]]) {
                    for (id item in details) {
                        if (![item isKindOfClass:[NSDictionary class]]) { continue; }
                        id itemReason = item[@"reason"];
                        if ([itemReason isKindOfClass:[NSString class]] && [itemReason length]) {
                            reason = itemReason;
                            break;
                        }
                    }
                }
            } else if ([err isKindOfClass:[NSString class]]) {
                detail = [self shortText:err maxLength:180];
            }
            if (detail.length == 0) {
                id message = parsed[@"message"];
                if ([message isKindOfClass:[NSString class]]) {
                    detail = [self shortText:message maxLength:180];
                }
            }
        } else if ([parsed isKindOfClass:[NSString class]]) {
            detail = [self shortText:parsed maxLength:180];
        }
    }

    NSString *probe = [[NSString stringWithFormat:@"%@ %@ %@ %@",
                        apiCode ?: @"", reason ?: @"", detail ?: @"", body ?: @""] lowercaseString];
    BOOL looksLikeBadKey =
        [probe rangeOfString:@"api_key_invalid"].location != NSNotFound ||
        [probe rangeOfString:@"api key not valid"].location != NSNotFound ||
        [probe rangeOfString:@"invalid api key"].location != NSNotFound ||
        [probe rangeOfString:@"invalid_api_key"].location != NSNotFound ||
        [probe rangeOfString:@"incorrect api key"].location != NSNotFound ||
        [probe rangeOfString:@"authentication fails"].location != NSNotFound ||
        [probe rangeOfString:@"authentication_error"].location != NSNotFound;

    if (status == 400 || status == 401 || status == 403) {
        if (looksLikeBadKey) {
            return [self invalidKeyMessage];
        }
    }

    switch (status) {
        case 400:
            if (detail.length) {
                return [NSString stringWithFormat:@"La solicitud no es válida (400): %@", detail];
            }
            return @"La solicitud no es válida (400). Comprueba el modelo seleccionado.";
        case 401:
            return [self invalidKeyMessage];
        case 402:
            return @"Saldo insuficiente en DeepSeek. Recarga tu cuenta en platform.deepseek.com y vuelve a intentarlo.";
        case 403:
            if ([provider isEqualToString:@"gemini"]) {
                return detail.length
                    ? [NSString stringWithFormat:@"Acceso denegado por Gemini (403): %@", detail]
                    : @"Acceso denegado por Gemini (403). Comprueba que la clave sea válida y que la API esté disponible para tu cuenta.";
            }
            return detail.length
                ? [NSString stringWithFormat:@"Acceso denegado por DeepSeek (403): %@", detail]
                : @"Acceso denegado por DeepSeek (403). Comprueba los permisos de tu clave.";
        case 404:
            return detail.length
                ? [NSString stringWithFormat:@"No se encontró el modelo o recurso (404): %@", detail]
                : @"No se encontró el modelo seleccionado (404). Actualiza la lista de modelos.";
        case 429:
            if (detail.length) {
                return [NSString stringWithFormat:@"Límite de uso alcanzado (429): %@", detail];
            }
            return @"Límite de uso alcanzado (429). Espera un momento o revisa la cuota de tu cuenta.";
        default:
            break;
    }
    if (status >= 500) {
        if (detail.length) {
            return [NSString stringWithFormat:@"El proveedor tuvo un error temporal (%ld): %@",
                    (long)status, detail];
        }
        return [NSString stringWithFormat:@"El proveedor tuvo un error temporal (%ld). Inténtalo de nuevo en unos instantes.",
                (long)status];
    }
    if (detail.length) {
        return [NSString stringWithFormat:@"Error del proveedor (%ld): %@", (long)status, detail];
    }
    if (status <= 0) {
        return @"No se pudo conectar con el proveedor. Comprueba tu conexión e inténtalo de nuevo.";
    }
    return [NSString stringWithFormat:@"Error del proveedor (código %ld).", (long)status];
}

#pragma mark - Petición de chat

+ (NSArray *)normalizedMessages:(NSArray *)messages {
    NSMutableArray *result = [NSMutableArray array];
    if (![messages isKindOfClass:[NSArray class]]) { return result; }
    for (id item in messages) {
        if (![item isKindOfClass:[NSDictionary class]]) { continue; }
        NSString *role = item[@"role"];
        NSString *content = item[@"content"];
        if (![role isKindOfClass:[NSString class]] || ![content isKindOfClass:[NSString class]]) {
            continue;
        }
        if ([role isEqualToString:@"model"]) { role = @"assistant"; }
        if (![role isEqualToString:@"user"] && ![role isEqualToString:@"assistant"] &&
            ![role isEqualToString:@"system"]) {
            continue;
        }
        if (content.length == 0) { continue; }

        NSDictionary *last = result.lastObject;
        if (last && [last[@"role"] isEqualToString:role]) {
            NSString *combined = [NSString stringWithFormat:@"%@\n\n%@", last[@"content"], content];
            [result removeLastObject];
            [result addObject:@{@"role": role, @"content": combined}];
        } else {
            [result addObject:@{@"role": role, @"content": content}];
        }
    }
    return result;
}

+ (NSString *)encodedModelName:(NSString *)model {
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *encoded = [model stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    return encoded.length ? encoded : model;
}

- (void)streamChatForProvider:(NSString *)provider
                        model:(NSString *)model
                     messages:(NSArray *)messages
                       apiKey:(NSString *)apiKey
                      onDelta:(IBAIDeltaHandler)onDelta
                       onDone:(IBAIDoneHandler)onDone
                      onError:(IBAIErrorHandler)onError {
    if (self.session || self.task) {
        [self cancel];
    }

    self.provider = [provider copy];
    self.onDelta = onDelta;
    self.onDone = onDone;
    self.onError = onError;
    self.lineBuffer = [NSMutableData data];
    self.eventData = nil;
    self.errorBody = [NSMutableData data];
    self.statusCode = 0;
    self.unexpectedResponse = NO;
    self.cancelled = NO;
    self.finished = NO;
    self.finishReason = nil;

    BOOL isDeepSeek = [provider isEqualToString:@"deepseek"];
    BOOL isGemini = [provider isEqualToString:@"gemini"];
    if ((!isDeepSeek && !isGemini) || ![model isKindOfClass:[NSString class]] || model.length == 0 ||
        ![apiKey isKindOfClass:[NSString class]] || apiKey.length == 0) {
        [self failWithMessage:@"Falta el proveedor, el modelo o la clave API." statusCode:0];
        return;
    }

    NSArray *normalized = [[self class] normalizedMessages:messages];
    if (normalized.count == 0) {
        [self failWithMessage:@"No hay ningún mensaje para enviar." statusCode:0];
        return;
    }

    NSURL *url = nil;
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    if (isDeepSeek) {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"%@/chat/completions", [[self class] deepSeekBase]]];
        payload[@"model"] = model;
        payload[@"messages"] = normalized;
        payload[@"stream"] = @YES;
    } else {
        NSString *encoded = [[self class] encodedModelName:model];
        NSString *string = [NSString stringWithFormat:@"%@/%@:streamGenerateContent?alt=sse",
                            [[self class] geminiBase], encoded];
        url = [NSURL URLWithString:string];
        NSMutableArray *contents = [NSMutableArray array];
        for (NSDictionary *message in normalized) {
            NSString *role = [message[@"role"] isEqualToString:@"assistant"] ? @"model" : @"user";
            if ([message[@"role"] isEqualToString:@"system"]) { role = @"user"; }
            [contents addObject:@{
                @"role": role,
                @"parts": @[@{@"text": message[@"content"]}]
            }];
        }
        payload[@"contents"] = contents;
    }
    if (!url) {
        [self failWithMessage:@"No se pudo preparar la dirección del proveedor." statusCode:0];
        return;
    }

    NSError *jsonError = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonError];
    if (!body || jsonError) {
        [self failWithMessage:@"No se pudo preparar la solicitud." statusCode:0];
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:180.0];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"text/event-stream" forHTTPHeaderField:@"Accept"];
    [request setValue:IBAIUserAgent forHTTPHeaderField:@"User-Agent"];
    if (isDeepSeek) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", apiKey]
       forHTTPHeaderField:@"Authorization"];
    } else {
        [request setValue:apiKey forHTTPHeaderField:@"x-goog-api-key"];
    }

    NSURLSessionConfiguration *config = [[self class] ephemeralConfiguration];
    self.session = [NSURLSession sessionWithConfiguration:config
                                                 delegate:self
                                            delegateQueue:[NSOperationQueue mainQueue]];
    self.task = [self.session dataTaskWithRequest:request];
    self.streaming = YES;
    [self.task resume];
}

- (void)cancel {
    BOOL wasActive = (self.session != nil || self.task != nil);
    self.cancelled = YES;
    self.finished = YES;
    self.streaming = NO;
    self.onDelta = nil;
    self.onDone = nil;
    self.onError = nil;
    NSURLSession *session = self.session;
    self.session = nil;
    self.task = nil;
    self.eventData = nil;
    self.lineBuffer = nil;
    if (session) {
        [session invalidateAndCancel];
    }
    (void)wasActive;
}

- (void)tearDownSession {
    NSURLSession *session = self.session;
    self.session = nil;
    self.task = nil;
    self.lineBuffer = nil;
    self.eventData = nil;
    self.errorBody = nil;
    if (session) {
        [session invalidateAndCancel];
    }
}

- (void)finishWithReason:(NSString *)reason {
    if (self.finished || self.cancelled) { return; }
    self.finished = YES;
    self.streaming = NO;
    IBAIDoneHandler done = self.onDone;
    self.onDelta = nil;
    self.onDone = nil;
    self.onError = nil;
    [self tearDownSession];
    if (done) {
        done(reason.length ? reason : @"stop");
    }
}

- (void)failWithMessage:(NSString *)message statusCode:(NSInteger)statusCode {
    if (self.finished || self.cancelled) { return; }
    self.finished = YES;
    self.streaming = NO;
    IBAIErrorHandler fail = self.onError;
    self.onDelta = nil;
    self.onDone = nil;
    self.onError = nil;
    [self tearDownSession];
    if (fail) {
        NSString *text = message.length ? message : @"No se pudo completar la solicitud.";
        fail(text, statusCode > 0 ? statusCode : self.statusCode);
    }
}

- (void)dealloc {
    self.onDelta = nil;
    self.onDone = nil;
    self.onError = nil;
    [self.session invalidateAndCancel];
}

#pragma mark - NSURLSessionDataDelegate

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    if (dataTask != self.task || self.cancelled || self.finished) {
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    NSInteger status = 0;
    NSString *contentType = @"";
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        status = http.statusCode;
        id value = http.allHeaderFields[@"Content-Type"];
        if (![value isKindOfClass:[NSString class]]) {
            for (NSString *key in http.allHeaderFields) {
                if ([key isKindOfClass:[NSString class]] &&
                    [key caseInsensitiveCompare:@"Content-Type"] == NSOrderedSame) {
                    value = http.allHeaderFields[key];
                    break;
                }
            }
        }
        if ([value isKindOfClass:[NSString class]]) {
            contentType = [(NSString *)value lowercaseString];
        }
    }
    self.statusCode = status;
    if (status >= 200 && status < 300 && contentType.length > 0 &&
        [contentType rangeOfString:@"text/event-stream"].location == NSNotFound) {
        self.unexpectedResponse = YES;
    }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
    if (dataTask != self.task || self.cancelled || self.finished) { return; }
    if (self.statusCode < 200 || self.statusCode >= 300 || self.unexpectedResponse) {
        if (self.errorBody.length < 65536) {
            NSUInteger remaining = 65536 - self.errorBody.length;
            [self.errorBody appendData:[data subdataWithRange:NSMakeRange(0, MIN(remaining, data.length))]];
        }
        return;
    }
    if (!self.lineBuffer) { self.lineBuffer = [NSMutableData data]; }
    [self.lineBuffer appendData:data];
    [self processLineBuffer];
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    if (task != self.task) { return; }
    if (self.cancelled || self.finished) { return; }

    if (error) {
        if (error.code == NSURLErrorCancelled && self.cancelled) { return; }
        [self failWithMessage:[[self class] messageForNetworkError:error] statusCode:0];
        return;
    }

    if (self.lineBuffer.length > 0) {
        NSMutableData *left = [self.lineBuffer mutableCopy];
        if (left.length > 0 && ((const uint8_t *)left.bytes)[left.length - 1] == '\r') {
            [left setLength:left.length - 1];
        }
        self.lineBuffer = [NSMutableData data];
        [self handleLineData:left];
    }
    if (!self.cancelled && !self.finished) {
        [self dispatchEventData];
    }
    if (self.cancelled || self.finished) { return; }

    self.streaming = NO;
    if (self.statusCode < 200 || self.statusCode >= 300) {
        NSString *body = [[NSString alloc] initWithData:self.errorBody encoding:NSUTF8StringEncoding] ?: @"";
        NSString *message = [[self class] messageForHTTPStatus:self.statusCode
                                                          body:body
                                                      provider:self.provider];
        [self failWithMessage:message statusCode:self.statusCode];
        return;
    }
    if (self.unexpectedResponse) {
        [self failWithMessage:@"El proveedor devolvió una respuesta inesperada. Comprueba tu conexión WiFi (puede haber un portal cautivo o un bloqueo de red)."
                     statusCode:self.statusCode];
        return;
    }
    [self finishWithReason:self.finishReason.length ? self.finishReason : @"stop"];
}

#pragma mark - Parseo SSE

- (void)processLineBuffer {
    if (self.lineBuffer.length == 0) { return; }
    NSMutableArray *lines = [NSMutableArray array];
    const uint8_t *bytes = (const uint8_t *)self.lineBuffer.bytes;
    NSUInteger length = self.lineBuffer.length;
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < length; i++) {
        if (bytes[i] == '\n') {
            NSUInteger lineLength = i - start;
            if (lineLength > 0 && bytes[i - 1] == '\r') { lineLength--; }
            if (lineLength > 0) {
                [lines addObject:[NSData dataWithBytes:(bytes + start) length:lineLength]];
            } else {
                [lines addObject:[NSData data]];
            }
            start = i + 1;
        }
    }
    if (start > 0) {
        [self.lineBuffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
    }
    for (NSData *line in lines) {
        if (self.cancelled || self.finished) { break; }
        [self handleLineData:line];
    }
}

- (void)handleLineData:(NSData *)lineData {
    if (self.cancelled || self.finished) { return; }
    if (lineData.length == 0) {
        [self dispatchEventData];
        return;
    }
    if (((const uint8_t *)lineData.bytes)[lineData.length - 1] == '\r') {
        lineData = [lineData subdataWithRange:NSMakeRange(0, lineData.length - 1)];
    }
    NSString *line = [[NSString alloc] initWithData:lineData encoding:NSUTF8StringEncoding];
    if (!line) { return; }
    if (line.length == 0) {
        [self dispatchEventData];
        return;
    }
    if ([line hasPrefix:@":"]) { return; }
    if ([line hasPrefix:@"data:"]) {
        NSString *value = [line substringFromIndex:5];
        if ([value hasPrefix:@" "]) { value = [value substringFromIndex:1]; }
        if (!self.eventData) { self.eventData = [NSMutableString string]; }
        else if (self.eventData.length > 0) { [self.eventData appendString:@"\n"]; }
        [self.eventData appendString:value];
        return;
    }
    /* event:, id: y retry: no hacen falta para estas APIs. */
}

- (void)dispatchEventData {
    if (self.cancelled || self.finished) { return; }
    if (!self.eventData) { return; }
    NSString *data = [self.eventData copy];
    self.eventData = nil;
    NSString *trimmed = [data stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) { return; }
    if ([trimmed isEqualToString:@"[DONE]"]) {
        [self finishWithReason:self.finishReason.length ? self.finishReason : @"stop"];
        return;
    }
    NSData *jsonData = [trimmed dataUsingEncoding:NSUTF8StringEncoding];
    id parsed = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL] : nil;
    if (!parsed) {
        NSLog(@"[IBrowse] IA: evento SSE no reconocido (%@)", self.provider);
        return;
    }
    if ([parsed isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)parsed) {
            if (self.cancelled || self.finished) { break; }
            if ([item isKindOfClass:[NSDictionary class]]) {
                [self handleJSONObject:(NSDictionary *)item];
            }
        }
    } else if ([parsed isKindOfClass:[NSDictionary class]]) {
        [self handleJSONObject:(NSDictionary *)parsed];
    }
}

- (void)handleJSONObject:(NSDictionary *)object {
    if (self.cancelled || self.finished) { return; }
    id errorObject = object[@"error"];
    if ([errorObject isKindOfClass:[NSDictionary class]]) {
        NSInteger code = self.statusCode > 0 ? self.statusCode : 400;
        id rawCode = errorObject[@"code"];
        if ([rawCode isKindOfClass:[NSNumber class]]) { code = [rawCode integerValue]; }
        NSString *body = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:object options:0 error:NULL]
                                               encoding:NSUTF8StringEncoding] ?: @"";
        NSString *message = [[self class] messageForHTTPStatus:code body:body provider:self.provider];
        [self failWithMessage:message statusCode:code];
        return;
    }

    if ([self.provider isEqualToString:@"deepseek"]) {
        NSArray *choices = object[@"choices"];
        if (![choices isKindOfClass:[NSArray class]] || choices.count == 0) { return; }
        id first = choices[0];
        if (![first isKindOfClass:[NSDictionary class]]) { return; }
        id delta = first[@"delta"];
        if (![delta isKindOfClass:[NSDictionary class]]) { delta = first[@"message"]; }
        if ([delta isKindOfClass:[NSDictionary class]]) {
            NSString *content = delta[@"content"];
            NSString *reasoning = delta[@"reasoning_content"];
            if (![reasoning isKindOfClass:[NSString class]] || reasoning.length == 0) {
                reasoning = delta[@"reasoning"];
            }
            NSString *textOut = [content isKindOfClass:[NSString class]] ? content : @"";
            NSString *reasonOut = [reasoning isKindOfClass:[NSString class]] ? reasoning : @"";
            if ((textOut.length || reasonOut.length) && self.onDelta) {
                self.onDelta(textOut, reasonOut);
            }
        }
        id finish = first[@"finish_reason"];
        if ([finish isKindOfClass:[NSString class]] && [(NSString *)finish length]) {
            self.finishReason = finish;
        }
        return;
    }

    if ([self.provider isEqualToString:@"gemini"]) {
        id feedback = object[@"promptFeedback"];
        if ([feedback isKindOfClass:[NSDictionary class]]) {
            NSString *block = feedback[@"blockReason"];
            if ([block isKindOfClass:[NSString class]] && block.length) {
                [self failWithMessage:@"Gemini bloqueó la solicitud por sus políticas de seguridad. Prueba a reformularla."
                             statusCode:0];
                return;
            }
        }
        NSArray *candidates = object[@"candidates"];
        if (![candidates isKindOfClass:[NSArray class]] || candidates.count == 0) { return; }
        id first = candidates[0];
        if (![first isKindOfClass:[NSDictionary class]]) { return; }
        id content = first[@"content"];
        if ([content isKindOfClass:[NSDictionary class]]) {
            id parts = content[@"parts"];
            if ([parts isKindOfClass:[NSArray class]]) {
                for (id part in (NSArray *)parts) {
                    if (self.cancelled || self.finished) { break; }
                    if (![part isKindOfClass:[NSDictionary class]]) { continue; }
                    id textValue = part[@"text"];
                    if (![textValue isKindOfClass:[NSString class]] || [(NSString *)textValue length] == 0) {
                        continue;
                    }
                    BOOL thought = [part[@"thought"] respondsToSelector:@selector(boolValue)] &&
                                   [part[@"thought"] boolValue];
                    if (self.onDelta) {
                        if (thought) {
                            self.onDelta(@"", textValue);
                        } else {
                            self.onDelta(textValue, @"");
                        }
                    }
                }
            }
        }
        id finish = first[@"finishReason"];
        if ([finish isKindOfClass:[NSString class]] && [(NSString *)finish length]) {
            self.finishReason = finish;
        }
    }
}

#pragma mark - Lista de modelos

+ (void)fetchModelsForProvider:(NSString *)provider
                        apiKey:(NSString *)apiKey
                    completion:(IBAIModelsCompletion)completion {
    void (^finish)(NSArray *, NSString *) = ^(NSArray *models, NSString *errorMessage) {
        if (!completion) { return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(models ?: @[], errorMessage);
        });
    };

    BOOL isDeepSeek = [provider isEqualToString:@"deepseek"];
    BOOL isGemini = [provider isEqualToString:@"gemini"];
    if ((!isDeepSeek && !isGemini) || ![apiKey isKindOfClass:[NSString class]] || apiKey.length == 0) {
        finish(@[], @"Introduce primero tu clave API.");
        return;
    }

    NSURL *url = nil;
    if (isDeepSeek) {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"%@/models", [[self class] deepSeekBase]]];
    } else {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"%@?pageSize=200", [[self class] geminiBase]]];
    }
    if (!url) {
        finish(@[], @"No se pudo preparar la dirección del proveedor.");
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:30.0];
    request.HTTPMethod = @"GET";
    if (isDeepSeek) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", apiKey]
       forHTTPHeaderField:@"Authorization"];
    } else {
        [request setValue:apiKey forHTTPHeaderField:@"x-goog-api-key"];
    }
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:IBAIUserAgent forHTTPHeaderField:@"User-Agent"];

    NSURLSessionConfiguration *config = [self ephemeralConfiguration];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            [session finishTasksAndInvalidate];
            finish(@[], [self messageForNetworkError:error]);
            return;
        }
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSString *body = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"" : @"";
        if (status < 200 || status >= 300) {
            [session finishTasksAndInvalidate];
            finish(@[], [self messageForHTTPStatus:status body:body provider:provider]);
            return;
        }
        NSData *jsonData = [body dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL] : nil;
        if (![parsed isKindOfClass:[NSDictionary class]]) {
            [session finishTasksAndInvalidate];
            finish(@[], @"El proveedor devolvió una lista de modelos no válida.");
            return;
        }

        NSMutableArray *models = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        if (isDeepSeek) {
            NSArray *dataArray = parsed[@"data"];
            if ([dataArray isKindOfClass:[NSArray class]]) {
                for (id item in dataArray) {
                    if (![item isKindOfClass:[NSDictionary class]]) { continue; }
                    id identifier = item[@"id"];
                    if ([identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length] &&
                        ![seen containsObject:identifier]) {
                        [seen addObject:identifier];
                        [models addObject:identifier];
                    }
                }
            }
        } else {
            NSArray *dataArray = parsed[@"models"];
            NSArray *blocked = @[@"embedding", @"aqa", @"tts", @"image", @"audio",
                                 @"live", @"dialog", @"veo", @"robotics"];
            if ([dataArray isKindOfClass:[NSArray class]]) {
                for (id item in dataArray) {
                    if (![item isKindOfClass:[NSDictionary class]]) { continue; }
                    id nameValue = item[@"name"];
                    if (![nameValue isKindOfClass:[NSString class]]) { continue; }
                    NSString *name = nameValue;
                    if ([name hasPrefix:@"models/"]) { name = [name substringFromIndex:7]; }
                    NSString *lower = [name lowercaseString];
                    if (![lower hasPrefix:@"gemini-"]) { continue; }
                    NSArray *methods = item[@"supportedGenerationMethods"];
                    BOOL supports = NO;
                    if ([methods isKindOfClass:[NSArray class]]) {
                        for (id method in (NSArray *)methods) {
                            if ([method isKindOfClass:[NSString class]] &&
                                [method isEqualToString:@"generateContent"]) {
                                supports = YES;
                                break;
                            }
                        }
                    }
                    if (!supports) { continue; }
                    BOOL excluded = NO;
                    for (NSString *word in blocked) {
                        if ([lower rangeOfString:word].location != NSNotFound) {
                            excluded = YES;
                            break;
                        }
                    }
                    if (excluded) { continue; }
                    if ([name length] && ![seen containsObject:name]) {
                        [seen addObject:name];
                        [models addObject:name];
                    }
                }
            }
        }
        [session finishTasksAndInvalidate];
        if (models.count == 0) {
            finish(@[], @"No se encontraron modelos compatibles con generateContent para esta clave.");
        } else {
            finish(models, nil);
        }
    }];
    [task resume];
}

@end
