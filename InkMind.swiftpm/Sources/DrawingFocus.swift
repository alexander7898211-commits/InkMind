import SwiftUI

struct DrawingFocus: View {
    @ObservedObject var doc: DrawingDocument
    @Binding var brush: Brush
    @Binding var expanded: Bool
    @State private var previous = Brush.ink
    @State private var right = true

    var body: some View {
        HStack(spacing: 0) {
            action("arrow.uturn.backward", "Отменить") { doc.undo() }.disabled(!doc.canUndo)
            action("arrow.uturn.forward", "Повторить") { doc.redo() }.disabled(!doc.canRedo)
            Divider().frame(height: 20)
            action(brush == .erase ? previous.symbol : "eraser", brush == .erase ? "Вернуться к перу" : "Ластик") {
                if brush == .erase { brush = previous }
                else { previous = brush; brush = .erase }
            }
            if brush == .erase {
                Menu {
                    Picker("Ластик", selection: $eraseMode) {
                        ForEach(EraseMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: { InkGlyph("chevron.down", size: 15).frame(width: 32, height: 44) }
                .accessibilityLabel("Режим ластика")
            }
            action(right ? "arrow.left.to.line" : "arrow.right.to.line", "Перенести панель") { right.toggle() }
            action("arrow.down.right.and.arrow.up.left", "Выйти из полноэкранного режима") { expanded = false }
        }.buttonStyle(.plain)
            .foregroundStyle(Color.black)
            .padding(.horizontal, 4)
            .background(.white.opacity(0.96), in: RoundedRectangle(cornerRadius: InkMode.active ? 0 : 13))
            .overlay(RoundedRectangle(cornerRadius: InkMode.active ? 0 : 13).stroke(.black.opacity(0.32)))
            .shadow(color: .black.opacity(0.09), radius: 5, y: 2)
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: right ? .topTrailing : .topLeading)
    }

    @AppStorage("eraserMode") private var eraseMode = EraseMode.whole

    private func action(_ name: String, _ label: String, _ work: @escaping () -> Void) -> some View {
        Button(action: work) { InkGlyph(name, size: 20).frame(width: 42, height: 44).contentShape(Rectangle()) }
            .accessibilityLabel(label)
    }
}
