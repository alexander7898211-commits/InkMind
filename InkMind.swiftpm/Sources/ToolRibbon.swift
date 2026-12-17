import SwiftUI

struct ToolRibbon: View {
    let tool: MarkTool
    let paper: Paper
    let warning: String?
    @Binding var pigment: Pigment
    let canUndo: Bool
    let undo: () -> Void
    let choose: (MarkTool) -> Void
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var motion
    @State private var floating: MarkTool?
    @State private var labelTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 630
            let length = min(43, max(26, (geo.size.width - (compact ? 82 : 221)) / 9))
            HStack(spacing: compact ? 0 : 4) {
                Button(action: undo) {
                    InkGlyph("arrow.uturn.backward").frame(width:length,height:42)
                }.disabled(!canUndo).accessibilityLabel("Отменить последнее действие")
                Divider().frame(height: 20).padding(.horizontal, 4)
                ForEach(MarkTool.tools, id: \.self) { mode in
                    Button {
                        choose(mode)
                        indicate(mode)
                    } label: {
                        InkGlyph(mode.symbol)
                            .frame(width:length,height:40)
                            .foregroundStyle(InkMode.active && mode == tool ? paper.color:paper.print)
                            .background(mode == tool ? paper.print.opacity(InkMode.active ? 1:0.13) : Color.clear, in: RoundedRectangle(cornerRadius:InkMode.active ? 0:18))
                    }.accessibilityLabel(mode.rawValue)
                        .overlay(alignment:.top) {
                            if floating == mode {
                                tag(mode).matchedGeometryEffect(id: "name", in: motion)
                                    .offset(y: -31)
                            }
                        }
                }
                if tool == .erase && !compact { EraserPicker().frame(maxWidth: 216) }
                else if !InkMode.active && tool != .erase { Menu {
                    Picker("Цвет", selection: $pigment) {
                        ForEach(Pigment.allCases, id:\.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                } label: {
                    Circle().fill(Color(uiColor:pigment.color(paper == .night)))
                        .frame(width:22,height:22).frame(width:length,height:42)
                }.accessibilityLabel("Цвет инструмента") }
                if !compact && tool != .erase {
                    ZStack {
                        if floating == nil && warning == nil {
                            tag(tool).matchedGeometryEffect(id:"name", in:motion)
                        }
                        if let warning { Text(warning).font(.caption).lineLimit(3) }
                    }.frame(maxWidth: .infinity)
                }
                Button("Готово", action:finish).font(.subheadline).padding(.horizontal,5)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay(alignment:.top) {
                    if compact && tool == .erase {
                        EraserPicker().background(paper.color).offset(y: -37)
                    } else if compact, floating == nil {
                        Text(warning ?? tool.rawValue).font(.caption).padding(5).background(paper.color).offset(y:-24)
                    }
                }
        }.frame(height:46)
        .onAppear { indicate(tool) }
        .onDisappear { labelTask?.cancel() }
    }

    private func tag(_ tool: MarkTool) -> some View {
        Text(tool.rawValue).font(.system(.footnote, design:.serif, weight:.medium))
            .fixedSize().padding(.horizontal,10).padding(.vertical,5)
            .background(paper.color, in: Capsule())
            .overlay(Capsule().stroke(paper.print.opacity(floating == nil ? 0 : 0.3), lineWidth:0.6))
            .allowsHitTesting(false)
    }

    private func indicate(_ mode: MarkTool) {
        labelTask?.cancel()
        if reduce { floating = nil; return }
        floating = mode
        labelTask = Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(560))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration:0.34)) { floating = nil }
        }
    }
}
