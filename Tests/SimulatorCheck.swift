#if INK_CHECK && targetEnvironment(simulator)
import UIKit

@MainActor
enum SimulatorCheck {
    private static var captured = Set<String>()

    static func sample(_ book: Book) -> Passage? {
        guard let text = try? String(contentsOf: book.section(0), encoding: .utf8) else { return nil }
        let range = (text as NSString).range(of: "астролябия")
        guard range.location != NSNotFound else { return nil }
        return Passage(range: range, text: "астролябия", context: "", action: .explain)
    }

    static func frame(_ view: UIView, phase: InkPlayback.Phase, progress: Double) {
        guard let window = view.window else { return }
        let label: String
        switch phase {
        case .still: label = "01-book"
        case .absorb: label = progress > 0.46 ? "02-selected" : "03-absorb"
        case .reveal:
            if progress >= 1 { label = "07-answer" }
            else if progress >= 0.66 { label = "06-wet" }
            else if progress >= 0.41 { label = "05-letters" }
            else if progress >= 0.26 { label = "04-traces" }
            else { return }
        }
        guard captured.insert(label).inserted else { return }
        DispatchQueue.main.async {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let capture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).pngData { context in
                window.layer.render(in: context.cgContext)
            }
            try? capture.write(to: URL.documentsDirectory.appendingPathComponent(label + ".png"), options: .atomic)
        }
    }
}
#endif
