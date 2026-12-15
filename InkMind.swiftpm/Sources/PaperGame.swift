import SwiftUI

struct DrawnBoard {
    let frame: CGRect
    let strokes: [[CGPoint]]
    let ids: [UUID]
}

private struct PenTrace: View {
    let path: Path
    let width: CGFloat
    var delay = 0.0
    var duration = 0.43
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var progress: CGFloat = 0
    var body: some View {
        path.trim(from: 0, to: progress)
            .stroke(style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            .onAppear {
                if reduce { progress = 1 }
                else { withAnimation(.easeInOut(duration: duration).delay(delay)) { progress = 1 } }
            }
    }
}

private struct Doodle: Identifiable {
    let id = UUID()
    let cell: Int
    let sign: Int
    let paths: [Path]

    init(cell: Int, sign: Int, rect: CGRect) {
        self.cell = cell
        self.sign = sign
        let r = min(rect.width, rect.height) * CGFloat.random(in: 0.265...0.345)
        let cx = rect.midX + CGFloat.random(in: -0.07...0.07) * r
        let cy = rect.midY + CGFloat.random(in: -0.13...0.13) * r
        let slant = CGFloat.random(in: -0.2...0.23)
        func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
            CGPoint(x: cx + r * (a + slant * b), y: cy + r * b)
        }
        if sign == 1 {
            paths = [CGFloat(1), -1].map { direction in
                var path = Path()
                path.move(to: point(-direction * CGFloat.random(in: 0.71...1.04), -.random(in: 0.84...1.07)))
                path.addCurve(to: point(direction * CGFloat.random(in: 0.76...1.09), .random(in: 0.92...1.12)),
                              control1: point(-direction * CGFloat.random(in: 0.19...0.50), -0.22),
                              control2: point(direction * CGFloat.random(in: 0.12...0.58), 0.21))
                return path
            }
        } else {
            var loop = Path()
            let angle = CGFloat.random(in: -1.6 ... -0.75)
            let squash = CGFloat.random(in: 0.70...0.98)
            let wobble = CGFloat.random(in: 0.023...0.063)
            for i in 0...98 {
                let t = angle - 2 * CGFloat.pi * CGFloat(i) / 91
                let radius = 1 + wobble * sin(3 * t + angle) + 0.02 * cos(5 * t)
                let end = max(0, CGFloat(i - 88)) / 65
                let p = point(cos(t) * radius * squash - end, sin(t) * radius + end)
                if i == 0 { loop.move(to: p) } else { loop.addLine(to: p) }
            }
            paths = [loop]
        }
    }
}

struct PaperGame: View {
    let grid: DrawnBoard
    let close: () -> Void
    @AppStorage("paper") private var paper = Paper.paper
    @State private var human = Bool.random() ? 1 : -1
    @State private var cells = Array(repeating: 0, count: 9)
    @State private var moves = [Doodle]()
    @State private var trace = [CGPoint]()
    @State private var row = [Int]()
    @State private var strike: Path?
    @State private var done = ""
    @State private var locked = true
    @State private var turn = UUID()
    @State private var round = UUID()
    @State private var machine = false

    private func cell(_ i: Int) -> CGRect {
        let w = grid.frame.width / 3, h = grid.frame.height / 3
        return CGRect(x: grid.frame.minX + CGFloat(i % 3) * w, y: grid.frame.minY + CGFloat(i / 3) * h,
                      width: w, height: h)
    }

    private func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        return path
    }

    var body: some View {
        ZStack {
            PaperStock(paper: paper)
            ForEach(0..<grid.strokes.count, id: \.self) { i in
                line(grid.strokes[i]).stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .opacity(0.7)
            }
            ForEach(moves) { move in
                ForEach(0..<move.paths.count, id: \.self) { i in
                    PenTrace(path: move.paths[i], width: 3.2, delay: Double(i) * 0.35,
                             duration: move.sign == 1 ? 0.28 : 0.57)
                }
            }
            if let strike { PenTrace(path: strike, width: 3.8, duration: 0.64).id(round) }
            line(trace).stroke(lineWidth: 2.5).opacity(0.72)
            Color.clear.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard !locked, trace.count < 1500 else { return }
                    trace.append(value.location)
                }.onEnded { value in
                    defer { trace = [] }
                    guard !locked else { return }
                    if !row.isEmpty {
                        let path = trace + [value.location]
                        for win in GridRules.wins(cells, human) {
                            let centers = win.map { CGPoint(x: cell($0).midX, y: cell($0).midY) }
                            if GridRules.crossed(path, centers: centers, radius: min(cell(0).width, cell(0).height) * 0.46) {
                                strike = line(path)
                                locked = true
                                done = "Вы выиграли"
                                break
                            }
                        }
                    } else if let i = (0..<9).first(where: { cell($0).contains(value.startLocation) && cells[$0] == 0 }) {
                        play(i, human)
                    }
                }
            )
            VStack {
                HStack {
                    Button("К книге", action: close)
                    Spacer()
                    Text(human == 1 ? "Вы играете за ×" : "Вы играете за ○")
                    Spacer()
                    Button("Ещё раз") { restart() }
                }.padding(.horizontal, 22).frame(height: 44)
                Spacer()
                Text(!done.isEmpty ? done : (!row.isEmpty ? "Зачеркните свой ряд" : (locked ? "" : "Ваш ход")))
                    .padding(12)
            }.font(.system(.body, design: .serif))
        }
        .task(id: turn) { await advance() }
        .onAppear { machine = human == -1; locked = machine; turn = UUID() }
    }

    private func restart() {
        moves = []
        cells = Array(repeating: 0, count: 9)
        human = Bool.random() ? 1 : -1
        strike = nil
        done = ""
        row = []
        round = UUID()
        machine = human == -1
        locked = machine
        turn = UUID()
    }

    private func play(_ i: Int, _ sign: Int) {
        locked = true
        cells[i] = sign
        moves.append(Doodle(cell: i, sign: sign, rect: cell(i)))
        machine = sign == human
        turn = UUID()
    }

    @MainActor private func advance() async {
        guard locked else { return }
        try? await Task.sleep(for: .milliseconds(810))
        guard !Task.isCancelled else { return }
        if let sign = moves.last?.sign, let win = GridRules.wins(cells, sign).first {
            if sign == human { row = win; locked = false; return }
            let a = cell(win[0]), b = cell(win[2])
            let dx = (b.midX - a.midX) * 0.2, dy = (b.midY - a.midY) * 0.2
            var mark = Path()
            mark.move(to: CGPoint(x: a.midX - dx, y: a.midY - dy))
            mark.addQuadCurve(to: CGPoint(x: b.midX + dx, y: b.midY + dy),
                              control: CGPoint(x: (a.midX + b.midX) / 2 + 5, y: (a.midY + b.midY) / 2 - 5))
            strike = mark
            try? await Task.sleep(for: .milliseconds(670))
            if !Task.isCancelled { done = "Победил соперник" }
        } else if !cells.contains(0) { done = "Ничья" }
        else if machine, let i = GridRules.move(cells, -human) { play(i, -human) }
        else { locked = false }
    }
}
