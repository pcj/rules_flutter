import swift_objc_plugin

// One `import <module>`, both languages' symbols — the contract the generated
// registrant relies on.
func probe() -> Double {
  let point = FCPPlatformPoint()
  point.x = 1
  point.y = 2
  return Camera().focus(at: point)
}
