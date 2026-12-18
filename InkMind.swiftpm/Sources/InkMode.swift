import SwiftUI

enum InkMode {
    @Observable fileprivate final class Display {
        var enabled = UserDefaults.standard.bool(forKey: "eInk") {
            didSet { UserDefaults.standard.set(enabled, forKey: "eInk") }
        }
    }
    private static let display = Display()
    static var active: Bool { display.enabled }
    @MainActor static func change() { display.enabled.toggle() }
    static let toggle = Notification.Name("InkMind.changeDisplay")
}

struct InkScreen:ViewModifier {
    @AppStorage("eInk") private var on=false
    @AppStorage("shade") private var shade=0.0
    var ordinaryShade:Double?=nil
    func body(content:Content)->some View {
        content
            .grayscale(on ? 1:0)
            .contrast(on ? 1.09:1)
            .symbolRenderingMode(.monochrome)
            .overlay {
                if on,let tile=PaperStock.tile {
                    Image(decorative:tile,scale:2,orientation:.up).resizable(resizingMode:.tile)
                        .opacity(0.074).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                }
                ReadingLight(shade:on ? shade : (ordinaryShade ?? shade))
            }
    }
}

// Keep the previous frame until its pixels reveal the new mode. The mask only
// subtracts opacity, so there is no intermediate wash of white or black.
struct ModeAnchor: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}

    @MainActor static func capture(_ view: UIView) -> UIImage? {
        guard let window = view.window, !window.bounds.isEmpty else { return nil }
        let bounds = window.bounds
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.screen.scale, 1900 / max(bounds.width, bounds.height))
        format.opaque = true
        var valid = false
        let result = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            valid = window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        return valid ? result : nil
    }
}

struct PixelCurtain: View {
    let image: UIImage
    let start: Date
    // A stationary, deterministic dither. Neighbouring groups overlap in time.
    private static let tiles: [Path] = {
        var seed: UInt64 = 4267
        var paths = Array(repeating: Path(), count: 32)
        for y in 0..<208 {
            for x in 0..<208 {
                seed = seed &* 6364136223846793005 &+ 1
                paths[Int(seed >> 59)].addRect(CGRect(x:x, y:y, width:1, height:1))
            }
        }
        return paths
    }()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
            let time = max(0, tick.date.timeIntervalSince(start) - 0.075)
            let progress = min(1.0, time / 0.83)
            Image(uiImage: image).resizable().mask {
                Canvas { context, size in
                    let step = max(size.width, size.height) / 208
                    guard step > 0 else { return }
                    context.scaleBy(x: step, y: step)
                    for i in Self.tiles.indices {
                        let t = min(1.0, max(0.0, (progress - 0.51 * Double(i) / 31.0) / 0.49))
                        if t >= 1 { continue }
                        let opacity = 1 - t*t*(3 - 2*t)
                        context.fill(Self.tiles[i], with: .color(.black.opacity(opacity)),
                                     style: FillStyle(antialiased: false))
                    }
                }
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct DisplayControls:View {
    @AppStorage("eInk") private var enabled=false
    var body:some View {
        Section {
            Toggle("Электронная бумага · E-ink",isOn:Binding(get:{enabled},set:{ value in
                if value != enabled { NotificationCenter.default.post(name:InkMode.toggle,object:nil) }
            }))
        } footer:{
            Text("Матовая монохромная страница с задержкой обновления. Перо пишет чёрным без задержки. При возврате цвета прежних рисунков сохранятся.")
        }
    }
}

struct InkGlyph: View {
    let name:String
    var size:CGFloat=24
    init(_ name:String,size:CGFloat=24){self.name=name;self.size=size}
    var body:some View {
        if InkMode.active {
            if Self.strokes[name] != nil || Self.tips[name] != nil {
                Canvas { ctx,area in
                    ctx.scaleBy(x:area.width/32,y:area.height/32)
                    func line(_ values:[Int],solid:Bool=false) {
                        var p=Path()
                        for n in stride(from:0,to:values.count-1,by:2) {
                            let pt=CGPoint(x:CGFloat(values[n]),y:CGFloat(values[n+1]))
                            if n==0 { p.move(to:pt) } else {p.addLine(to:pt)}
                        }
                        if solid {ctx.fill(p,with:.foreground)}
                        ctx.stroke(p,with:.foreground,style:StrokeStyle(lineWidth:1.85,lineCap:.round,lineJoin:.round))
                    }
                    if let tip=Self.tips[name] {
                        line([6,29,6,23,11,16,21,16,26,23,26,29])
                        line([6,23,26,23])
                        line(tip,solid:["highlighter","paintbrush.fill","paintbrush.pointed"].contains(name))
                    }
                    for value in Self.strokes[name] ?? [] {line(value)}
                }.frame(width:size,height:size).accessibilityHidden(true)
            } else {
                Image(systemName:name).symbolVariant(.none).fontWeight(.regular).symbolRenderingMode(.monochrome)
            }
        } else { Image(systemName:name) }
    }
    private static let tips:[String:[Int]]=[
        "pencil.tip":[13,16,13,9,16,4,19,9,19,16,16,16,16,2],
        "pencil":[11,16,11,10,16,2,21,10,21,16,21,10,11,10],
        "highlighter":[11,16,11,5,21,10,21,16,11,16],
        "fountainpen":[15,16,10,12,16,2,22,12,17,16,16,10],
        "pencil.line":[13,16,13,9,19,9,19,16,16,16,16,3],
        "paintbrush.fill":[9,16,9,9,23,6,23,16,9,16],
        "paintbrush.pointed":[13,16,11,12,12,8,16,2,20,8,21,12,19,16],
        "pencil.tip.crop.circle":[11,16,11,9,14,5,18,5,21,9,21,16]
    ]
    private static let strokes:[String:[[Int]]]=[
        "gamecontroller":[[3,17,5,10,8,7,12,7,15,9,18,9,21,7,25,7,28,10,30,20,29,25,26,26,21,21,11,21,6,26,3,25,2,22,3,17],[7,14,13,14],[10,11,10,17],[21,15,22,16,21,17,20,16,21,15],[24,11,25,12,24,13,23,12,24,11]],
        "square.grid.3x3":[[3,3,29,3,29,29,3,29,3,3],[12,3,12,29],[20,3,20,29],[3,12,29,12],[3,20,29,20],[6,6,8,6,8,9],[24,23,26,23,24,26,26,26]],
        "text.book.closed":[[26,4,9,4,6,6,6,26,8,28,26,28,26,4],[7,25,10,23,26,23],[12,10,21,10],[12,15,19,15]],
        "arrow.triangle.2.circlepath":[[5,13,9,7,15,5,21,6,26,10,20,10],[26,10,26,4],[27,19,23,25,17,27,11,26,6,22,12,22],[6,22,6,28]],
        "bookmark":[[7,4,25,4,25,29,16,22,7,29,7,4]],
        "rectangle.dashed":[[4,12,4,6,10,6],[22,6,28,6,28,12],[4,20,4,26,10,26],[28,20,28,26,22,26],[14,6,18,6],[14,26,18,26]],
        "list.bullet":[[4,7,6,7],[4,16,6,16],[4,25,6,25],[11,7,28,7],[11,16,28,16],[11,25,28,25]],
        "scribble.variable":[[5,24,7,12,13,5,15,7,11,18,10,26,20,10,24,8,23,15,17,26,28,18]],
        "eraser":[[3,21,18,5,29,15,17,27,10,27,3,21],[10,14,21,23],[16,27,29,27]],
        "lasso":[[4,4,9,4,9,9,4,9,4,4],[23,4,28,4,28,9,23,9,23,4],[4,23,9,23,9,28,4,28,4,23],[23,23,28,23,28,28,23,28,23,23],[14,6,14,7],[18,6,18,7],[14,26,14,25],[18,26,18,25],[6,14,6,15],[6,18,6,19],[26,14,26,15],[26,18,26,19]],
        "square.3.layers.3d":[[3,10,16,3,29,10,16,17,3,10],[3,16,16,23,29,16],[3,22,16,29,29,22]],
        "arrow.uturn.backward":[[10,7,4,13,10,19],[4,13,16,13,21,14,25,17,27,21,28,25]],
        "arrow.uturn.forward":[[22,7,28,13,22,19],[28,13,16,13,11,14,7,17,5,21,4,25]],
        "textformat":[[5,10,5,5,27,5,27,10],[16,5,16,27],[11,27,21,27]],
        "books.vertical":[[4,5,10,5,10,27,4,27,4,5],[14,5,14,27],[17,7,22,5,29,25,24,27,17,7],[4,21,10,21]],
        "calendar":[[4,7,28,7,28,28,4,28,4,7],[10,3,10,10],[22,3,22,10],[4,13,28,13],[10,18,13,18],[18,18,21,18],[10,23,13,23]],
        "book.closed":[[26,4,9,4,6,6,6,26,8,28,26,28,26,4],[7,25,10,23,26,23],[11,4,11,23]],
        "chart.bar":[[4,26,4,18,9,18,9,26],[14,26,14,11,19,11,19,26],[23,26,23,5,28,5,28,26],[3,27,29,27]],
        "link":[[13,10,8,10,3,15,4,22,10,25,16,22,18,18],[19,22,25,20,29,14,27,8,21,6,16,8,14,12],[12,18,20,13]],
        "pin":[[11,5,23,5,21,8,21,15,26,19,7,19,12,15,12,8,11,5],[16,19,16,29]],
        "slider.horizontal.3":[[3,7,9,7],[14,7,29,7],[10,4,14,4,14,10,10,10,10,4],[3,16,19,16],[23,16,29,16],[19,13,23,13,23,19,19,19,19,13],[3,25,9,25],[14,25,29,25],[10,22,14,22,14,28,10,28,10,22]],
        "square.and.arrow.up":[[10,13,5,13,5,28,27,28,27,13,22,13],[16,19,16,3],[10,9,16,3,22,9]],
        "note.text":[[6,4,26,4,26,21,19,28,6,28,6,4],[19,28,19,21,26,21],[11,10,21,10],[11,15,21,15]],
        "underline":[[7,4,7,15,9,19,13,22,19,22,23,19,25,15,25,4],[5,27,27,27]]
    ]
}
