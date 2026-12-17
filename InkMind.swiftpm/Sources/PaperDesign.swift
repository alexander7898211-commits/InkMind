import SwiftUI

enum Paper: String, CaseIterable {
    // Preserve the stored names of the original three themes.
    case light = "Светлая", paper = "Бумага", warm = "Кремовая", night = "Тёмная"

    var background: UIColor {
        if InkMode.active {return UIColor(white:0.937,alpha:1)}
        switch self {
        case .light: return UIColor(white: 0.96, alpha: 1)
        case .paper: return UIColor(red: 0.898, green: 0.894, blue: 0.862, alpha: 1)
        case .warm: return UIColor(red: 0.931, green: 0.887, blue: 0.789, alpha: 1)
        case .night: return UIColor(red: 0.115, green: 0.12, blue: 0.115, alpha: 1)
        }
    }

    var ink: UIColor {
        if InkMode.active {return .black}
        return self == .night ? UIColor(red: 0.83, green: 0.82, blue: 0.76, alpha: 1)
            : UIColor(red: 0.14, green: 0.139, blue: 0.124, alpha: 1)
    }
    var color: Color { Color(uiColor: background) }
    var print: Color { Color(uiColor: ink) }
    var scheme: ColorScheme { !InkMode.active && self == .night ? .dark : .light }
}

/// A tiny tile of stationary grain. No timer, animation or full-page bitmap.
struct PaperStock: View {
    @AppStorage("paperGrain") private var grain = 1.0
    let paper: Paper
    static let tile: CGImage? = {
        let n = 160
        var state: UInt32 = 197
        let pixels: [UInt8] = (0..<(n * n)).map { _ in
            state = state &* 1664525 &+ 1013904223
            return UInt8(state >> 24)
        }
        guard let source = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    var body: some View {
        paper.color.overlay {
            if let tile = Self.tile, !InkMode.active {
                Image(decorative: tile, scale: 2, orientation: .up)
                    .resizable(resizingMode: .tile).opacity(grain * (paper == .night ? 0.065 : 0.095))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ReadingLight: View {
    @AppStorage("warmth") private var warmth = 0.0
    let shade: Double
    var body: some View {
        let filter = warmth >= 0 ? Color(red: 1, green: 0.62, blue: 0.18)
                                : Color(red: 0.32, green: 0.61, blue: 1)
        filter.opacity(abs(warmth) * 0.15).overlay(Color.black.opacity(shade))
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    func printed(on paper: Paper, shade: Double? = nil) -> some View {
        self.foregroundStyle(paper.print)
            .tint(paper.print)
            .background(PaperStock(paper: paper).ignoresSafeArea())
            .modifier(InkScreen(ordinaryShade:shade))
            .preferredColorScheme(paper.scheme)
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle().fill(.primary.opacity(0.26)).frame(height: 0.5).accessibilityHidden(true)
    }
}

struct FolioMark: View {
    var body: some View {
        HStack(spacing: 7) {
            Hairline()
            Image(systemName: "diamond.fill").font(.system(size: 5))
            Hairline()
        }.frame(width: 64).accessibilityHidden(true)
    }
}

enum InkColor: String, CaseIterable {
    case seal = "Бордо", graphite = "Графит", brown = "Сепия", navy = "Чернильный", forest = "Хвойный"
    var dye: UIColor {
        if InkMode.active {return .black}
        switch self {
        case .seal: return UIColor(red: 0.39, green: 0.087, blue: 0.15, alpha: 1)
        case .graphite: return Paper.paper.ink
        case .brown: return UIColor(red: 0.265, green: 0.17, blue: 0.10, alpha: 1)
        case .navy: return UIColor(red: 0.09, green: 0.18, blue: 0.29, alpha: 1)
        case .forest: return UIColor(red: 0.09, green: 0.23, blue: 0.16, alpha: 1)
        }
    }

    func printed(on paper: Paper) -> UIColor {
        if InkMode.active || paper != .night { return dye }
        if self == .graphite { return paper.ink }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        dye.getRed(&r, green: &g, blue: &b, alpha: nil)
        return UIColor(red: 0.66 + r * 0.78, green: 0.66 + g * 0.78, blue: 0.66 + b * 0.78, alpha: 1)
    }
}

struct DyePicker: View {
    let title: String
    @Binding var selected: InkColor
    var body: some View {
        if !InkMode.active { VStack(alignment: .leading, spacing: 6) {
            Text(title + " · " + selected.rawValue).font(.subheadline)
            HStack(spacing: 12) {
                ForEach(InkColor.allCases, id: \.self) { color in
                    Button { selected = color } label: {
                        Circle().fill(Color(uiColor: color.dye)).frame(width: 29, height: 29)
                            .overlay { if selected == color { Image(systemName: "checkmark").foregroundStyle(.white) } }
                            .overlay(Circle().stroke(Color.secondary, lineWidth: 0.7)).padding(4)
                    }.buttonStyle(.plain).accessibilityLabel(color.rawValue)
                }
            }
        } }
    }
}
