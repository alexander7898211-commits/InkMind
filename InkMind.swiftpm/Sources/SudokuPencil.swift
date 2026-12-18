import SwiftUI
import UIKit

/// Transparent overlay. SwiftUI keeps handling finger taps on the 81 buttons.
struct SudokuPencil: UIViewRepresentable {
    let enabled: Bool
    let ink: UIColor
    let begin: (Int) -> Void
    let finished: (Int, [[CGPoint]]) -> Void

    func makeUIView(context: Context) -> Pad { Pad(frame: .zero) }

    func updateUIView(_ pad: Pad, context: Context) {
        pad.input = self
    }

    static func dismantleUIView(_ pad: Pad, coordinator: ()) {
        pad.input = nil
        pad.detach()
    }

    final class Pad: UIView, UIGestureRecognizerDelegate {
        var input: SudokuPencil? {
            didSet {
                let active = input?.enabled == true
                if !active { clear() }
                if pen.isEnabled != active { pen.isEnabled = active }
                if active, pen.view == nil { window?.addGestureRecognizer(pen) }
                if !strokes.isEmpty || !current.isEmpty { setNeedsDisplay() }
            }
        }

        private let pen = PencilGesture(target: nil, action: nil)
        private var size = CGSize.zero
        private var cell: CGFloat { bounds.width / 9 }
        private var strokes: [[CGPoint]] = []
        private var current: [CGPoint] = []
        private var target: Int?
        private var timer: Task<Void, Never>?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isOpaque = false
            isUserInteractionEnabled = false
            pen.pad = self
            pen.delegate = self
            pen.delaysTouchesBegan = false
            pen.delaysTouchesEnded = false
        }

        required init?(coder: NSCoder) { return nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            // A recognizer on the transparent overlay itself would need to
            // intercept fingers too. Filter by actual touch type and bounds.
            if input != nil { window?.addGestureRecognizer(pen) }
        }

        func detach() {
            pen.view?.removeGestureRecognizer(pen)
            clear()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if size != bounds.size {
                size = bounds.size
                clear()
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard input?.enabled == true, cell > 0 else { return false }
            let point = touch.preciseLocation(in: self)
            guard touch.type == .pencil, bounds.contains(point) else {
                // Commit before a keypad tap can edit the same square.
                if current.isEmpty, !strokes.isEmpty,
                   touch.type == .pencil || (touch.type == .direct && touch.majorRadius < 35) {
                    commit()
                }
                return false
            }
            var ancestor: UIView? = self
            while let view = ancestor {
                if view.isHidden || view.alpha < 0.01 { return false }
                if view.clipsToBounds && !view.bounds.contains(touch.location(in: view)) { return false }
                if let controller = view.next as? UIViewController, controller.presentedViewController != nil {
                    return false
                }
                ancestor = view.superview
            }
            return true
        }

        private func index(_ point: CGPoint) -> Int {
            let col = min(8, max(0, Int(point.x / cell)))
            let row = min(8, max(0, Int(point.y / cell)))
            return 9 * row + col
        }

        private func near(_ point: CGPoint, _ square: Int) -> Bool {
            let dx = point.x / cell - CGFloat(square % 9) - 0.5
            let dy = point.y / cell - CGFloat(square / 9) - 0.5
            return max(abs(dx), abs(dy)) <= 0.62
        }

        fileprivate func start(_ point: CGPoint) {
            timer?.cancel()
            if let target, !near(point, target) { commit() }
            current = [point]
            input?.begin(target ?? index(point))
            setNeedsDisplay()
        }

        fileprivate func append(_ touch: UITouch, event: UIEvent) {
            guard !current.isEmpty else { return }
            for sample in event.coalescedTouches(for: touch) ?? [touch] {
                let point = sample.preciseLocation(in: self)
                guard let last = current.last, hypot(point.x-last.x, point.y-last.y) >= 0.35 else { continue }
                current.append(point)
            }
            setNeedsDisplay()
        }

        /// Vote by distance, not time spent hovering at a corner. A small
        /// crossing at a grid line should not send the digit to the next cell.
        private func destination(_ line: [CGPoint]) -> (square: Int, center: CGPoint)? {
            guard let first = line.first else { return nil }
            var votes = Array(repeating: CGFloat.zero, count: 81)
            var total: CGFloat = 0
            var center = CGPoint.zero
            var extent = CGRect(origin: first, size: .zero)
            for (a, b) in zip(line, line.dropFirst()) {
                let length = hypot(b.x-a.x, b.y-a.y)
                let mid = CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2)
                votes[index(mid)] += length
                total += length
                center.x += mid.x * length
                center.y += mid.y * length
                extent = extent.union(CGRect(origin: b, size: .zero))
            }
            guard total > 0, max(extent.width, extent.height) >= max(2.5, cell * 0.08) else { return nil }
            center = CGPoint(x: center.x / total, y: center.y / total)
            votes[index(center)] += total * 0.3
            votes[index(first)] += total * 0.15
            let best = votes.indices.max { votes[$0] < votes[$1] } ?? index(first)
            return (best, center)
        }

        fileprivate func lift(cancelled: Bool) {
            guard let first = current.first else { return }
            let line = current
            current = []
            if !cancelled {
                if let hit = destination(line) {
                    // A crossbar or a second stem can start just outside the cell.
                    let initial = target ?? index(first)
                    if let target, hit.square != target, !near(hit.center, target) { commit() }
                    if target == nil {
                        target = hit.square
                        if hit.square != initial { input?.begin(hit.square) }
                    }
                    strokes.append(line)
                } else if let target, index(first) != target {
                    commit()
                    input?.begin(index(first))
                }
            }
            setNeedsDisplay()
            guard !strokes.isEmpty else { return }
            timer = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                self?.commit()
            }
        }

        private func commit() {
            guard let target, !strokes.isEmpty else { return }
            let digit = strokes
            clear()
            input?.finished(target, digit)
        }

        private func clear() {
            timer?.cancel()
            timer = nil
            target = nil
            strokes = []
            current = []
            setNeedsDisplay()
        }

        override func draw(_ rect: CGRect) {
            guard let context = UIGraphicsGetCurrentContext(), let input else { return }
            context.setStrokeColor(input.ink.cgColor)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineWidth(min(4, max(1.8, cell * 0.055)))
            for stroke in strokes {
                context.addLines(between: stroke)
                context.strokePath()
            }
            if !current.isEmpty { context.addLines(between: current) }
            context.strokePath()
        }
    }
}

private final class PencilGesture: UIGestureRecognizer {
    weak var pad: SudokuPencil.Pad?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let pad, let touch = touches.first else { state = .failed; return }
        state = .began
        pad.start(touch.preciseLocation(in: pad))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        state = .changed
        pad?.append(touch, event: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { pad?.append(touch, event: event) }
        pad?.lift(cancelled: false)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        pad?.lift(cancelled: true)
        state = .cancelled
    }
}
