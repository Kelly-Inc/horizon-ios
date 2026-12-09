// Copied from PojavLauncher iOS (GPL-3.0), Natives/customcontrols at 1eeab5c1ee6f80991e09cc411054419374852cff,
// with its Pojav-wide imports pointed at PojavShim.h. See THIRD_PARTY_NOTICES.md.
#import <UIKit/UIKit.h>
#import "ControlDrawer.h"

@class ControlDrawer;

@interface ControlSubButton : ControlButton {
}

@property(nonatomic, weak) ControlDrawer* parentDrawer;

@end
