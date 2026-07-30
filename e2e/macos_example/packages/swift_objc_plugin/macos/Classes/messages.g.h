// Stands in for a pigeon-generated `messages.g.h`: ObjC types that the
// plugin's Swift half consumes with no import statement of its own.
#import <FlutterMacOS/FlutterMacOS.h>

typedef NS_ENUM(NSUInteger, FCPPlatformExposureMode) {
  FCPPlatformExposureModeAuto = 0,
  FCPPlatformExposureModeLocked = 1,
};

@interface FCPPlatformPoint : NSObject
@property(nonatomic, assign) double x;
@property(nonatomic, assign) double y;
@end
