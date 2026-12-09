// Horizon's implementation of the PojavLauncher iOS helpers the copied custom-controls files call.
// GPL-3.0-or-later. See PojavShim.h.
#import "PojavShim.h"

// Swift (PojavControls.swift) puts these on Horizon's native touch queue as raw GLFW codes.
extern void horizon_pojav_key(int32_t code, bool down);
extern void horizon_pojav_scroll(double dy);

BOOL isControlModifiable = NO;
BOOL virtualMouseEnabled = NO;
BOOL isGrabbing = NO;
BOOL leftShiftHeld = NO;
CGFloat lastXValue = 0;
CGFloat lastYValue = 0;

// Buttons with passThruEnabled forward their touches here. Horizon's own surface recognizers see
// every touch already, so nothing needs to receive them.
UIViewController *currentVC(void) { return nil; }

NSString *localize(NSString *key, NSString *comment) {
    static NSDictionary<NSString *, NSString *> *english;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        english = @{
            @"Error": @"Error",
            @"custom_controls.control_menu.save.error.json": @"Couldn't read the control layout",
            @"custom_controls.error.incompatible": @"This control layout's version (%d) isn't supported.",
        };
    });
    return english[key] ?: key;
}

void showDialog(NSString *title, NSString *message) {
    NSLog(@"Horizon: Pojav controls: %@: %@", title, message);
}

CGFloat dpToPx(CGFloat dp) { return dp * UIScreen.mainScreen.scale; }
CGFloat pxToDp(CGFloat px) { return px / UIScreen.mainScreen.scale; }

CGFloat MathUtils_dist(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2) {
    return hypot(x2 - x1, y2 - y1);
}

NSMutableDictionary *parseJSONFromFile(NSString *path) {
    NSError *error;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
    if (!data) {
        return @{@"NSErrorObject": error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:0 userInfo:nil]}.mutableCopy;
    }
    id object = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:&error];
    if (![object isKindOfClass:NSMutableDictionary.class]) {
        return @{@"NSErrorObject": error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:0 userInfo:nil]}.mutableCopy;
    }
    return object;
}

NSError *saveJSONToFile(NSDictionary *dict, NSString *path) {
    NSError *error;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:NSJSONWritingPrettyPrinted error:&error];
    if (!data) return error;
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToFile:path options:NSDataWritingAtomic error:&error];
    return error;
}

static NSString *prefKey(NSString *key) { return [@"pojav." stringByAppendingString:key]; }

id getPrefObject(NSString *key) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:prefKey(key)];
    if (value) return value;
    // Pojav's own defaults (PLPreferences.m) for the keys the controls read.
    NSDictionary *defaults = @{@"control.button_scale": @(100), @"control.virtmouse_enable": @NO};
    return defaults[key];
}

CGFloat getPrefFloat(NSString *key) { return [getPrefObject(key) floatValue]; }
BOOL getPrefBool(NSString *key) { return [getPrefObject(key) boolValue]; }
void setPrefObject(NSString *key, id value) {
    [NSUserDefaults.standardUserDefaults setObject:value forKey:prefKey(key)];
}
void setPrefBool(NSString *key, BOOL value) { setPrefObject(key, @(value)); }

void CallbackBridge_nativeSendKey(int key, int scancode, int action, int mods) {
    if (key == GLFW_KEY_LEFT_SHIFT) leftShiftHeld = action != 0;
    horizon_pojav_key(key, action != 0);
}

void CallbackBridge_nativeSendMouseButton(int button, int action, int mods) {
    // Horizon's queue names mouse buttons with Pojav's special codes.
    int code = button == GLFW_MOUSE_BUTTON_RIGHT ? SPECIALBTN_MOUSESEC
             : button == GLFW_MOUSE_BUTTON_MIDDLE ? SPECIALBTN_MOUSEMID : SPECIALBTN_MOUSEPRI;
    horizon_pojav_key(code, action != 0);
}

void CallbackBridge_nativeSendScroll(CGFloat xoffset, CGFloat yoffset) {
    horizon_pojav_scroll(yoffset);
}
