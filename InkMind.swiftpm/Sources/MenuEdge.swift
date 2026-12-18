import Foundation

/// The rule is clipped to the sidebar. Measure only its local safe area.
/// A window's position on the display is unrelated to the height of its toolbar.
struct MenuEdge {
    let start:CGFloat

    init(inset:CGFloat) {
        start = max(32, max(0,inset) + 18)
    }
}
