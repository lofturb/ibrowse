#import "IBRemoteSession.h"
#import <CFNetwork/CFNetwork.h>
#import <math.h>

static const NSUInteger IBKRemoteMaxFrameLength = 16 * 1024 * 1024;

@interface IBRemoteSession () <NSStreamDelegate>

@property (nonatomic, assign, readwrite, getter=isReady) BOOL ready;
@property (nonatomic, assign, readwrite, getter=isConnecting) BOOL connecting;
@property (nonatomic, strong) NSInputStream *inputStream;
@property (nonatomic, strong) NSOutputStream *outputStream;
@property (nonatomic, strong) NSMutableData *readBuffer;
@property (nonatomic, strong) NSMutableData *writeBuffer;
@property (nonatomic, strong) NSMutableArray *pendingCommands;
@property (nonatomic, copy) NSString *host;
@property (nonatomic, assign) NSInteger port;
@property (nonatomic, assign) BOOL inputOpen;
@property (nonatomic, assign) BOOL outputOpen;
@property (nonatomic, assign) BOOL streamsOpen;
@property (nonatomic, assign) BOOL helloSent;
@property (nonatomic, assign) NSInteger sentWidth;
@property (nonatomic, assign) NSInteger sentHeight;

@end

@implementation IBRemoteSession

+ (instancetype)sharedSession {
    static IBRemoteSession *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[IBRemoteSession alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _viewportWidth = 768;
        _viewportHeight = 920;
        _readBuffer = [NSMutableData data];
        _writeBuffer = [NSMutableData data];
        _pendingCommands = [NSMutableArray array];
    }
    return self;
}

#pragma mark - Conexión

- (void)connectToHost:(NSString *)host port:(NSInteger)port {
    if (host.length == 0 || port <= 0 || port > 65535) {
        [self notifyFailure:@"La dirección del servidor remoto no es válida."];
        return;
    }
    if ((self.ready || self.connecting) &&
        [self.host isEqualToString:host] && self.port == port) {
        return;
    }

    [self closeStreamsSilently];
    self.host = host;
    self.port = port;
    self.connecting = YES;

    CFReadStreamRef readStream = NULL;
    CFWriteStreamRef writeStream = NULL;
    CFStreamCreatePairWithSocketToHost(kCFAllocatorDefault,
                                       (__bridge CFStringRef)host,
                                       (UInt32)port,
                                       &readStream, &writeStream);
    if (!readStream || !writeStream) {
        if (readStream) { CFRelease(readStream); }
        if (writeStream) { CFRelease(writeStream); }
        [self closeStreamsSilently];
        [self notifyFailure:[NSString stringWithFormat:
            @"No se pudo crear la conexión con el PC (%@:%ld).", host, (long)port]];
        return;
    }

    NSInputStream *input = (__bridge_transfer NSInputStream *)readStream;
    NSOutputStream *output = (__bridge_transfer NSOutputStream *)writeStream;
    CFReadStreamSetProperty((__bridge CFReadStreamRef)input,
                            kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
    CFWriteStreamSetProperty((__bridge CFWriteStreamRef)output,
                             kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);

    input.delegate = self;
    output.delegate = self;
    [input scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [output scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.inputStream = input;
    self.outputStream = output;
    [input open];
    [output open];
}

- (void)disconnect {
    [self closeStreamsSilently];
}

- (void)closeStreamsSilently {
    if (self.inputStream) {
        self.inputStream.delegate = nil;
        [self.inputStream removeFromRunLoop:[NSRunLoop mainRunLoop]
                                    forMode:NSRunLoopCommonModes];
        [self.inputStream close];
        self.inputStream = nil;
    }
    if (self.outputStream) {
        self.outputStream.delegate = nil;
        [self.outputStream removeFromRunLoop:[NSRunLoop mainRunLoop]
                                     forMode:NSRunLoopCommonModes];
        [self.outputStream close];
        self.outputStream = nil;
    }
    self.inputOpen = NO;
    self.outputOpen = NO;
    self.streamsOpen = NO;
    self.helloSent = NO;
    self.ready = NO;
    self.connecting = NO;
    self.host = nil;
    self.port = 0;
    self.sentWidth = 0;
    self.sentHeight = 0;
    [self.readBuffer setLength:0];
    [self.writeBuffer setLength:0];
    [self.pendingCommands removeAllObjects];
}

- (void)notifyFailure:(NSString *)message {
    NSString *text = message.length ? message : @"No se pudo conectar con el PC.";
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        IBRemoteSession *strong = weakSelf;
        if (!strong) { return; }
        if ([strong.delegate respondsToSelector:@selector(remoteSession:didFailWithError:)]) {
            [strong.delegate remoteSession:strong didFailWithError:text];
        }
    });
}

- (void)notifyDisconnect {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        IBRemoteSession *strong = weakSelf;
        if (!strong) { return; }
        if ([strong.delegate respondsToSelector:@selector(remoteSessionDidDisconnect:)]) {
            [strong.delegate remoteSessionDidDisconnect:strong];
        }
    });
}

- (void)failWithMessage:(NSString *)message {
    BOOL wasReady = self.ready;
    [self closeStreamsSilently];
    if (wasReady) {
        [self notifyDisconnect];
    } else {
        [self notifyFailure:message];
    }
}

- (void)resizeToWidth:(NSInteger)width height:(NSInteger)height {
    width = MAX(320, MIN(1600, width));
    height = MAX(240, MIN(2000, height));
    if (width == self.viewportWidth && height == self.viewportHeight) {
        return;
    }
    self.viewportWidth = width;
    self.viewportHeight = height;
    if (self.streamsOpen &&
        (width != self.sentWidth || height != self.sentHeight)) {
        self.sentWidth = width;
        self.sentHeight = height;
        [self sendCommand:@{ @"t": @"resize",
                             @"width": @(width),
                             @"height": @(height) }];
    }
}

#pragma mark - NSStreamDelegate

- (void)stream:(NSStream *)aStream handleEvent:(NSStreamEvent)eventCode {
    switch (eventCode) {
        case NSStreamEventOpenCompleted:
            if (aStream == self.inputStream) {
                self.inputOpen = YES;
            } else if (aStream == self.outputStream) {
                self.outputOpen = YES;
            }
            [self sendHelloIfNeeded];
            break;

        case NSStreamEventHasSpaceAvailable:
            if (aStream == self.outputStream) {
                [self flushWriteBuffer];
            }
            break;

        case NSStreamEventHasBytesAvailable:
            if (aStream == self.inputStream) {
                [self readAvailableBytes];
            }
            break;

        case NSStreamEventErrorOccurred: {
            if (!self.ready && !self.connecting) { break; }
            NSError *streamError = aStream.streamError ?: self.inputStream.streamError
                ?: self.outputStream.streamError;
            NSString *host = self.host ?: @"";
            NSInteger port = self.port;
            BOOL wasReady = self.ready;
            [self closeStreamsSilently];
            if (wasReady) {
                [self notifyDisconnect];
            } else {
                NSString *detail = streamError.localizedDescription;
                NSString *message = [NSString stringWithFormat:
                    @"No se pudo conectar con el PC (%@:%ld). Comprueba que el servidor "
                     "remoto esté encendido y que el iPad y el PC estén en la misma red WiFi.",
                    host, (long)port];
                if (detail.length) {
                    message = [NSString stringWithFormat:@"%@ (%@)", message, detail];
                }
                [self notifyFailure:message];
            }
            break;
        }

        case NSStreamEventEndEncountered: {
            if (!self.ready && !self.connecting) { break; }
            NSString *host = self.host ?: @"";
            NSInteger port = self.port;
            BOOL wasReady = self.ready;
            [self closeStreamsSilently];
            if (wasReady) {
                [self notifyDisconnect];
            } else {
                [self notifyFailure:[NSString stringWithFormat:
                    @"El PC cerró la conexión (%@:%ld) antes de estar listo.", host, (long)port]];
            }
            break;
        }

        default:
            break;
    }
}

- (void)sendHelloIfNeeded {
    if (self.helloSent || !self.inputOpen || !self.outputOpen) { return; }
    if (!self.inputStream || !self.outputStream) { return; }
    self.helloSent = YES;
    self.streamsOpen = YES;

    self.sentWidth = self.viewportWidth;
    self.sentHeight = self.viewportHeight;
    [self enqueueJSON:@{ @"t": @"hello",
                         @"deviceId": @"ibrowse-ios",
                         @"width": @(self.viewportWidth),
                         @"height": @(self.viewportHeight) }];

    NSArray *pending = [self.pendingCommands copy];
    [self.pendingCommands removeAllObjects];
    for (NSDictionary *command in pending) {
        [self enqueueJSON:command];
    }
}

#pragma mark - Lectura

- (void)readAvailableBytes {
    uint8_t temp[32768];
    while (self.inputStream && [self.inputStream hasBytesAvailable]) {
        NSInteger count = [self.inputStream read:temp maxLength:sizeof(temp)];
        if (count > 0) {
            [self.readBuffer appendBytes:temp length:(NSUInteger)count];
        } else if (count < 0) {
            NSError *error = self.inputStream.streamError;
            [self failWithMessage:[NSString stringWithFormat:
                @"Se perdió la conexión con el PC.%@",
                error.localizedDescription.length
                    ? [NSString stringWithFormat:@" (%@)", error.localizedDescription] : @""]];
            return;
        } else {
            break;
        }
        if (self.readBuffer.length > IBKRemoteMaxFrameLength + 32) {
            [self failWithMessage:@"El servidor remoto envió una trama demasiado grande."];
            return;
        }
        [self parseFrames];
        if (!self.inputStream) { return; }
    }
}

- (void)parseFrames {
    while (self.readBuffer.length >= 5 && self.inputStream) {
        const uint8_t *bytes = (const uint8_t *)self.readBuffer.bytes;
        uint32_t length = ((uint32_t)bytes[0] << 24) |
                          ((uint32_t)bytes[1] << 16) |
                          ((uint32_t)bytes[2] << 8) |
                          (uint32_t)bytes[3];
        uint8_t type = bytes[4];
        if (length < 1 || length > IBKRemoteMaxFrameLength) {
            [self failWithMessage:@"El servidor remoto envió una trama no válida."];
            return;
        }
        NSUInteger total = 4 + (NSUInteger)length;
        if (self.readBuffer.length < total) { break; }

        NSData *payload = [self.readBuffer subdataWithRange:NSMakeRange(5, length - 1)];
        [self.readBuffer replaceBytesInRange:NSMakeRange(0, total)
                                   withBytes:NULL length:0];

        @autoreleasepool {
            if (type == 1) {
                [self handleJSONPayload:payload];
            } else if (type == 2) {
                [self handleFramePayload:payload];
            }
        }
        if (!self.inputStream) { return; }
    }
}

- (void)handleJSONPayload:(NSData *)payload {
    NSError *error = nil;
    id object = [NSJSONSerialization JSONObjectWithData:payload options:0 error:&error];
    if (![object isKindOfClass:[NSDictionary class]]) { return; }
    NSDictionary *message = (NSDictionary *)object;
    NSString *type = message[@"t"];
    if (![type isKindOfClass:[NSString class]]) { return; }

    if ([type isEqualToString:@"welcome"]) {
        self.connecting = NO;
        self.ready = YES;
        if ([self.delegate respondsToSelector:@selector(remoteSessionDidBecomeReady:)]) {
            [self.delegate remoteSessionDidBecomeReady:self];
        }
        return;
    }
    if ([type isEqualToString:@"pong"]) { return; }
    if ([self.delegate respondsToSelector:@selector(remoteSession:didReceiveMessage:)]) {
        [self.delegate remoteSession:self didReceiveMessage:message];
    }
}

- (void)handleFramePayload:(NSData *)payload {
    if (payload.length < 4) { return; }
    const uint8_t *bytes = (const uint8_t *)payload.bytes;
    uint32_t metaLength = ((uint32_t)bytes[0] << 24) |
                          ((uint32_t)bytes[1] << 16) |
                          ((uint32_t)bytes[2] << 8) |
                          (uint32_t)bytes[3];
    if (metaLength == 0 || 4 + (NSUInteger)metaLength > payload.length) { return; }

    NSData *metaData = [payload subdataWithRange:NSMakeRange(4, metaLength)];
    NSError *error = nil;
    id metaObject = [NSJSONSerialization JSONObjectWithData:metaData options:0 error:&error];
    if (![metaObject isKindOfClass:[NSDictionary class]]) { return; }
    NSDictionary *meta = (NSDictionary *)metaObject;
    NSString *tabId = meta[@"tabId"];
    if (![tabId isKindOfClass:[NSString class]] || tabId.length == 0) { return; }

    NSData *jpeg = [payload subdataWithRange:
        NSMakeRange(4 + (NSUInteger)metaLength,
                    payload.length - 4 - (NSUInteger)metaLength)];
    if (jpeg.length == 0) { return; }

    UIImage *image = [[UIImage alloc] initWithData:jpeg scale:1.0];
    if (!image) { return; }
    CGFloat width = [meta[@"w"] doubleValue];
    CGFloat height = [meta[@"h"] doubleValue];
    if ([self.delegate respondsToSelector:
            @selector(remoteSession:didReceiveImage:width:height:forTabId:)]) {
        [self.delegate remoteSession:self didReceiveImage:image
                               width:width height:height forTabId:tabId];
    }
}

#pragma mark - Escritura

- (void)enqueueJSON:(NSDictionary *)object {
    if (!object) { return; }
    NSError *error = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:object options:0 error:&error];
    if (!body) { return; }
    uint32_t length = (uint32_t)(body.length + 1);
    uint8_t header[5];
    header[0] = (uint8_t)((length >> 24) & 0xFF);
    header[1] = (uint8_t)((length >> 16) & 0xFF);
    header[2] = (uint8_t)((length >> 8) & 0xFF);
    header[3] = (uint8_t)(length & 0xFF);
    header[4] = 1;
    [self.writeBuffer appendBytes:header length:5];
    [self.writeBuffer appendData:body];
    [self flushWriteBuffer];
}

- (void)flushWriteBuffer {
    if (!self.streamsOpen || !self.outputStream) { return; }
    while (self.writeBuffer.length > 0 && self.outputStream) {
        if (![self.outputStream hasSpaceAvailable]) { return; }
        NSInteger written = [self.outputStream write:(const uint8_t *)self.writeBuffer.bytes
                                           maxLength:(NSInteger)self.writeBuffer.length];
        if (written < 0) {
            NSError *error = self.outputStream.streamError;
            [self failWithMessage:[NSString stringWithFormat:
                @"Se perdió la conexión con el PC.%@",
                error.localizedDescription.length
                    ? [NSString stringWithFormat:@" (%@)", error.localizedDescription] : @""]];
            return;
        }
        if (written == 0) { return; }
        [self.writeBuffer replaceBytesInRange:NSMakeRange(0, (NSUInteger)written)
                                    withBytes:NULL length:0];
    }
}

#pragma mark - Comandos

- (void)sendCommand:(NSDictionary *)command {
    if (!command) { return; }
    NSDictionary *copy = [command copy];
    if (self.streamsOpen) {
        [self enqueueJSON:copy];
    } else if (self.connecting) {
        [self.pendingCommands addObject:copy];
    }
}

- (void)openURL:(NSString *)url reqId:(NSString *)reqId {
    if (url.length == 0) { return; }
    [self sendCommand:@{ @"t": @"open",
                         @"reqId": reqId ?: @"",
                         @"url": url }];
}

- (void)selectTab:(NSString *)tabId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"selectTab", @"tabId": tabId }];
}

- (void)closeTab:(NSString *)tabId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"closeTab", @"tabId": tabId }];
}

- (void)navigateTab:(NSString *)tabId toURL:(NSString *)url {
    if (tabId.length == 0 || url.length == 0) { return; }
    [self sendCommand:@{ @"t": @"navigate", @"tabId": tabId, @"url": url }];
}

- (void)backTab:(NSString *)tabId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"back", @"tabId": tabId }];
}

- (void)forwardTab:(NSString *)tabId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"forward", @"tabId": tabId }];
}

- (void)reloadTab:(NSString *)tabId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"reload", @"tabId": tabId }];
}

- (void)stopTab:(NSString *)tabId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"stop", @"tabId": tabId }];
}

- (void)tapTab:(NSString *)tabId x:(CGFloat)x y:(CGFloat)y {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"tap", @"tabId": tabId,
                         @"x": @((NSInteger)llround(x)),
                         @"y": @((NSInteger)llround(y)) }];
}

- (void)scrollTab:(NSString *)tabId x:(CGFloat)x y:(CGFloat)y
               dx:(CGFloat)dx dy:(CGFloat)dy {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"scroll", @"tabId": tabId,
                         @"x": @((NSInteger)llround(x)),
                         @"y": @((NSInteger)llround(y)),
                         @"dx": @((NSInteger)llround(dx)),
                         @"dy": @((NSInteger)llround(dy)) }];
}

- (void)textTab:(NSString *)tabId value:(NSString *)value {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"text", @"tabId": tabId,
                         @"value": value ?: @"" }];
}

- (void)keyTab:(NSString *)tabId key:(NSString *)key {
    if (tabId.length == 0 || key.length == 0) { return; }
    [self sendCommand:@{ @"t": @"key", @"tabId": tabId, @"key": key }];
}

- (void)blurTab:(NSString *)tabId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"blur", @"tabId": tabId }];
}

- (void)readerTab:(NSString *)tabId reqId:(NSString *)reqId {
    if (tabId.length == 0) { return; }
    [self sendCommand:@{ @"t": @"reader", @"tabId": tabId,
                         @"reqId": reqId ?: @"" }];
}

@end
