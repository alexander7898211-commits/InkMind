import SwiftUI

struct MindBackground: View {
    @Binding var value: Int?
    @State private var draft: Color?
    private let presets = [MindLayout.graphite,0x101010,0x192331,0x232029,0xEDE9DF,0xFFFFFF]
    private var current: Int { value ?? MindLayout.graphite }

    private func color(_ rgb: Int) -> Color {
        Color(.sRGB,red:Double(rgb >> 16)/255,green:Double((rgb >> 8) & 255)/255,blue:Double(rgb & 255)/255)
    }
    private func save(_ color: Color) {
        guard let converted = UIColor(color).cgColor.converted(to:CGColorSpace(name:CGColorSpace.sRGB)!,intent:.defaultIntent,options:nil),
              let values = converted.components, values.count >= 3 else { return }
        let number = values.prefix(3).reduce(0) { ($0 << 8) | min(255,max(0,Int(($1*255).rounded()))) }
        if number != current { value = number }
    }
    var body: some View {
        VStack(spacing:9) {
            ColorPicker("Цвет фона",selection:Binding(get:{ draft ?? color(current) },set:{ draft = $0 }),supportsOpacity:false)
            HStack {
                ForEach(presets,id:\.self) { rgb in
                    Button { draft = nil; value = rgb } label: {
                        Circle().fill(color(rgb)).frame(width:30,height:30)
                            .overlay(Circle().stroke(.primary.opacity(0.35),lineWidth:1))
                            .overlay { if current == rgb { Circle().stroke(Color.accentColor,lineWidth:2).padding(-3) } }
                    }.buttonStyle(.plain).accessibilityLabel(rgb == MindLayout.graphite ? "Графит" : String(format:"#%06X",rgb))
                    Spacer(minLength:0)
                }
                Button { draft = nil; value = nil } label: { Image(systemName:"arrow.counterclockwise") }.accessibilityLabel("Вернуть графит")
            }
        }
        .task(id:draft) {
            guard let draft else { return }
            do { try await Task.sleep(for:.milliseconds(125)) } catch { return }
            save(draft)
        }
        .onDisappear { if let draft { save(draft) } }
    }
}
