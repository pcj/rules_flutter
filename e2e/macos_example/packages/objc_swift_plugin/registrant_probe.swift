import FlutterMacOS
import objc_swift_plugin

// The generated registrant emits `import <package>` + `<pluginClass>.register(
// with:)`, and for this plugin shape `pluginClass` is the **ObjC** class
// (flutter_secure_storage's pubspec says `pluginClass: FlutterSecureStoragePlugin`).
// So the public module has to surface the ObjC class, not just the Swift one.
func probe(registry: FlutterPluginRegistry) {
  ObjcSwiftPlugin.register(with: registry.registrar(forPlugin: "ObjcSwiftPlugin"))
  SwiftObjcSwiftPlugin.register(with: registry.registrar(forPlugin: "SwiftObjcSwiftPlugin"))
}
