// Direction A — ObjC uses Swift. Byte-for-byte the shape of
// flutter_secure_storage's FlutterSecureStoragePlugin.m: an ObjC
// `+registerWithRegistrar:` whose entire body forwards to a Swift class, which
// is how the plugin stays registerable from an ObjC-only host app. The `.m`
// therefore imports the Swift-generated interop header, guarded exactly as
// upstream guards it.
#import "ObjcSwiftPlugin.h"
#if __has_include(<objc_swift_plugin/objc_swift_plugin-Swift.h>)
#import <objc_swift_plugin/objc_swift_plugin-Swift.h>
#else
#import "objc_swift_plugin-Swift.h"
#endif

@implementation ObjcSwiftPlugin
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  [SwiftObjcSwiftPlugin registerWithRegistrar:registrar];
}
@end
