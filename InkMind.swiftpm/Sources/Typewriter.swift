import SwiftUI
import CoreText

private enum RibbonInk {
    static let face: String = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "IBMPlexMono-Bold", withExtension: "ttf") ??
            bundle.url(forResource: "IBMPlexMono-Bold", withExtension: "ttf", subdirectory: "Resources") else { return "Courier-Bold" }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return "IBMPlexMono-Bold"
    }()

    // Fixed holes in the ribbon, in points, so already printed letters never flicker.
    static let grain: UIImage = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 110, height: 82))
        return renderer.image { output in
            let c = output.cgContext
            c.setFillColor(UIColor.black.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 110, height: 82))
            c.setBlendMode(.destinationOut)
            var seed: UInt64 = 5127
            func value() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1
                return CGFloat(seed >> 48) / 65535
            }
            for _ in 0..<900 {
                c.setFillColor(UIColor.black.withAlphaComponent(0.35 + value() * 0.65).cgColor)
                c.fillEllipse(in: CGRect(x: value() * 110, y: value() * 82, width: 0.4 + value() * 1.65, height: 0.4 + value()))
            }
        }
    }()
}

struct MachineText: View {
    let text: String
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var printed = ""
    private var immediate: Bool { !animated || reduced || voiceOver }

    var body: some View {
        let visible = immediate ? text : printed
        Text(verbatim: visible + (visible != text || text.isEmpty ? "▌" : ""))
            .font(.custom(RibbonInk.face, size: 22, relativeTo: .body))
            .tracking(1.05).lineSpacing(1)
            .foregroundStyle(Color.black)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .mask { Image(uiImage: RibbonInk.grain).resizable(resizingMode: .tile) }
            .scaleEffect(x: 1.13, y: 0.88, anchor: .topLeading)
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in max(1, width * 0.88 - 40) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text.isEmpty ? "Готовлю ответ" : text)
            .task(id: text) {
                guard !immediate else { printed = text; return }
                if !text.hasPrefix(printed) { printed = "" }
                let letters = Array(text.dropFirst(printed.count))
                let step = max(1, (letters.count + 53) / 54)
                var index = 0
                while index < letters.count && !Task.isCancelled {
                    let end = min(index + step, letters.count)
                    printed.append(contentsOf: letters[index..<end])
                    index = end
                    if index < letters.count {
                        do { try await Task.sleep(for: .milliseconds(index % 5 == 0 ? 34 : 24)) }
                        catch { return }
                    }
                }
            }
    }
}

struct TypewriterTab: View {
    let text: String
    let animated: Bool
    var close: (() -> Void)?
    @AppStorage("paper") private var paper = Paper.paper

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 10) {
                    InkGlyph("text.alignleft").frame(width: 17)
                    Text("Ответ").font(.system(.footnote, design: .monospaced, weight: .bold))
                }.foregroundStyle(paper.color).padding(.horizontal, 15).frame(height: 32)
                    .background(Color.black)
                Spacer()
                if let close {
                    Button(action: close) { InkGlyph("xmark").frame(width: 44, height: 36) }
                        .buttonStyle(.plain).accessibilityLabel("Закрыть ответ")
                }
            }.background(paper.color)
            Rectangle().fill(Color.black).frame(height: 1)
            ScrollView {
                MachineText(text: text, animated: animated).padding(.horizontal, 20).padding(.vertical, 16)
                    .textSelection(.enabled)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minHeight: 76, maxHeight: 232)
            .fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(Color.black)
            .background(PaperStock(paper: paper))
            .overlay(Rectangle().stroke(Color.black, lineWidth: 1.25))
            .background(Color.black.offset(x: 3, y: 4))
            .frame(maxWidth: 740)
            .padding(.horizontal, 20).padding(.bottom, 14)
    }
}
