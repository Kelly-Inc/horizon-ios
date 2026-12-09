// Horizon's stand-in for the PojavLauncher iOS headers that the copied custom-controls files import
// (utils.h, environ.h, LauncherPreferences.h, ios_uikit_bridge.h, input/ControllerInput.h,
// UIKit+hook.h). It declares only what those files use; PojavShim.m implements it over Horizon's
// touch bridge. GPL-3.0-or-later, as the rest of Horizon for iOS; the copied files are GPL-3.0
// (THIRD_PARTY_NOTICES.md, "PojavLauncher iOS custom controls").
#pragma once
#import <UIKit/UIKit.h>
#include "glfw_keycodes.h"

// Pojav's utils.h: control button actions and special key codes.
#define ACTION_DOWN 0
#define ACTION_UP 1
#define ACTION_MOVE 2
#define ACTION_MOVE_MOTION 3

#define SPECIALBTN_KEYBOARD -1
#define SPECIALBTN_TOGGLECTRL -2
#define SPECIALBTN_MOUSEPRI -3
#define SPECIALBTN_MOUSESEC -4
#define SPECIALBTN_VIRTUALMOUSE -5
#define SPECIALBTN_MOUSEMID -6
#define SPECIALBTN_SCROLLUP -7
#define SPECIALBTN_SCROLLDOWN -8
#define SPECIALBTN_MENU -9

#define NSDebugLog(...) do { } while (0)

// Pojav's environ.h: true while the layout editor owns the buttons. Horizon has no Pojav editor yet.
extern BOOL isControlModifiable;
extern BOOL virtualMouseEnabled;
// Pojav's input/ControllerInput.h: read by the joystick.
// Pojav's utils.h: true while the game has the pointer (playing, no menu open).
extern BOOL isGrabbing;
extern BOOL leftShiftHeld;
extern CGFloat lastXValue;
extern CGFloat lastYValue;

static inline CGFloat clamp(CGFloat x, CGFloat lower, CGFloat upper) {
    return fmin(upper, fmax(x, lower));
}

UIViewController *currentVC(void);
NSString *localize(NSString *key, NSString *comment);
void showDialog(NSString *title, NSString *message);
CGFloat dpToPx(CGFloat dp);
CGFloat pxToDp(CGFloat px);
CGFloat MathUtils_dist(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2);
NSMutableDictionary *parseJSONFromFile(NSString *path);
NSError *saveJSONToFile(NSDictionary *dict, NSString *path);

// Pojav's LauncherPreferences.h, over this app's UserDefaults ("pojav." keys).
id getPrefObject(NSString *key);
CGFloat getPrefFloat(NSString *key);
BOOL getPrefBool(NSString *key);
void setPrefObject(NSString *key, id value);
void setPrefBool(NSString *key, BOOL value);

// Pojav's input bridge, carried into the game by Horizon's native touch queue (GLFW codes).
void CallbackBridge_nativeSendKey(int key, int scancode, int action, int mods);
void CallbackBridge_nativeSendMouseButton(int button, int action, int mods);
void CallbackBridge_nativeSendScroll(CGFloat xoffset, CGFloat yoffset);
