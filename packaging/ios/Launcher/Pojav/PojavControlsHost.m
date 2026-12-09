// The part of PojavLauncher iOS's SurfaceViewController that owns its custom controls, adapted to sit
// over Horizon's game view: loading the control map (loadCustomControls), showing the buttons for a
// menu or for play (updateControlHiddenState) and running them (executebtn and its callers).
// Adapted from PojavLauncher iOS (GPL-3.0), Natives/SurfaceViewController.m at
// 1eeab5c1ee6f80991e09cc411054419374852cff. See THIRD_PARTY_NOTICES.md.
#import <UIKit/UIKit.h>
#import "ControlButton.h"
#import "ControlDrawer.h"
#import "ControlLayout.h"
#import "ControlSubButton.h"
#import "CustomControlsUtils.h"
#import "PojavShim.h"

extern void horizon_pojav_key(int32_t code, bool down);
extern void horizon_pojav_release_all(void);

@interface PojavControlsHost : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, strong) ControlLayout *ctrlView;
@property(nonatomic, strong) NSMutableArray<ControlButton *> *swipeableButtons;
@property(nonatomic, weak) ControlButton *swipingButton;
@property(nonatomic, strong) UIImpactFeedbackGenerator *lightHaptic;
@property(nonatomic, assign) BOOL toggleHidden;
@property(nonatomic, assign) BOOL grabbing;
@property(nonatomic, assign) CGRect laidOutIn;
@end

@implementation PojavControlsHost

- (instancetype)init {
    if ((self = [super init])) {
        _swipeableButtons = [NSMutableArray new];
        _lightHaptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    }
    return self;
}

/// The control maps live in the app's Documents, where Pojav's own layouts can be dropped with Files.
static void preparePojavHome(void) {
    if (getenv("POJAV_HOME")) return;
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSString *home = [documents URLByAppendingPathComponent:@"pojav-controls"].path;
    [NSFileManager.defaultManager createDirectoryAtPath:[home stringByAppendingPathComponent:@"controlmap"]
                            withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("POJAV_HOME", home.fileSystemRepresentation, 1);
}

static CGRect safeArea(UIView *view) {
    return UIEdgeInsetsInsetRect(view.bounds, view.safeAreaInsets);
}

- (void)attachToView:(UIView *)view {
    if (self.ctrlView.superview == view) return;
    [self detach];
    preparePojavHome();
    generateAndSaveDefaultControl();
    self.ctrlView = [[ControlLayout alloc] initWithFrame:safeArea(view)];
    self.laidOutIn = view.bounds;
    [view addSubview:self.ctrlView];
    [self loadCustomControls];
}

- (void)detach {
    [self releaseAll];
    [self.ctrlView removeFromSuperview];
    self.ctrlView = nil;
    [self.swipeableButtons removeAllObjects];
}

/// Called each frame the bridge polls: follows rotation and size changes of the game view.
- (void)relayout {
    UIView *view = self.ctrlView.superview;
    if (!view || CGRectEqualToRect(view.bounds, self.laidOutIn)) return;
    self.laidOutIn = view.bounds;
    self.ctrlView.frame = safeArea(view);
    [self.ctrlView.subviews makeObjectsPerformSelector:@selector(update)];
}

- (void)setPlaying:(NSNumber *)playing {
    BOOL grabbing = playing.boolValue;
    if (grabbing == self.grabbing) return;
    self.grabbing = isGrabbing = grabbing;
    [self updateControlHiddenState:self.toggleHidden];
}

- (void)loadCustomControls {
    [self.swipeableButtons removeAllObjects];
    NSString *controlFile = getPrefObject(@"control.default_ctrl") ?: @"default.json";
    [self.ctrlView loadControlFile:controlFile];

    for (ControlButton *button in self.ctrlView.subviews) {
        BOOL isSwipeable = [button.properties[@"isSwipeable"] boolValue];

        button.canBeHidden = YES;
        for (int i = 0; i < 4; i++) {
            int keycodeInt = [button.properties[@"keycodes"][i] intValue];
            button.canBeHidden &= keycodeInt != SPECIALBTN_TOGGLECTRL && keycodeInt != SPECIALBTN_VIRTUALMOUSE;
        }

        [button addTarget:self action:@selector(executebtn_down:) forControlEvents:UIControlEventTouchDown];
        [button addTarget:self action:@selector(executebtn_up_inside:) forControlEvents:UIControlEventTouchUpInside];
        [button addTarget:self action:@selector(executebtn_up_outside:) forControlEvents:UIControlEventTouchUpOutside];
        [button addTarget:self action:@selector(executebtn_up_outside:) forControlEvents:UIControlEventTouchCancel];

        if (isSwipeable) {
            UIPanGestureRecognizer *panRecognizerButton = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(executebtn_swipe:)];
            panRecognizerButton.delegate = self;
            [button addGestureRecognizer:panRecognizerButton];
            [self.swipeableButtons addObject:button];
        }
    }

    [self updateControlHiddenState:self.toggleHidden];
}

- (void)updateControlHiddenState:(BOOL)hide {
    for (UIView *view in self.ctrlView.subviews) {
        ControlButton *button = (ControlButton *)view;
        if (!button.canBeHidden) continue;
        BOOL hidden = hide || !(
            (self.grabbing && [button.properties[@"displayInGame"] boolValue]) ||
            (!self.grabbing && [button.properties[@"displayInMenu"] boolValue]));
        if (!hidden && ![button isKindOfClass:ControlSubButton.class]) {
            button.hidden = hidden;
            if ([button isKindOfClass:ControlDrawer.class]) {
                [(ControlDrawer *)button restoreButtonVisibility];
            }
        } else if (hidden) {
            button.hidden = hidden;
        }
    }
}

/// Releases every held key: a hidden or removed button must not leave one down.
- (void)releaseAll {
    for (ControlButton *button in self.ctrlView.subviews) {
        if (button.isToggleOn) {
            button.isToggleOn = NO;
            button.backgroundColor = button.savedBackgroundColor;
        }
    }
    self.swipingButton = nil;
    horizon_pojav_release_all();
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)executebtn:(ControlButton *)sender withAction:(int)action {
    int held = action == ACTION_DOWN;
    for (int i = 0; i < 4; i++) {
        int keycode = ((NSNumber *)sender.properties[@"keycodes"][i]).intValue;
        if (keycode < 0) {
            switch (keycode) {
                case SPECIALBTN_KEYBOARD:
                case SPECIALBTN_VIRTUALMOUSE:
                    // Horizon's queue acts on these once, when they are let go.
                    if (!held) horizon_pojav_key(keycode, false);
                    break;

                case SPECIALBTN_MOUSEPRI:
                    CallbackBridge_nativeSendMouseButton(GLFW_MOUSE_BUTTON_LEFT, held, 0);
                    break;

                case SPECIALBTN_MOUSESEC:
                    CallbackBridge_nativeSendMouseButton(GLFW_MOUSE_BUTTON_RIGHT, held, 0);
                    break;

                case SPECIALBTN_MOUSEMID:
                    CallbackBridge_nativeSendMouseButton(GLFW_MOUSE_BUTTON_MIDDLE, held, 0);
                    break;

                case SPECIALBTN_TOGGLECTRL:
                    [self executebtn_special_togglebtn:held];
                    break;

                case SPECIALBTN_SCROLLDOWN:
                    if (!held) {
                        CallbackBridge_nativeSendScroll(0.0, 1.0);
                    }
                    break;

                case SPECIALBTN_SCROLLUP:
                    if (!held) {
                        CallbackBridge_nativeSendScroll(0.0, -1.0);
                    }
                    break;

                case SPECIALBTN_MENU:
                    // Pojav opens its own navigation menu; Horizon's pause menu stands in for it.
                    CallbackBridge_nativeSendKey(GLFW_KEY_ESCAPE, 0, held, 0);
                    break;

                default:
                    NSLog(@"Warning: button %@ sent unknown special keycode: %d", sender.titleLabel.text, keycode);
                    break;
            }
        } else if (keycode > 0) {
            CallbackBridge_nativeSendKey(keycode, 0, held, 0);
        }
    }
}

- (void)executebtn_down:(ControlButton *)sender {
    [self.lightHaptic impactOccurred];
    if (sender.savedBackgroundColor == nil) {
        [self executebtn:sender withAction:ACTION_DOWN];
    }
    if ([self.swipeableButtons containsObject:sender]) {
        self.swipingButton = sender;
    }
}

- (void)executebtn_swipe:(UIPanGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateCancelled || sender.state == UIGestureRecognizerStateEnded) {
        [self executebtn_up:self.swipingButton isOutside:NO];
        return;
    }
    CGPoint location = [sender locationInView:self.ctrlView];
    for (ControlButton *button in self.swipeableButtons) {
        if (CGRectContainsPoint(button.frame, location) && (ControlButton *)self.swipingButton != button) {
            [self executebtn_up:self.swipingButton isOutside:NO];
            self.swipingButton = (ControlButton *)button;
            [self executebtn:self.swipingButton withAction:ACTION_DOWN];
            break;
        }
    }
}

- (void)executebtn_up:(ControlButton *)sender isOutside:(BOOL)isOutside {
    if (sender == nil) return;
    if (self.swipingButton == sender) {
        [self executebtn:self.swipingButton withAction:ACTION_UP];
        self.swipingButton = nil;
    } else if (sender.savedBackgroundColor == nil) {
        [self executebtn:sender withAction:ACTION_UP];
        return;
    }

    if (isOutside || sender.savedBackgroundColor == nil) {
        return;
    }

    sender.isToggleOn = !sender.isToggleOn;
    if (sender.isToggleOn) {
        sender.backgroundColor = [sender.tintColor colorWithAlphaComponent:CGColorGetAlpha(sender.savedBackgroundColor.CGColor)];
        [self executebtn:sender withAction:ACTION_DOWN];
    } else {
        sender.backgroundColor = sender.savedBackgroundColor;
        [self executebtn:sender withAction:ACTION_UP];
    }

    [self.lightHaptic impactOccurred];
}

- (void)executebtn_up_inside:(ControlButton *)sender {
    [self executebtn_up:sender isOutside:NO];
}

- (void)executebtn_up_outside:(ControlButton *)sender {
    [self executebtn_up:sender isOutside:YES];
}

- (void)executebtn_special_togglebtn:(int)held {
    if (held) return;
    self.toggleHidden = !self.toggleHidden;
    [self updateControlHiddenState:self.toggleHidden];
}

@end
