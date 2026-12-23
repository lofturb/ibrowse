#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>

@class IBWebTab;
@class IBRemoteView;

@protocol IBWebTabDelegate <NSObject>
@optional
- (void)webTabDidStartLoading:(IBWebTab *)tab;
- (void)webTabDidFinishLoading:(IBWebTab *)tab;
- (void)webTab:(IBWebTab *)tab didFailWithError:(NSError *)error;
- (void)webTabDidUpdateTitle:(IBWebTab *)tab;
- (void)webTabDidUpdateURL:(IBWebTab *)tab;
- (void)webTabDidUpdateProgress:(IBWebTab *)tab;
- (void)webTab:(IBWebTab *)tab requestOpenURLInNewTab:(NSURL *)url;
- (void)webTab:(IBWebTab *)tab requestOpenExternalURL:(NSURL *)url;
- (void)webTab:(IBWebTab *)tab requestDownloadURL:(NSURL *)url suggestedName:(NSString *)name;
- (void)webTab:(IBWebTab *)tab requestSearch:(NSString *)query;
- (void)webTabDidRequestFocusAddress:(IBWebTab *)tab;
- (void)webTabDidRequestAIAssistant:(IBWebTab *)tab;
@end

@interface IBWebTab : NSObject

@property (nonatomic, weak) id<IBWebTabDelegate> delegate;
@property (nonatomic, weak) UIViewController *presentingViewController;

@property (nonatomic, strong, readonly) WKWebView *webView;
/* Vista activa: la web local (WKWebView) o la vista remota (IBRemoteView). */
@property (nonatomic, strong, readonly) UIView *contentView;
@property (nonatomic, strong, readonly) IBRemoteView *remoteView;
@property (nonatomic, assign, readonly, getter=isUsingRemote) BOOL usingRemote;
@property (nonatomic, copy) NSString *remoteTabId;
@property (nonatomic, copy) NSString *remoteReqId;
@property (nonatomic, assign) BOOL remoteOpening;

@property (nonatomic, strong) NSString *title;
@property (nonatomic, strong, readonly) NSURL *currentURL;
@property (nonatomic, strong, readonly) NSURL *requestedURL;
@property (nonatomic, assign, readonly) BOOL isStartPage;
@property (nonatomic, assign, readonly) BOOL loading;
@property (nonatomic, assign, readonly) double progress;

- (instancetype)initWithDelegate:(id<IBWebTabDelegate>)delegate;

- (void)loadURL:(NSURL *)url;
- (void)loadStartPage;
- (void)reload;
- (void)stopLoading;
- (void)goBack;
- (void)goForward;
- (BOOL)canGoBack;
- (BOOL)canGoForward;

- (void)refreshUserScripts;
- (void)unload;
- (void)restoreIfNeeded;

- (void)evaluateReaderWithCompletion:(void (^)(NSDictionary *result))completion;

/* Mensajes y eventos del servidor remoto (los enruta IBBrowserViewController). */
- (void)adoptRemoteTabWithId:(NSString *)tabId url:(NSURL *)url;
- (void)remoteApplyState:(NSDictionary *)message;
- (void)remoteShowError:(NSString *)message;
- (void)remoteShowNotice:(NSString *)message;
- (void)remoteConnectionFailed:(NSString *)message;
- (void)remoteShowFrame:(UIImage *)image width:(CGFloat)width height:(CGFloat)height;
- (void)remoteFocusField:(NSDictionary *)field;
- (void)remoteBlurField;
- (void)remoteTabClosedByServer;
- (void)remoteReaderResultWithReqId:(NSString *)reqId result:(NSDictionary *)result;
- (void)cancelRemoteOpenTimeout;

@end
