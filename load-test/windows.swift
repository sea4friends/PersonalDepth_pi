// windows.swift - prints the on-screen windows: number, owner process id, layer, bounds, owner name
import CoreGraphics
import Foundation
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
  let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
  let n = { (k: String) in (b[k] as? NSNumber)?.intValue ?? 0 }
  print(w[kCGWindowNumber as String] ?? 0, w[kCGWindowOwnerPID as String] ?? 0, w[kCGWindowLayer as String] ?? 0,
        n("X"), n("Y"), n("Width"), n("Height"), w[kCGWindowOwnerName as String] ?? "-", "|", w[kCGWindowName as String] ?? "")
}
