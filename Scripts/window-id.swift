import CoreGraphics
import Foundation

// Read WindowServer metadata only for our synthetic process. No AX/TCC changes.
@main struct WindowID {
    static func main() throws {
        guard CommandLine.arguments.count == 2,let pid=Int(CommandLine.arguments[1]),pid>0 else { exit(2) }
        let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        let rows=list.compactMap { row -> (Int,Double)? in
            guard (row[kCGWindowOwnerPID as String] as? Int)==pid,
                  (row[kCGWindowLayer as String] as? Int)==0,
                  let id=row[kCGWindowNumber as String] as? Int,
                  let bounds=row[kCGWindowBounds as String] as? [String:Any],
                  let width=bounds["Width"] as? Double,let height=bounds["Height"] as? Double,
                  width>300,height>250 else { return nil }
            return (id,width*height)
        }
        if let largest=rows.max(by:{$0.1<$1.1}) { print(largest.0) }
    }
}
