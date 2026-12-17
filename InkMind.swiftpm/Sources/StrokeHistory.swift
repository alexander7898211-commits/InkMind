import Foundation
import CoreGraphics

/// One touch can generate many PencilKit updates, particularly for a bitmap eraser.
/// Keep the snapshot from before the first change of each gesture.
struct StrokeHistory<Snapshot> {
    private var past = [Snapshot]()
    private var future = [Snapshot]()
    private var checkpoint = true
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    mutating func begin() { checkpoint = true }
    mutating func changing(from previous: Snapshot) {
        guard checkpoint else { return }
        checkpoint = false
        past.append(previous)
        if past.count > 60 { past.removeFirst() }
        future.removeAll()
    }
    mutating func undo(current: Snapshot) -> Snapshot? {
        guard let last = past.popLast() else { return nil }
        future.append(current)
        begin()
        return last
    }
    mutating func redo(current: Snapshot) -> Snapshot? {
        guard let last = future.popLast() else { return nil }
        past.append(current)
        begin()
        return last
    }
}

enum EraseMode: String, CaseIterable {
    case whole = "Целый штрих"
    case partial = "По касанию"
}

/// A mask is stored in the same coordinates as the annotation it trims. This
/// keeps a partial erase attached to its drawing across PDF zoom or text reflow.
struct InkCut: Equatable, Codable {
    static let diameter: CGFloat = 23
    let points: [CGPoint]
    let width: CGFloat

    init(screen points: [CGPoint], transform: CGAffineTransform) {
        let inverse = transform.inverted()
        self.points = points.map { $0.applying(inverse) }
        self.width = Self.diameter * hypot(inverse.a, inverse.b)
    }

    func area(_ transform: CGAffineTransform) -> CGPath {
        Self.outline(points.map { $0.applying(transform) }, width: width * hypot(transform.a, transform.b))
    }

    static func outline(_ points: [CGPoint], width: CGFloat = diameter) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        if points.count == 1 || points.allSatisfy({ $0 == first }) {
            path.addEllipse(in: CGRect(x: first.x - width/2, y: first.y - width/2, width: width, height: width))
            return path
        }
        path.addLines(between: points)
        return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2)
    }
}
