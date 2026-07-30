import FlutterMacOS
import Foundation

// Direction B — Swift uses ObjC. Note there is NO import of the ObjC half and
// NO bridging header: under CocoaPods this is one mixed-language module, so
// upstream plugin sources (camera_avfoundation's Camera.swift is the real
// example) name pigeon's `FCP*` types cold. The macro has to reproduce that
// visibility, which is what the synthesized `@_exported import <module>_objc`
// is for. If that shim regresses, this file fails with
// "cannot find type 'FCPPlatformPoint' in scope".
public final class Camera: NSObject {
  public private(set) var exposureMode: FCPPlatformExposureMode = .auto

  @objc public func focus(at point: FCPPlatformPoint) -> Double {
    point.x + point.y
  }
}
