import FlutterMacOS
import Foundation

// The real implementation. The ObjC shim below forwards to it, which is why
// this half has to compile *first* and hand `objc_swift_plugin-Swift.h` to the
// ObjC compile.
public class SwiftObjcSwiftPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "objc_swift_plugin", binaryMessenger: registrar.messenger)
    let instance = SwiftObjcSwiftPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    result("objc_swift_plugin")
  }
}
