#import "IBRemoteView.h"
#import "IBTheme.h"
#import <QuartzCore/QuartzCore.h>

@interface IBRemoteView () <UITextFieldDelegate, UITextViewDelegate>

@property (nonatomic, strong, readwrite) UIImageView *imageView;
@property (nonatomic, assign) CGFloat remoteWidth;
@property (nonatomic, assign) CGFloat remoteHeight;
@property (nonatomic, strong) UIView *statusView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIActivityIndicatorView *activity;
@property (nonatomic, strong) UIView *inputBar;
@property (nonatomic, strong) UITextField *inputField;
@property (nonatomic, strong) UITextView *inputTextView;
@property (nonatomic, strong) UIButton *doneButton;
@property (nonatomic, assign, readwrite) BOOL inputActive;
@property (nonatomic, assign) BOOL multiline;
@property (nonatomic, assign) CGFloat scrollAccumX;
@property (nonatomic, assign) CGFloat scrollAccumY;
@property (nonatomic, assign) BOOL panValid;

@end

@implementation IBRemoteView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1.0];
        self.clipsToBounds = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                UIViewAutoresizingFlexibleHeight;

        _imageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _imageView.backgroundColor = [UIColor whiteColor];
        _imageView.contentMode = UIViewContentModeScaleAspectFit;
        _imageView.userInteractionEnabled = YES;
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                      UIViewAutoresizingFlexibleHeight;
        [self addSubview:_imageView];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleTap:)];
        tap.numberOfTapsRequired = 1;
        [_imageView addGestureRecognizer:tap];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(handlePan:)];
        pan.minimumNumberOfTouches = 1;
        pan.maximumNumberOfTouches = 1;
        [_imageView addGestureRecognizer:pan];

        [self buildStatusView];
        [self buildInputBar];
    }
    return self;
}

- (void)buildStatusView {
    self.statusView = [[UIView alloc] initWithFrame:CGRectZero];
    self.statusView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.88];
    self.statusView.layer.cornerRadius = 12.0;
    self.statusView.clipsToBounds = YES;
    self.statusView.hidden = YES;
    [self addSubview:self.statusView];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.textColor = [UIColor whiteColor];
    self.statusLabel.font = [IBTheme mediumFontOfSize:15.0];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    [self.statusView addSubview:self.statusLabel];

    self.activity = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.activity.hidesWhenStopped = YES;
    [self.statusView addSubview:self.activity];
}

- (void)buildInputBar {
    self.inputBar = [[UIView alloc] initWithFrame:CGRectZero];
    self.inputBar.backgroundColor = [UIColor colorWithWhite:0.97 alpha:1.0];
    self.inputBar.layer.borderWidth = 1.0;
    self.inputBar.layer.borderColor = [IBTheme chromeBorder].CGColor;
    self.inputBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.inputBar.hidden = YES;
    [self addSubview:self.inputBar];

    self.inputField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.inputField.borderStyle = UITextBorderStyleRoundedRect;
    self.inputField.font = [IBTheme fontOfSize:15.0];
    self.inputField.textColor = [IBTheme text];
    self.inputField.tintColor = [IBTheme accent];
    self.inputField.placeholder = @"Escribe aquí";
    self.inputField.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    self.inputField.autocorrectionType = UITextAutocorrectionTypeDefault;
    self.inputField.spellCheckingType = UITextSpellCheckingTypeDefault;
    self.inputField.returnKeyType = UIReturnKeyGo;
    self.inputField.enablesReturnKeyAutomatically = NO;
    self.inputField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.inputField.delegate = self;
    [self.inputField addTarget:self
                        action:@selector(textFieldChanged:)
              forControlEvents:UIControlEventEditingChanged];
    [self.inputBar addSubview:self.inputField];

    self.inputTextView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.inputTextView.font = [IBTheme fontOfSize:15.0];
    self.inputTextView.textColor = [IBTheme text];
    self.inputTextView.tintColor = [IBTheme accent];
    self.inputTextView.backgroundColor = [UIColor whiteColor];
    self.inputTextView.layer.cornerRadius = 7.0;
    self.inputTextView.layer.borderWidth = 1.0;
    self.inputTextView.layer.borderColor = [IBTheme chromeBorder].CGColor;
    self.inputTextView.textContainerInset = UIEdgeInsetsMake(6.0, 4.0, 6.0, 4.0);
    self.inputTextView.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    self.inputTextView.autocorrectionType = UITextAutocorrectionTypeDefault;
    self.inputTextView.delegate = self;
    self.inputTextView.hidden = YES;
    [self.inputBar addSubview:self.inputTextView];

    self.doneButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.doneButton setTitle:@"Listo" forState:UIControlStateNormal];
    [self.doneButton setTitleColor:[IBTheme accent] forState:UIControlStateNormal];
    self.doneButton.titleLabel.font = [IBTheme mediumFontOfSize:15.0];
    [self.doneButton addTarget:self
                        action:@selector(doneTapped)
              forControlEvents:UIControlEventTouchUpInside];
    [self.inputBar addSubview:self.doneButton];
}

#pragma mark - Fotogramas y estado

- (void)setImage:(UIImage *)image width:(CGFloat)width height:(CGFloat)height {
    if (!image) { return; }
    self.imageView.image = image;
    if (width > 0 && height > 0) {
        self.remoteWidth = width;
        self.remoteHeight = height;
    }
    [self hideStatus];
}

- (void)showStatus:(NSString *)text {
    self.statusLabel.text = text.length ? text : @"Conectando con el PC…";
    self.statusView.hidden = NO;
    [self.activity startAnimating];
    [self bringSubviewToFront:self.statusView];
    if (!self.inputBar.hidden) {
        [self bringSubviewToFront:self.inputBar];
    }
    [self setNeedsLayout];
}

- (void)hideStatus {
    self.statusView.hidden = YES;
    [self.activity stopAnimating];
}

- (void)reset {
    self.imageView.image = nil;
    self.remoteWidth = 0;
    self.remoteHeight = 0;
    [self hideStatus];
    [self hideInput];
}

#pragma mark - Disposición

- (CGRect)displayRect {
    CGFloat viewWidth = self.bounds.size.width;
    CGFloat viewHeight = self.bounds.size.height;
    if (self.remoteWidth <= 0 || self.remoteHeight <= 0 ||
        viewWidth <= 0 || viewHeight <= 0) {
        return self.bounds;
    }
    CGFloat scale = MIN(viewWidth / self.remoteWidth, viewHeight / self.remoteHeight);
    CGFloat width = self.remoteWidth * scale;
    CGFloat height = self.remoteHeight * scale;
    return CGRectMake((viewWidth - width) / 2.0,
                      (viewHeight - height) / 2.0,
                      width, height);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.imageView.frame = self.bounds;

    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;

    if (!self.inputBar.hidden) {
        self.inputBar.frame = CGRectMake(0, 0, width, 44.0);
        CGFloat doneWidth = 62.0;
        CGRect fieldFrame = CGRectMake(8.0, 6.0,
                                       MAX(60.0, width - doneWidth - 20.0), 32.0);
        self.inputField.frame = fieldFrame;
        self.inputTextView.frame = fieldFrame;
        self.doneButton.frame = CGRectMake(width - doneWidth - 4.0, 4.0,
                                           doneWidth, 36.0);
    }

    if (!self.statusView.hidden) {
        CGFloat maxWidth = MIN(360.0, MAX(160.0, width - 60.0));
        CGSize labelSize = [self.statusLabel sizeThatFits:
            CGSizeMake(maxWidth - 32.0, 200.0)];
        CGFloat boxWidth = MAX(160.0, MIN(maxWidth, labelSize.width + 32.0));
        CGFloat boxHeight = labelSize.height + 54.0;
        self.statusView.frame = CGRectMake((width - boxWidth) / 2.0,
                                           (height - boxHeight) / 2.0,
                                           boxWidth, boxHeight);
        self.statusLabel.frame = CGRectMake(16.0, 12.0,
                                            boxWidth - 32.0, labelSize.height);
        self.activity.frame = CGRectMake((boxWidth - 20.0) / 2.0,
                                         boxHeight - 30.0, 20.0, 20.0);
    }
}

#pragma mark - Toques y desplazamiento

- (CGPoint)remotePointForViewPoint:(CGPoint)point {
    CGRect rect = [self displayRect];
    if (rect.size.width <= 0 || rect.size.height <= 0) { return CGPointZero; }
    CGFloat x = (point.x - rect.origin.x) / rect.size.width * self.remoteWidth;
    CGFloat y = (point.y - rect.origin.y) / rect.size.height * self.remoteHeight;
    x = MAX(0.0, MIN(self.remoteWidth - 1.0, x));
    y = MAX(0.0, MIN(self.remoteHeight - 1.0, y));
    return CGPointMake(x, y);
}

- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (self.remoteWidth <= 0 || self.remoteHeight <= 0) { return; }
    CGRect rect = [self displayRect];
    CGPoint point = [tap locationInView:self];
    if (!CGRectContainsPoint(rect, point)) { return; }
    CGPoint remote = [self remotePointForViewPoint:point];
    if ([self.delegate respondsToSelector:@selector(remoteView:didTapAtX:y:)]) {
        [self.delegate remoteView:self didTapAtX:remote.x y:remote.y];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (self.remoteWidth <= 0 || self.remoteHeight <= 0) { return; }
    CGRect rect = [self displayRect];
    if (rect.size.width <= 0 || rect.size.height <= 0) { return; }

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.panValid = CGRectContainsPoint(rect, [pan locationInView:self]);
        self.scrollAccumX = 0.0;
        self.scrollAccumY = 0.0;
    }
    if (!self.panValid) { return; }

    CGPoint translation = [pan translationInView:self];
    [pan setTranslation:CGPointZero inView:self];

    CGFloat scaleX = self.remoteWidth / rect.size.width;
    CGFloat scaleY = self.remoteHeight / rect.size.height;
    // Arrastrar el dedo hacia arriba desplaza la pagina hacia abajo.
    self.scrollAccumX += -translation.x * scaleX;
    self.scrollAccumY += -translation.y * scaleY;
    NSInteger dx = (NSInteger)self.scrollAccumX;
    NSInteger dy = (NSInteger)self.scrollAccumY;
    self.scrollAccumX -= (CGFloat)dx;
    self.scrollAccumY -= (CGFloat)dy;
    if (dx == 0 && dy == 0) { return; }

    CGPoint point = [pan locationInView:self];
    if (point.x < CGRectGetMinX(rect)) { point.x = CGRectGetMinX(rect); }
    if (point.x > CGRectGetMaxX(rect) - 1.0) { point.x = CGRectGetMaxX(rect) - 1.0; }
    if (point.y < CGRectGetMinY(rect)) { point.y = CGRectGetMinY(rect); }
    if (point.y > CGRectGetMaxY(rect) - 1.0) { point.y = CGRectGetMaxY(rect) - 1.0; }
    CGPoint remote = [self remotePointForViewPoint:point];
    if ([self.delegate respondsToSelector:@selector(remoteView:didScrollAtX:y:dx:dy:)]) {
        [self.delegate remoteView:self didScrollAtX:remote.x y:remote.y
                               dx:(CGFloat)dx dy:(CGFloat)dy];
    }
}

#pragma mark - Entrada de texto

- (void)showField:(NSDictionary *)field {
    if (![field isKindOfClass:[NSDictionary class]]) { return; }

    BOOL multiline = [field[@"multiline"] boolValue];
    NSString *value = [field[@"value"] isKindOfClass:[NSString class]]
        ? field[@"value"] : @"";
    NSString *placeholder = [field[@"placeholder"] isKindOfClass:[NSString class]]
        ? field[@"placeholder"] : @"";
    NSString *label = [field[@"label"] isKindOfClass:[NSString class]]
        ? field[@"label"] : @"";
    if (placeholder.length == 0) { placeholder = label; }
    if (placeholder.length == 0) { placeholder = @"Escribe aquí"; }
    NSString *type = [field[@"type"] isKindOfClass:[NSString class]]
        ? [field[@"type"] lowercaseString] : @"text";

    self.multiline = multiline;
    self.inputActive = YES;
    self.inputBar.hidden = NO;
    self.inputField.hidden = multiline;
    self.inputTextView.hidden = !multiline;
    [self bringSubviewToFront:self.inputBar];

    if (multiline) {
        [self.inputField resignFirstResponder];
        self.inputTextView.text = value;
        [self.inputTextView becomeFirstResponder];
    } else {
        [self.inputTextView resignFirstResponder];
        self.inputField.text = value;
        self.inputField.placeholder = placeholder;
        self.inputField.secureTextEntry = [type isEqualToString:@"password"];
        self.inputField.autocapitalizationType = UITextAutocapitalizationTypeSentences;
        self.inputField.autocorrectionType = UITextAutocorrectionTypeDefault;
        self.inputField.spellCheckingType = UITextSpellCheckingTypeDefault;
        self.inputField.keyboardType = UIKeyboardTypeDefault;
        self.inputField.returnKeyType = UIReturnKeyGo;

        if ([type isEqualToString:@"email"]) {
            self.inputField.keyboardType = UIKeyboardTypeEmailAddress;
            self.inputField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            self.inputField.autocorrectionType = UITextAutocorrectionTypeNo;
            self.inputField.spellCheckingType = UITextSpellCheckingTypeNo;
        } else if ([type isEqualToString:@"url"]) {
            self.inputField.keyboardType = UIKeyboardTypeURL;
            self.inputField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            self.inputField.autocorrectionType = UITextAutocorrectionTypeNo;
            self.inputField.spellCheckingType = UITextSpellCheckingTypeNo;
        } else if ([type isEqualToString:@"number"] || [type isEqualToString:@"tel"]) {
            self.inputField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
            self.inputField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            self.inputField.autocorrectionType = UITextAutocorrectionTypeNo;
            self.inputField.spellCheckingType = UITextSpellCheckingTypeNo;
        } else if ([type isEqualToString:@"password"]) {
            self.inputField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            self.inputField.autocorrectionType = UITextAutocorrectionTypeNo;
            self.inputField.spellCheckingType = UITextSpellCheckingTypeNo;
        } else if ([type isEqualToString:@"search"]) {
            self.inputField.keyboardType = UIKeyboardTypeWebSearch;
            self.inputField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            self.inputField.autocorrectionType = UITextAutocorrectionTypeNo;
            self.inputField.spellCheckingType = UITextSpellCheckingTypeNo;
            self.inputField.returnKeyType = UIReturnKeySearch;
        }

        [self.inputField becomeFirstResponder];
    }
    [self setNeedsLayout];
}

- (void)hideInput {
    if (self.inputField.isFirstResponder) { [self.inputField resignFirstResponder]; }
    if (self.inputTextView.isFirstResponder) { [self.inputTextView resignFirstResponder]; }
    self.inputActive = NO;
    if (!self.inputBar.hidden) {
        self.inputBar.hidden = YES;
        [self setNeedsLayout];
    }
}

- (void)textFieldChanged:(UITextField *)textField {
    if ([self.delegate respondsToSelector:@selector(remoteView:didChangeText:)]) {
        [self.delegate remoteView:self didChangeText:textField.text ?: @""];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if ([self.delegate respondsToSelector:@selector(remoteView:didPressKey:)]) {
        [self.delegate remoteView:self didPressKey:@"Enter"];
    }
    return NO;
}

- (void)textViewDidChange:(UITextView *)textView {
    if ([self.delegate respondsToSelector:@selector(remoteView:didChangeText:)]) {
        [self.delegate remoteView:self didChangeText:textView.text ?: @""];
    }
}

- (void)doneTapped {
    [self hideInput];
    if ([self.delegate respondsToSelector:@selector(remoteViewDidRequestBlur:)]) {
        [self.delegate remoteViewDidRequestBlur:self];
    }
}

@end
