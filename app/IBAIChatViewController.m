#import "IBAIChatViewController.h"
#import "IBAIKeyStore.h"
#import "IBAIClient.h"
#import "IBTheme.h"
#import "IBStore.h"
#import <WebKit/WebKit.h>
#import <math.h>

static const CGFloat IBKAIChatBarHeight = 50.0;
static NSString *const IBAIHistoryFileName = @"ai-chats.json";

@interface IBAIWeakAIMessageHandler : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) id<WKScriptMessageHandler> target;
- (instancetype)initWithTarget:(id<WKScriptMessageHandler>)target;
@end

@implementation IBAIWeakAIMessageHandler
- (instancetype)initWithTarget:(id<WKScriptMessageHandler>)target {
    self = [super init];
    if (self) { _target = target; }
    return self;
}
- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message {
    [self.target userContentController:userContentController
               didReceiveScriptMessage:message];
}
@end

@interface IBAIChatViewController () <WKScriptMessageHandler, WKNavigationDelegate>

@property (nonatomic, strong) UIView *topBar;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) IBAIClient *client;

@property (nonatomic, assign) CGFloat keyboardOverlap;
@property (nonatomic, assign) BOOL initialized;
@property (nonatomic, assign) BOOL closing;

@property (nonatomic, copy) NSString *activeRequestId;
@property (nonatomic, strong) NSMutableString *pendingDeltaText;
@property (nonatomic, strong) NSMutableString *pendingDeltaReasoning;
@property (nonatomic, assign) BOOL deltaFlushScheduled;

@property (nonatomic, assign) BOOL selftestHistoryWrites;
@property (nonatomic, strong) NSData *selftestHistoryBackup;
@property (nonatomic, assign) BOOL selftestHistoryHadFile;

@end

@implementation IBAIChatViewController

#pragma mark - Ciclo de vida

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        _client = [[IBAIClient alloc] init];
        _pendingDeltaText = [NSMutableString string];
        _pendingDeltaReasoning = [NSMutableString string];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    @try {
        [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"ai"];
    } @catch (__unused NSException *exception) {
    }
    self.webView.navigationDelegate = nil;
    [self.webView stopLoading];
    [self.client cancel];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [IBTheme chrome];

    self.topBar = [[UIView alloc] initWithFrame:CGRectZero];
    self.topBar.backgroundColor = [IBTheme chrome];
    [self.view addSubview:self.topBar];

    self.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.closeButton setTitle:@"Cerrar" forState:UIControlStateNormal];
    [self.closeButton setTitleColor:[IBTheme accent] forState:UIControlStateNormal];
    self.closeButton.titleLabel.font = [IBTheme mediumFontOfSize:15.0];
    [self.closeButton addTarget:self
                         action:@selector(closeTapped)
               forControlEvents:UIControlEventTouchUpInside];
    [self.topBar addSubview:self.closeButton];

    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.titleLabel.text = @"Asistente IA";
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.font = [IBTheme boldFontOfSize:15.0];
    self.titleLabel.textColor = [IBTheme text];
    [self.topBar addSubview:self.titleLabel];

    UIView *line = [[UIView alloc] initWithFrame:CGRectZero];
    line.backgroundColor = [IBTheme chromeBorder];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    line.tag = 711;
    [self.topBar addSubview:line];

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.preferences.javaScriptEnabled = YES;
    WKUserContentController *controller = [[WKUserContentController alloc] init];
    IBAIWeakAIMessageHandler *proxy =
        [[IBAIWeakAIMessageHandler alloc] initWithTarget:self];
    [controller addScriptMessageHandler:proxy name:@"ai"];
    configuration.userContentController = controller;

    self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    self.webView.navigationDelegate = self;
    self.webView.backgroundColor = [IBTheme chrome];
    self.webView.opaque = NO;
    self.webView.scrollView.bounces = NO;
    self.webView.scrollView.backgroundColor = [IBTheme chrome];
    [self.view addSubview:self.webView];

    [self loadChatPage];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self
               selector:@selector(keyboardWillChangeFrame:)
                   name:UIKeyboardWillChangeFrameNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(keyboardWillHide:)
                   name:UIKeyboardWillHideNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(applicationWillResignActive:)
                   name:UIApplicationWillResignActiveNotification
                 object:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    CGFloat top = self.topLayoutGuide.length;
    if (top <= 0.0) { top = 20.0; }
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat barHeight = top + IBKAIChatBarHeight;

    self.topBar.frame = CGRectMake(0, 0, width, barHeight);
    self.closeButton.frame = CGRectMake(10, top + 8, 74, 34);
    self.titleLabel.frame = CGRectMake(84, top + 8, width - 168, 34);

    UIView *line = [self.topBar viewWithTag:711];
    line.frame = CGRectMake(0, barHeight - [IBTheme hairline],
                            width, [IBTheme hairline]);

    CGFloat webHeight = MAX(0.0, height - barHeight - self.keyboardOverlap);
    self.webView.frame = CGRectMake(0, barHeight, width, webHeight);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed) {
        [self stopActiveRequestIfNeeded];
        [self.webView evaluateJavaScript:@"window.__ibAIFlush && window.__ibAIFlush();"
                      completionHandler:nil];
    }
}

- (void)loadChatPage {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"ai" ofType:@"html"];
    if (path.length == 0) {
        NSString *fallback =
            @"<!DOCTYPE html><html lang=\"es\"><head><meta charset=\"utf-8\">"
             "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
             "<style>body{font-family:-apple-system,Helvetica,Arial,sans-serif;"
             "background:#f7f8fb;color:#141821;padding:32px;text-align:center;}</style>"
             "</head><body><h2>Asistente IA</h2>"
             "<p>No se encontró el recurso ai.html en la aplicación.</p></body></html>";
        [self.webView loadHTMLString:fallback baseURL:nil];
        return;
    }
    NSURL *fileURL = [NSURL fileURLWithPath:path];
    NSURL *directory = [fileURL URLByDeletingLastPathComponent];
    [self.webView loadFileURL:fileURL allowingReadAccessToURL:directory];
}

#pragma mark - Teclado

- (void)keyboardWillChangeFrame:(NSNotification *)notification {
    CGRect raw = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect keyboard = [self.view convertRect:raw fromView:nil];
    CGRect bounds = self.view.bounds;

    /* Solo se ajusta con el teclado acoplado (ancho completo y pegado al
       borde inferior). El teclado flotante o dividido de iPad no tapa la
       zona de mensajes y no debe encoger el WebView. */
    BOOL docked = keyboard.size.width >= bounds.size.width - 1.0 &&
                  CGRectGetMaxY(keyboard) >= bounds.size.height - 1.0;
    CGFloat overlap = 0.0;
    if (docked) {
        overlap = MAX(0.0, CGRectGetMaxY(bounds) - CGRectGetMinY(keyboard));
    }
    [self applyKeyboardOverlap:overlap notification:notification];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    [self applyKeyboardOverlap:0.0 notification:notification];
}

- (void)applyKeyboardOverlap:(CGFloat)overlap notification:(NSNotification *)notification {
    if (fabs(overlap - self.keyboardOverlap) < 0.5) { return; }
    self.keyboardOverlap = overlap;

    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve = [notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    UIViewAnimationOptions options = (UIViewAnimationOptions)(curve << 16);
    [self.view setNeedsLayout];
    if (duration > 0.0) {
        [UIView animateWithDuration:duration
                              delay:0.0
                            options:options
                         animations:^{
            [self.view layoutIfNeeded];
        } completion:nil];
    } else {
        [self.view layoutIfNeeded];
    }
}

#pragma mark - Puente JS -> nativo

- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:@"ai"]) { return; }
    id body = message.body;
    if (![body isKindOfClass:[NSDictionary class]]) { return; }
    NSString *type = body[@"type"];
    if (![type isKindOfClass:[NSString class]]) { return; }

    if ([type isEqualToString:@"ready"]) {
        [self sendInit];
    } else if ([type isEqualToString:@"send"]) {
        [self handleSend:body];
    } else if ([type isEqualToString:@"stop"]) {
        [self handleStop:body];
    } else if ([type isEqualToString:@"setKey"]) {
        [self handleSetKey:body];
    } else if ([type isEqualToString:@"deleteKey"]) {
        [self handleDeleteKey:body];
    } else if ([type isEqualToString:@"listModels"]) {
        [self handleListModels:body];
    } else if ([type isEqualToString:@"openURL"]) {
        [self handleOpenURL:body[@"url"]];
    } else if ([type isEqualToString:@"openExternal"]) {
        [self handleOpenExternalURL:body[@"url"]];
    } else if ([type isEqualToString:@"copy"]) {
        [self handleCopy:body];
    } else if ([type isEqualToString:@"saveHistory"]) {
        [self handleSaveHistory:body];
    } else if ([type isEqualToString:@"log"]) {
        NSString *text = [body[@"message"] isKindOfClass:[NSString class]] ? body[@"message"] : @"";
        NSLog(@"[IBrowse] IA JS: %@", [text length] > 600 ? [text substringToIndex:600] : text);
    } else if ([type isEqualToString:@"close"]) {
        [self closeTapped];
    }
}

#pragma mark - Inicialización e historial

- (NSString *)jsonStringForObject:(id)object {
    if (!object) { return @"null"; }
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    if (!data) { return @"null"; }
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json) { return @"null"; }
    /* JSON no escapa U+2028/U+2029 y JavaScript los trata como saltos de
       línea: hay que escaparlos antes de inyectar en evaluateJavaScript. */
    NSString *lineSeparator = [NSString stringWithFormat:@"%C", (unichar)0x2028];
    NSString *paragraphSeparator = [NSString stringWithFormat:@"%C", (unichar)0x2029];
    json = [json stringByReplacingOccurrencesOfString:lineSeparator withString:@"\\u2028"];
    json = [json stringByReplacingOccurrencesOfString:paragraphSeparator withString:@"\\u2029"];
    return json;
}

- (void)injectEvent:(NSDictionary *)event {
    NSString *json = [self jsonStringForObject:event];
    NSString *script = [NSString stringWithFormat:@"window.__ibAIEvent && window.__ibAIEvent(%@);", json];
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

- (NSString *)historyPath {
    return [[IBStore documentsDirectory] stringByAppendingPathComponent:IBAIHistoryFileName];
}

- (NSDictionary *)loadHistory {
    NSData *data = [NSData dataWithContentsOfFile:[self historyPath] options:0 error:NULL];
    if (!data.length) { return nil; }
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if ([parsed isKindOfClass:[NSDictionary class]]) {
        return (NSDictionary *)parsed;
    }
    return nil;
}

- (void)sendInit {
    self.initialized = YES;
    NSMutableDictionary *init = [NSMutableDictionary dictionary];
    init[@"version"] = [IBTheme appVersion];
    init[@"hasKey"] = @{
        @"deepseek": @([IBAIKeyStore hasKeyForProvider:@"deepseek"]),
        @"gemini": @([IBAIKeyStore hasKeyForProvider:@"gemini"])
    };
    init[@"defaultModels"] = @{
        @"deepseek": [IBAIClient defaultModelsForProvider:@"deepseek"],
        @"gemini": [IBAIClient defaultModelsForProvider:@"gemini"]
    };
    NSDictionary *history = [self loadHistory];
    if (history) { init[@"history"] = history; }

    NSString *json = [self jsonStringForObject:init];
    NSString *script = [NSString stringWithFormat:@"window.__ibAIInit && window.__ibAIInit(%@);", json];
    [self.webView evaluateJavaScript:script completionHandler:nil];

    if ([self isSelfTestActive]) {
        [self selfTestStart];
    }
}

- (void)handleSaveHistory:(NSDictionary *)body {
    if ([self isSelfTestActive] && !self.selftestHistoryWrites) {
        [self injectEvent:@{@"type": @"saved", @"ok": @YES}];
        return;
    }
    id state = body[@"state"];
    if (![state isKindOfClass:[NSDictionary class]]) {
        [self injectEvent:@{@"type": @"saved", @"ok": @NO, @"message": @"Historial no válido."}];
        return;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:state options:0 error:NULL];
    if (!data) {
        [self injectEvent:@{@"type": @"saved", @"ok": @NO, @"message": @"No se pudo preparar el historial."}];
        return;
    }
    NSError *error = nil;
    BOOL ok = [data writeToFile:[self historyPath]
                        options:NSDataWritingAtomic
                          error:&error];
    if (!ok) {
        NSLog(@"[IBrowse] IA: no se pudo guardar el historial: %@", error.localizedDescription);
        [self injectEvent:@{@"type": @"saved", @"ok": @NO,
                            @"message": @"No se pudo guardar el historial en el iPad."}];
    } else {
        [self injectEvent:@{@"type": @"saved", @"ok": @YES}];
    }
}

#pragma mark - Chat

- (NSString *)validProvider:(id)value {
    if (![value isKindOfClass:[NSString class]]) { return nil; }
    if ([value isEqualToString:@"deepseek"] || [value isEqualToString:@"gemini"]) {
        return value;
    }
    return nil;
}

- (void)handleSend:(NSDictionary *)body {
    NSString *requestId = [body[@"id"] isKindOfClass:[NSString class]] ? body[@"id"] : nil;
    if (requestId.length == 0) { return; }
    if (self.activeRequestId.length > 0) {
        [self injectEvent:@{@"type": @"error", @"id": requestId, @"status": @409,
                            @"message": @"Ya hay una respuesta en curso. Detenla antes de enviar otra."}];
        return;
    }
    NSString *provider = [self validProvider:body[@"provider"]];
    NSString *model = [body[@"model"] isKindOfClass:[NSString class]] ? body[@"model"] : nil;
    NSArray *messages = [body[@"messages"] isKindOfClass:[NSArray class]] ? body[@"messages"] : nil;
    if (!provider || model.length == 0 || !messages) {
        [self injectEvent:@{@"type": @"error", @"id": requestId, @"status": @400,
                            @"message": @"La solicitud no es válida."}];
        return;
    }
    NSString *apiKey = [IBAIKeyStore keyForProvider:provider];
    if (apiKey.length == 0) {
        NSString *name = [IBAIClient providerDisplayName:provider];
        [self injectEvent:@{@"type": @"error", @"id": requestId, @"status": @401,
                            @"message": [NSString stringWithFormat:@"No hay clave API guardada para %@. Pulsa Clave para configurarla.", name]}];
        return;
    }

    [self clearPendingDeltas];
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(flushPendingDeltas)
                                               object:nil];
    self.deltaFlushScheduled = NO;
    self.activeRequestId = requestId;

    __weak typeof(self) weakSelf = self;
    [self.client streamChatForProvider:provider
                                 model:model
                              messages:messages
                                apiKey:apiKey
                               onDelta:^(NSString *text, NSString *reasoning) {
        [weakSelf appendDeltaText:text reasoning:reasoning forRequest:requestId];
    } onDone:^(NSString *finishReason) {
        [weakSelf finishRequest:requestId finishReason:finishReason];
    } onError:^(NSString *message, NSInteger statusCode) {
        [weakSelf failRequest:requestId message:message statusCode:statusCode];
    }];
    NSLog(@"[IBrowse] IA: solicitud %@ a %@ (%@)", requestId, provider, model);
}

- (void)appendDeltaText:(NSString *)text reasoning:(NSString *)reasoning forRequest:(NSString *)requestId {
    if (![self.activeRequestId isEqualToString:requestId]) { return; }
    if ([text isKindOfClass:[NSString class]] && text.length) {
        [self.pendingDeltaText appendString:text];
    }
    if ([reasoning isKindOfClass:[NSString class]] && reasoning.length) {
        [self.pendingDeltaReasoning appendString:reasoning];
    }
    if (!self.deltaFlushScheduled) {
        self.deltaFlushScheduled = YES;
        [self performSelector:@selector(flushPendingDeltas)
                   withObject:nil
                   afterDelay:0.05];
    }
}

- (void)flushPendingDeltas {
    self.deltaFlushScheduled = NO;
    if (self.activeRequestId.length == 0) {
        [self clearPendingDeltas];
        return;
    }
    if (self.pendingDeltaText.length == 0 && self.pendingDeltaReasoning.length == 0) {
        return;
    }
    NSString *text = [self.pendingDeltaText copy];
    NSString *reasoning = [self.pendingDeltaReasoning copy];
    [self clearPendingDeltas];
    [self injectEvent:@{
        @"type": @"delta",
        @"id": self.activeRequestId,
        @"text": text,
        @"reasoning": reasoning
    }];
}

- (void)clearPendingDeltas {
    [self.pendingDeltaText setString:@""];
    [self.pendingDeltaReasoning setString:@""];
}

- (void)finishRequest:(NSString *)requestId finishReason:(NSString *)finishReason {
    if (![self.activeRequestId isEqualToString:requestId]) { return; }
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(flushPendingDeltas)
                                               object:nil];
    [self flushPendingDeltas];
    NSString *reason = [finishReason isKindOfClass:[NSString class]] && finishReason.length
        ? finishReason : @"stop";
    self.activeRequestId = nil;
    [self clearPendingDeltas];
    self.deltaFlushScheduled = NO;
    [self injectEvent:@{
        @"type": @"done",
        @"id": requestId,
        @"finishReason": reason,
        @"cancelled": @NO
    }];
    NSLog(@"[IBrowse] IA: fin de %@ (%@)", requestId, reason);
}

- (void)failRequest:(NSString *)requestId message:(NSString *)message statusCode:(NSInteger)statusCode {
    if (![self.activeRequestId isEqualToString:requestId]) { return; }
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(flushPendingDeltas)
                                               object:nil];
    [self flushPendingDeltas];
    self.activeRequestId = nil;
    [self clearPendingDeltas];
    self.deltaFlushScheduled = NO;
    [self injectEvent:@{
        @"type": @"error",
        @"id": requestId,
        @"message": message.length ? message : @"No se pudo completar la solicitud.",
        @"status": @(statusCode)
    }];
    NSLog(@"[IBrowse] IA: error en %@ (%ld): %@", requestId, (long)statusCode, message);
}

- (void)stopActiveRequestIfNeeded {
    if (self.activeRequestId.length == 0) { return; }
    NSString *requestId = self.activeRequestId;
    [self.client cancel];
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(flushPendingDeltas)
                                               object:nil];
    [self flushPendingDeltas];
    self.activeRequestId = nil;
    [self clearPendingDeltas];
    self.deltaFlushScheduled = NO;
    [self injectEvent:@{
        @"type": @"done",
        @"id": requestId,
        @"finishReason": @"cancelled",
        @"cancelled": @YES
    }];
    NSLog(@"[IBrowse] IA: solicitud %@ detenida", requestId);
}

- (void)handleStop:(NSDictionary *)body {
    NSString *requestId = [body[@"id"] isKindOfClass:[NSString class]] ? body[@"id"] : nil;
    if (requestId.length && ![requestId isEqualToString:self.activeRequestId]) { return; }
    [self stopActiveRequestIfNeeded];
}

#pragma mark - Claves y modelos

- (void)handleSetKey:(NSDictionary *)body {
    NSString *provider = [self validProvider:body[@"provider"]];
    NSString *key = [body[@"key"] isKindOfClass:[NSString class]] ? body[@"key"] : @"";
    if (!provider) {
        [self injectEvent:@{@"type": @"key", @"provider": provider ?: @"", @"ok": @NO,
                            @"hasKey": @NO, @"message": @"Proveedor no válido."}];
        return;
    }
    NSError *error = nil;
    BOOL ok = [IBAIKeyStore setKey:key forProvider:provider error:&error];
    BOOL hasKey = [IBAIKeyStore hasKeyForProvider:provider];
    [self injectEvent:@{
        @"type": @"key",
        @"provider": provider,
        @"ok": @(ok),
        @"hasKey": @(hasKey),
        @"message": ok ? @"" : (error.localizedDescription ?: @"No se pudo guardar la clave.")
    }];
    NSLog(@"[IBrowse] IA: clave de %@ %@", provider, ok ? @"guardada" : @"no guardada");
}

- (void)handleDeleteKey:(NSDictionary *)body {
    NSString *provider = [self validProvider:body[@"provider"]];
    if (!provider) {
        [self injectEvent:@{@"type": @"key", @"provider": @"", @"ok": @NO,
                            @"hasKey": @NO, @"message": @"Proveedor no válido."}];
        return;
    }
    BOOL ok = [IBAIKeyStore deleteKeyForProvider:provider];
    [self injectEvent:@{
        @"type": @"key",
        @"provider": provider,
        @"ok": @(ok),
        @"hasKey": @([IBAIKeyStore hasKeyForProvider:provider]),
        @"message": ok ? @"" : @"No se pudo borrar la clave del Llavero."
    }];
    NSLog(@"[IBrowse] IA: clave de %@ %@", provider, ok ? @"borrada" : @"no borrada");
}

- (void)handleListModels:(NSDictionary *)body {
    NSString *provider = [self validProvider:body[@"provider"]];
    if (!provider) {
        [self injectEvent:@{@"type": @"models", @"provider": @"", @"ok": @NO,
                            @"models": @[], @"message": @"Proveedor no válido."}];
        return;
    }
    NSString *apiKey = [IBAIKeyStore keyForProvider:provider];
    if (apiKey.length == 0) {
        NSString *name = [IBAIClient providerDisplayName:provider];
        [self injectEvent:@{@"type": @"models", @"provider": provider, @"ok": @NO,
                            @"models": @[],
                            @"message": [NSString stringWithFormat:@"Introduce primero tu clave API de %@.", name]}];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [IBAIClient fetchModelsForProvider:provider
                                apiKey:apiKey
                            completion:^(NSArray *models, NSString *errorMessage) {
        if (!weakSelf) { return; }
        BOOL ok = errorMessage.length == 0 && models.count > 0;
        [weakSelf injectEvent:@{
            @"type": @"models",
            @"provider": provider,
            @"ok": @(ok),
            @"models": models ?: @[],
            @"message": errorMessage.length ? errorMessage :
                (models.count ? @"" : @"No se encontraron modelos compatibles.")
        }];
        NSLog(@"[IBrowse] IA: modelos de %@ -> %lu%@%@", provider, (unsigned long)models.count,
              errorMessage.length ? @" error=" : @"", errorMessage.length ? errorMessage : @"");
    }];
}

#pragma mark - Utilidades

- (NSURL *)safeWebURL:(id)value {
    if (![value isKindOfClass:[NSString class]] || [(NSString *)value length] == 0) { return nil; }
    NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *url = [NSURL URLWithString:trimmed];
    NSString *scheme = [url.scheme lowercaseString];
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) { return nil; }
    if (url.host.length == 0) { return nil; }
    return url;
}

- (void)handleOpenURL:(id)value {
    NSURL *url = [self safeWebURL:value];
    if (!url) { return; }
    if (self.onOpenURL) {
        self.onOpenURL(url);
    } else {
        [self closeTapped];
        [[UIApplication sharedApplication] openURL:url];
    }
}

- (void)handleOpenExternalURL:(id)value {
    NSURL *url = [self safeWebURL:value];
    if (!url) { return; }
    [[UIApplication sharedApplication] openURL:url];
}

- (void)handleCopy:(NSDictionary *)body {
    NSString *text = [body[@"text"] isKindOfClass:[NSString class]] ? body[@"text"] : nil;
    if (text.length == 0) {
        [self injectEvent:@{@"type": @"copied", @"ok": @NO}];
        return;
    }
    [UIPasteboard generalPasteboard].string = text;
    [self injectEvent:@{@"type": @"copied", @"ok": @YES}];
}

- (void)applicationWillResignActive:(NSNotification *)notification {
    [self.webView evaluateJavaScript:@"window.__ibAIFlush && window.__ibAIFlush();"
                  completionHandler:nil];
}

#pragma mark - Acciones

- (void)closeTapped {
    if (self.closing) { return; }
    self.closing = YES;
    [self.view endEditing:YES];
    [self stopActiveRequestIfNeeded];
    [self.webView evaluateJavaScript:@"window.__ibAIFlush && window.__ibAIFlush();"
                  completionHandler:nil];
    /* Deja que el WebView entregue el mensaje saveHistory antes de destruirlo. */
    [self performSelector:@selector(dismissChat) withObject:nil afterDelay:0.08];
}

- (void)dismissChat {
    UIViewController *presenter = self.presentingViewController;
    if (presenter) {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

#pragma mark - WKNavigationDelegate

- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = navigationAction.request.URL;
    NSString *scheme = [url.scheme lowercaseString];

    if (navigationAction.navigationType == WKNavigationTypeLinkActivated) {
        decisionHandler(WKNavigationActionPolicyCancel);
        if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
            if (self.onOpenURL) {
                self.onOpenURL(url);
            } else {
                [[UIApplication sharedApplication] openURL:url];
            }
        }
        return;
    }
    if ([scheme isEqualToString:@"file"] || [scheme isEqualToString:@"about"]) {
        decisionHandler(WKNavigationActionPolicyAllow);
        return;
    }
    decisionHandler(WKNavigationActionPolicyCancel);
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    if (!self.initialized) {
        [self sendInit];
    }
}

- (void)webView:(WKWebView *)webView
    didFailProvisionalNavigation:(WKNavigation *)navigation
                       withError:(NSError *)error {
    NSLog(@"[IBrowse] IA: fallo al cargar ai.html: %@", error.localizedDescription);
}

- (void)webView:(WKWebView *)webView
    didFailNavigation:(WKNavigation *)navigation
            withError:(NSError *)error {
    NSLog(@"[IBrowse] IA: fallo de navegación en ai.html: %@", error.localizedDescription);
}

#pragma mark - Prueba automática en dispositivo (-IBAISelfTest)

/* Solo se ejecuta si la app se lanza con -IBAISelfTest (además de -IBOpenAI
   para abrir el asistente). Recorre la interfaz real con claves de prueba no
   válidas para comprobar el Llavero, el puente JS/nativo y la conexión
   TLS/HTTP con ambos proveedores, sin tocar el historial del usuario. */

- (BOOL)isSelfTestActive {
    return [[[NSProcessInfo processInfo] arguments] containsObject:@"-IBAISelfTest"];
}

- (void)selfTestEval:(NSString *)js label:(NSString *)label {
    [self.webView evaluateJavaScript:js completionHandler:^(id result, NSError *error) {
        if (error) {
            NSLog(@"[IBrowse] IA SELFTEST %@ ERROR: %@", label, error.localizedDescription);
        } else {
            NSLog(@"[IBrowse] IA SELFTEST %@: %@", label, result ?: @"(nil)");
        }
    }];
}

- (void)selfTestLater:(NSTimeInterval)delay step:(NSInteger)step {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf selfTestRunStep:step];
    });
}

- (void)selfTestStart {
    NSString *path = [self historyPath];
    self.selftestHistoryBackup = [NSData dataWithContentsOfFile:path options:0 error:NULL];
    self.selftestHistoryHadFile = (self.selftestHistoryBackup != nil);
    self.selftestHistoryWrites = YES;
    NSLog(@"[IBrowse] IA SELFTEST inicio (historial respaldado: %@, %lu bytes)",
          self.selftestHistoryHadFile ? @"si" : @"no",
          (unsigned long)self.selftestHistoryBackup.length);
    [self selfTestLater:1.5 step:0];
}

- (void)selfTestRunStep:(NSInteger)step {
    if (![self isSelfTestActive] || self.closing) { return; }
    if (step == 0) {
        [self selfTestEval:
            @"(function(){var a=document.querySelector('#provider-seg .seg-btn.active');var m=document.getElementById('model-select');var k=document.getElementById('key-dot');var b=document.getElementById('key-banner');return 'proveedor='+(a?a.textContent:'?')+' modelo='+(m?m.value:'?')+' keyDot='+(k?k.className:'?')+' banner='+(b&&!b.hidden?b.textContent.replace(/\\s+/g,' '):'oculto');})()"
            label:@"estado inicial"];
        [self selfTestEval:
            @"(function(){document.getElementById('btn-key').click();var t=document.querySelector('#key-provider-seg [data-key-provider=\"deepseek\"]');if(t){t.click();}document.getElementById('key-input').value='sk-0000000000000000000000000000000000000000';document.getElementById('key-save').click();return 'setKey deepseek invalida';})()"
            label:@"accion 1"];
        [self selfTestLater:8.0 step:1];
    } else if (step == 1) {
        [self selfTestEval:
            @"(function(){var ks=document.getElementById('key-status');var toast=document.getElementById('toast');var s='keyStatus='+(ks?ks.textContent.replace(/\\s+/g,' '):'')+' | toast='+(toast?toast.textContent.replace(/\\s+/g,' ').slice(0,140):'');var c=document.querySelector('#key-overlay .sheet-close');if(c){c.click();}var seg=document.querySelector('#provider-seg [data-provider=\"deepseek\"]');if(seg){seg.click();}var nb=document.getElementById('btn-new');if(nb){nb.click();}var inp=document.getElementById('input');inp.value='Hola';var ev=document.createEvent('Event');ev.initEvent('input',true,true);inp.dispatchEvent(ev);document.getElementById('btn-send').click();return s+' | envio deepseek';})()"
            label:@"guardar deepseek"];
        [self selfTestLater:8.0 step:2];
    } else if (step == 2) {
        [self selfTestEval:
            @"(function(){var m=document.getElementById('messages-inner');var s='mensajes='+m.textContent.replace(/\\s+/g,' ').slice(0,320);var seg=document.querySelector('#provider-seg [data-provider=\"gemini\"]');if(seg){seg.click();}document.getElementById('btn-key').click();var t=document.querySelector('#key-provider-seg [data-key-provider=\"gemini\"]');if(t){t.click();}document.getElementById('key-input').value='AIzaSyIBrowsePruebaClaveInvalida00000000000';document.getElementById('key-save').click();return s+' | setKey gemini invalida';})()"
            label:@"envio deepseek"];
        [self selfTestLater:8.0 step:3];
    } else if (step == 3) {
        [self selfTestEval:
            @"(function(){var ks=document.getElementById('key-status');var toast=document.getElementById('toast');var s='keyStatus='+(ks?ks.textContent.replace(/\\s+/g,' '):'')+' | toast='+(toast?toast.textContent.replace(/\\s+/g,' ').slice(0,140):'');var c=document.querySelector('#key-overlay .sheet-close');if(c){c.click();}var seg=document.querySelector('#provider-seg [data-provider=\"gemini\"]');if(seg){seg.click();}var nb=document.getElementById('btn-new');if(nb){nb.click();}var inp=document.getElementById('input');inp.value='Hola';var ev=document.createEvent('Event');ev.initEvent('input',true,true);inp.dispatchEvent(ev);document.getElementById('btn-send').click();return s+' | envio gemini';})()"
            label:@"guardar gemini"];
        [self selfTestLater:8.0 step:4];
    } else if (step == 4) {
        [self selfTestEval:
            @"(function(){var m=document.getElementById('messages-inner');var s='mensajes='+m.textContent.replace(/\\s+/g,' ').slice(0,320);document.getElementById('btn-key').click();var t=document.querySelector('#key-provider-seg [data-key-provider=\"gemini\"]');if(t){t.click();}var del=document.getElementById('key-delete');del.click();del.click();return s+' | borrar gemini';})()"
            label:@"envio gemini"];
        [self selfTestLater:3.0 step:5];
    } else if (step == 5) {
        [self selfTestEval:
            @"(function(){var seg=document.querySelector('#provider-seg [data-provider=\"deepseek\"]');if(seg){seg.click();}var nb=document.getElementById('btn-new');if(nb){nb.click();}var inp=document.getElementById('input');inp.value='Prueba de detencion';var ev=document.createEvent('Event');ev.initEvent('input',true,true);inp.dispatchEvent(ev);document.getElementById('btn-send').click();return 'envio lento deepseek';})()"
            label:@"envio lento"];
        [self selfTestLater:1.4 step:50];
    } else if (step == 50) {
        [self selfTestEval:
            @"(function(){var st=document.getElementById('btn-stop');var sd=document.getElementById('btn-send');var m=document.getElementById('messages-inner');var stVis=!!st&&getComputedStyle(st).display!=='none';var sdVis=!!sd&&getComputedStyle(sd).display!=='none';var s='en curso: stopVisible='+stVis+' stopTexto='+(st?st.textContent:'')+' sendVisible='+sdVis+' texto='+m.textContent.replace(/\\s+/g,' ').replace(/^\\s+|\\s+$/g,'').slice(0,200);if(st&&!st.disabled){st.click();}return s+' | detener pulsado';})()"
            label:@"en curso"];
        [self selfTestLater:1.6 step:51];
    } else if (step == 51) {
        [self selfTestEval:
            @"(function(){var st=document.getElementById('btn-stop');var sd=document.getElementById('btn-send');var m=document.getElementById('messages-inner');var stVis=!!st&&getComputedStyle(st).display!=='none';var sdVis=!!sd&&getComputedStyle(sd).display!=='none';return 'tras detener: stopVisible='+stVis+' sendVisible='+sdVis+' enviar='+(sd?sd.textContent:'')+' texto='+m.textContent.replace(/\\s+/g,' ').replace(/^\\s+|\\s+$/g,'').slice(0,260);})()"
            label:@"tras detener"];
        [self selfTestLater:2.0 step:6];
    } else if (step == 6) {
        [self selfTestEval:
            @"(function(){var ks=document.getElementById('key-status');var s='keyStatus='+(ks?ks.textContent.replace(/\\s+/g,' '):'');var t=document.querySelector('#key-provider-seg [data-key-provider=\"deepseek\"]');if(t){t.click();}var del=document.getElementById('key-delete');del.click();del.click();return s+' | borrar deepseek';})()"
            label:@"borrar gemini"];
        [self selfTestLater:3.0 step:7];
    } else if (step == 7) {
        [self selfTestEval:
            @"(function(){var ks=document.getElementById('key-status');var s='keyStatus='+(ks?ks.textContent.replace(/\\s+/g,' '):'');var c=document.querySelector('#key-overlay .sheet-close');if(c){c.click();}return s+' | fin';})()"
            label:@"borrar deepseek"];
        BOOL ds = [IBAIKeyStore hasKeyForProvider:@"deepseek"];
        BOOL gm = [IBAIKeyStore hasKeyForProvider:@"gemini"];
        NSLog(@"[IBrowse] IA SELFTEST llavero tras limpiar: deepseek=%d gemini=%d", ds, gm);
        [self selfTestLater:1.5 step:8];
    } else if (step == 8) {
        NSString *path = [self historyPath];
        NSData *saved = [NSData dataWithContentsOfFile:path options:0 error:NULL];
        id parsed = saved ? [NSJSONSerialization JSONObjectWithData:saved options:0 error:NULL] : nil;
        NSArray *convs = [parsed isKindOfClass:[NSDictionary class]] ? parsed[@"conversations"] : nil;
        NSString *prov = [parsed isKindOfClass:[NSDictionary class]] ? parsed[@"activeProvider"] : nil;
        NSLog(@"[IBrowse] IA SELFTEST historial en disco: bytes=%lu conversaciones=%lu proveedor=%@",
              (unsigned long)saved.length,
              [convs isKindOfClass:[NSArray class]] ? (unsigned long)convs.count : 0UL,
              [prov isKindOfClass:[NSString class]] ? prov : @"?");
        [self selfTestEval:
            @"(function(){var b=document.getElementById('btn-history');if(b){b.click();}var l=document.getElementById('history-list');var s='panel historial='+(l?l.textContent.replace(/\\s+/g,' ').slice(0,260):'vacio');var c=document.querySelector('#history-overlay .sheet-close');if(c){c.click();}return s;})()"
            label:@"historial visible"];

        self.selftestHistoryWrites = NO;
        NSString *oldPath = [self historyPath];
        BOOL restored = NO;
        NSError *restoreError = nil;
        if (self.selftestHistoryHadFile) {
            restored = [self.selftestHistoryBackup writeToFile:oldPath
                                                      options:NSDataWritingAtomic
                                                        error:&restoreError];
        } else {
            restored = [[NSFileManager defaultManager] removeItemAtPath:oldPath error:NULL] ||
                       ![[NSFileManager defaultManager] fileExistsAtPath:oldPath];
        }
        NSLog(@"[IBrowse] IA SELFTEST historial restaurado=%d%@%@", restored,
              restoreError ? @" error=" : @"", restoreError ? restoreError.localizedDescription : @"");
        NSLog(@"[IBrowse] IA SELFTEST fin");
    }
}

@end
