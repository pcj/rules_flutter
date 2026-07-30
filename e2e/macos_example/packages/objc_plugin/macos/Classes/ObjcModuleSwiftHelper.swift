import FlutterMacOS
import Foundation

// Keeps the target *mixed* (Swift + ObjC) so the e2e also pins the Swift half
// of flutter_apple_plugin_library — the path that already worked before the
// `@import` fix and must keep working.
public final class ObjcModuleSwiftHelper: NSObject {
  @objc public static func channelName() -> String { "objc_module_plugin" }

  @objc public static func isRegistrar(_ candidate: NSObject) -> Bool {
    candidate is FlutterPluginRegistrar
  }
}
