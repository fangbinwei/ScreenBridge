// Read-only integration observation. Never opens an app, posts input, or records window titles.
import AppKit
let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
var displays = [CGDirectDisplayID](repeating: 0, count: 32)
var count: UInt32 = 0
CGGetActiveDisplayList(32, &displays, &count)
let bounds = displays.prefix(Int(count)).map(CGDisplayBounds)
let surfaces = windows.filter { window in
    guard let dock,
          window[kCGWindowOwnerPID as String] as? Int == Int(dock.processIdentifier),
          window[kCGWindowLayer as String] as? Int == 18,
          let rectangle = window[kCGWindowBounds as String] as? [String: Any],
          let frame = CGRect(dictionaryRepresentation: rectangle as CFDictionary) else { return false }
    return bounds.contains(frame)
}
// Layer 18 is an observed implementation detail, not a supported Mission Control API.
// Require a paired baseline -> hot-corner entry -> Escape transition when interpreting it.
let result: [String: Any] = ["dockFound": dock != nil, "displayCount": count,
                           "overviewSurfaceCount": surfaces.count]
let data = try JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
print(String(decoding: data, as: UTF8.self))
