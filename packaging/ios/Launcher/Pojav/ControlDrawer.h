// Copied from PojavLauncher iOS (GPL-3.0), Natives/customcontrols at 1eeab5c1ee6f80991e09cc411054419374852cff,
// with its Pojav-wide imports pointed at PojavShim.h. See THIRD_PARTY_NOTICES.md.
#import <UIKit/UIKit.h>
#import "ControlButton.h"
#import "ControlSubButton.h"

@class ControlSubButton;

@interface ControlDrawer : ControlButton {
}

@property(nonatomic, strong) NSMutableDictionary* drawerData;
@property(nonatomic, strong) NSMutableArray* buttons;
@property(nonatomic, assign) BOOL areButtonsVisible;

+ (id)buttonWithData:(NSMutableDictionary *)drawerData;
- (ControlSubButton *)addButton:(ControlSubButton *)button;
- (void)restoreButtonVisibility;
- (void)syncButtons;

@end
