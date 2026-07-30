import FlutterMacOS
import Foundation

// Third shape: Swift uses ObjC through an explicit `<module>-Bridging-Header.h`.
// This one already worked, and pins that the synthesized
// `@_exported import <module>_objc` does not collide with the bridging
// header's textual copy of the same declarations.
public final class BridgingPlugin: NSObject {
  @objc public static func name() -> String { BridgingHelper.helperName() }
}
