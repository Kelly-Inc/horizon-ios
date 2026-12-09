// Copied from PojavLauncher iOS (GPL-3.0), Natives/customcontrols at 1eeab5c1ee6f80991e09cc411054419374852cff,
// with its Pojav-wide imports pointed at PojavShim.h. See THIRD_PARTY_NOTICES.md.
#import <UIKit/UIKit.h>

@interface CALayer(private)
@property(atomic, assign) NSUInteger disableUpdateMask;
@end

@interface ControlLayout : UIView

@property(nonatomic) NSMutableDictionary *layoutDictionary;

- (void)loadControlLayout:(NSMutableDictionary *)layoutDictionary;
- (void)loadControlFile:(NSString *)path;
- (void)removeAllButtons;
- (void)hideViewFromCapture:(BOOL)hide;

@end
