// Copied from PojavLauncher iOS (GPL-3.0), Natives/customcontrols at 1eeab5c1ee6f80991e09cc411054419374852cff,
// with its Pojav-wide imports pointed at PojavShim.h. See THIRD_PARTY_NOTICES.md.
#import "ControlSubButton.h"
#import "CustomControlsUtils.h"
#import "PojavShim.h"

#define INSERT_VALUE(KEY, VALUE) \
  string = [string stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"${%@}", @(KEY)] withString:VALUE];

@implementation ControlSubButton

// filterProperties
- (void)preProcessProperties {
    if (self.parentDrawer && ![self.parentDrawer.drawerData[@"orientation"] isEqualToString:@"FREE"]) {
        self.properties[@"width"] = self.parentDrawer.properties[@"width"];
        self.properties[@"height"] = self.parentDrawer.properties[@"height"];
    }
}

- (void)setParentDrawer:(ControlDrawer *)drawer {
    _parentDrawer = drawer;

    // Copy visibility properties
    self.displayInGame = drawer.displayInGame;
    self.displayInMenu = drawer.displayInMenu;

    [self preProcessProperties];
    //NSLog(@"DEBUG: SubButton properties %@", self.properties);
}

@end
