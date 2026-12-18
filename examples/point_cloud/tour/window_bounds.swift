// Prints the on-screen frame of the largest window owned by a PID, in the
// main display's pixel space, plus the display's pixel scale:
//   x y w h scale screen_w_px screen_h_px
import CoreGraphics
import Foundation
import AppKit

let pid = Int32(CommandLine.arguments[1])!
let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { exit(1) }
var best: CGRect? = nil
for w in list {
    guard let owner = w[kCGWindowOwnerPID as String] as? Int32, owner == pid,
          let b = w[kCGWindowBounds as String] as? [String: CGFloat],
          let layer = w[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
    let r = CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!)
    if best == nil || r.width * r.height > best!.width * best!.height { best = r }
}
guard let r = best, let screen = NSScreen.main else { exit(2) }
let s = screen.backingScaleFactor
print("\(Int(r.minX * s)) \(Int(r.minY * s)) \(Int(r.width * s)) \(Int(r.height * s)) \(s) \(Int(screen.frame.width * s)) \(Int(screen.frame.height * s))")
