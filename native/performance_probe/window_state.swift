import Cocoa
import CoreGraphics

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]),
      let application = NSRunningApplication(processIdentifier: pid) else { exit(2) }
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
  kCGNullWindowID) as? [[String: Any]] ?? []
let owned = windows.filter {
  ($0[kCGWindowOwnerPID as String] as? Int32) == pid &&
  ($0[kCGWindowLayer as String] as? Int) == 0
}
let result: [String: Any] = [
  "pid": pid, "active": application.isActive, "hidden": application.isHidden,
  "windows": owned.map { window -> [String: Any] in
    ["id": window[kCGWindowNumber as String] ?? 0,
     "bounds": window[kCGWindowBounds as String] ?? [:]]
  },
  "screens": NSScreen.screens.map { screen -> [String: Any] in
    ["scale": screen.backingScaleFactor, "width": screen.frame.width,
     "height": screen.frame.height, "edrHeadroom": screen.maximumExtendedDynamicRangeColorComponentValue]
  },
]
let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
FileHandle.standardOutput.write(data)
