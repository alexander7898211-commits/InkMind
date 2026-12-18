import Foundation

/// SwiftUI can place a panel below the status bar or report its safe area
/// inside the panel. Keep every painted pixel of the rule below both.
struct MenuEdge {
    let barOffset:CGFloat
    let barHeight:CGFloat
    let start:CGFloat

    init(origin:CGFloat,inset:CGFloat) {
        let y = max(0,origin)
        let inside = max(0,inset)
        barOffset = -y
        barHeight = y + inside
        // Leave extra space during rotation, when the insets may be zero.
        start = max(18 + inside,48 - y)
    }
}
