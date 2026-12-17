import SwiftUI

enum InkMode {
    static var active:Bool { UserDefaults.standard.bool(forKey:"eInk") }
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

// Precomputed paths let the outgoing and incoming prints share the same tiny
// grains. Only their coverage changes, with a solid frame at the mode switch.
struct PixelCurtain: View {
    let start: Date
    var reverse = false
    private static let tiles: [Path] = {
        var seed: UInt64 = 4267
        func noise() -> Double {
            seed = seed &* 6364136223846793005 &+ 1
            return Double(seed >> 40) / 16777216
        }
        var paths = Array(repeating: Path(), count: 48)
        for y in 0..<192 {
            for x in 0..<160 {
                let u = (Double(x) - 6) / 160
                let v = (Double(y) - 22) / 192
                let radius = hypot(u, v)
                let contour = 0.035 * sin(13*u + 7*v) + 0.023 * cos(15*v - 8*u)
                let time = 0.5 * radius + contour + 0.19 * noise() + 0.13 * noise()
                let n = min(47, max(0, Int(time * 48)))
                paths[n].addRect(CGRect(x: CGFloat(x), y: CGFloat(y), width: 1.08, height: 1.08))
            }
        }
        return paths
    }()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
            let time = max(0,tick.date.timeIntervalSince(start))
            let closing = time < 0.43
            let progress = min(1.0, max(0.0, closing ? time / 0.36 : (time - 0.43) / 0.43))
            let edge = Int(48 * progress)
            Canvas { graphics, size in
                graphics.scaleBy(x: size.width / 160, y: size.height / 192)
                for i in Self.tiles.indices {
                    let distance = closing ? edge - i - 1 : i - edge
                    if distance < 0 { continue }
                    let front = min(1.0, Double(distance) / 7.0)
                    let fade = min(1.0, min(progress,1-progress) * 9)
                    let imprint = (1 - front) * fade * (closing ? 0.64 : 0.40)
                    let shade = (reverse ? 0.92 : 0.96) - imprint - (i % 3 == 0 ? 0.018 : 0)
                    graphics.fill(Self.tiles[i], with: .color(Color(white:shade)))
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
