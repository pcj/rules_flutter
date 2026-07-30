// Direction A — ObjC uses Swift, on iOS. Byte-for-byte the shape of
// flutter_secure_storage's FlutterSecureStoragePlugin.m, including the
// `__has_include` guard upstream uses.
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
