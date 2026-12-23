#import <UIKit/UIKit.h>

/* Modal a pantalla completa con el cliente de IA (DeepSeek y Gemini).
   La interfaz es HTML/CSS/JS local y la red se hace con IBAIClient. */
@interface IBAIChatViewController : UIViewController

/* Al tocar un enlace de una respuesta: IBrowse cierra el modal y lo abre
   en una pestaña nueva. */
@property (nonatomic, copy) void (^onOpenURL)(NSURL *url);

@end
