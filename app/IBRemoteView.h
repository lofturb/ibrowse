#import <UIKit/UIKit.h>

@class IBRemoteView;

@protocol IBRemoteViewDelegate <NSObject>
@optional
- (void)remoteView:(IBRemoteView *)view didTapAtX:(CGFloat)x y:(CGFloat)y;
- (void)remoteView:(IBRemoteView *)view didScrollAtX:(CGFloat)x y:(CGFloat)y
                dx:(CGFloat)dx dy:(CGFloat)dy;
- (void)remoteView:(IBRemoteView *)view didChangeText:(NSString *)text;
- (void)remoteView:(IBRemoteView *)view didPressKey:(NSString *)key;
- (void)remoteViewDidRequestBlur:(IBRemoteView *)view;
@end

/*
 * Vista que muestra los fotogramas JPEG enviados por el PC y traduce
 * toques, desplazamientos y texto al protocolo IBRP.
 */
@interface IBRemoteView : UIView

@property (nonatomic, weak) id<IBRemoteViewDelegate> delegate;
@property (nonatomic, strong, readonly) UIImageView *imageView;
@property (nonatomic, assign, readonly) BOOL inputActive;

- (void)setImage:(UIImage *)image width:(CGFloat)width height:(CGFloat)height;
- (void)showStatus:(NSString *)text;
- (void)hideStatus;
- (void)reset;
- (void)showField:(NSDictionary *)field;
- (void)hideInput;

@end
