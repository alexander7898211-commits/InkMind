import SwiftUI

/// The jacket also becomes the embedded JPEG in the downloaded edition.
struct ClassicCover: View {
    let item: Classic
    var mono = false

    private var ground: Color {
        if mono { return item.id.isMultiple(of:2) ? .black : Color(white:0.93) }
        let tones = [0x203D3A,0x793537,0x233653,0x8D4B2D,0x374C61,0x535535,0x57344C,0xA16039]
        let n = tones[item.id % tones.count]
        return Color(red:Double(n >> 16)/255,green:Double((n >> 8) & 255)/255,blue:Double(n & 255)/255)
    }
    private var ink: Color {
        mono ? (item.id.isMultiple(of:2) ? .white : .black) : Color(red:1,green:0.95,blue:0.82)
    }
    private var foil: Color {
        mono ? ink : Color(red:0.94,green:0.78,blue:0.5)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                ground
                Rectangle().inset(by:w * 0.058).stroke(foil.opacity(0.65),lineWidth:max(0.6,w * 0.004))
                ornament.frame(width:w * 0.72,height:w * 0.65).offset(y:h * 0.127)
                VStack(spacing:0) {
                    Text(item.author.uppercased())
                        .font(.system(size:w * 0.066,weight:.medium))
                        .tracking(w * 0.006).foregroundStyle(foil)
                        .lineLimit(2).minimumScaleFactor(0.55).frame(height:h * 0.096)
                    Text(item.title).font(.system(size:w * 0.133,weight:.semibold,design:.serif))
                        .lineLimit(4).minimumScaleFactor(0.36)
                        .frame(maxWidth:.infinity).frame(height:h * 0.246)
                    Spacer(minLength:0)
                    Text("INKMIND").tracking(w * 0.022)
                        .font(.system(size:w * 0.05,weight:.medium,design:.serif))
                        .foregroundStyle(foil).lineLimit(1)
                }
                .multilineTextAlignment(.center).foregroundStyle(ink)
                .padding(.horizontal,w * 0.088).padding(.vertical,h * 0.067)
                if !mono {
                    LinearGradient(stops:[.init(color:.black.opacity(0.3),location:0),
                                          .init(color:.white.opacity(0.11),location:0.29),
                                          .init(color:.black.opacity(0.24),location:0.64),
                                          .init(color:.clear,location:1)],
                                   startPoint:.leading,endPoint:.trailing)
                        .frame(width:w * 0.053).frame(maxWidth:.infinity,alignment:.leading)
                }
            }.clipped()
        }.aspectRatio(0.70,contentMode:.fit).accessibilityHidden(true)
    }

    private var ornament: some View {
        Canvas { context,size in
            let w = size.width, h = size.height
            let midpoint = CGPoint(x:w/2,y:h/2)
            let stroke = max(0.55,w * 0.006)
            let color = GraphicsContext.Shading.color(foil)
            func circle(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) -> Path {
                Path(ellipseIn:CGRect(x:w*(x-r),y:h*y-w*r,width:2*w*r,height:2*w*r))
            }
            switch (item.id / 3) % 4 {
            case 0,1:
                let sea = (item.id / 3) % 4 == 0
                context.fill(circle(sea ? 0.61:0.38,0.28,0.112),with:color)
                for j in 0..<12 {
                    let step = CGFloat(j)
                    var path = Path()
                    for i in 0...68 {
                        let t = CGFloat(i) / 68
                        let x = w * (0.04 + 0.92 * t)
                        let y = h * (0.46 + 0.034 * step)
                        let wave = sea ? sin(t * 8 + step * 0.26) * 0.055 :
                            abs(t - 0.62) * 0.47 - 0.115 + sin(t * 16 + step * 0.11) * 0.058
                        let p = CGPoint(x:x,y:y + h * wave)
                        if i==0 { path.move(to:p) } else { path.addLine(to:p) }
                    }
                    context.stroke(path,with:color,lineWidth:stroke)
                }
            default:
                let petals = (item.id / 3) % 4 == 2
                context.stroke(circle(0.5,0.5,0.393),with:color,lineWidth:stroke)
                context.fill(circle(0.5,0.5,0.042),with:color)
                context.translateBy(x:midpoint.x,y:midpoint.y)
                let n = petals ? 16 : 7
                for _ in 0..<n {
                    let box = petals ? CGRect(x:-0.068*w,y:-0.36*w,width:0.136*w,height:0.306*w)
                                     : CGRect(x:-0.142*w,y:-0.38*w,width:0.284*w,height:0.76*w)
                    context.stroke(Path(ellipseIn:box),with:color,lineWidth:stroke)
                    context.rotate(by:.degrees((petals ? 360.0 : 180.0) / Double(n)))
                }
            }
        }
    }

    @MainActor static func jpeg(_ item: Classic) -> Data? {
        let renderer = ImageRenderer(content:ClassicCover(item:item).frame(width:490,height:700)
            .environment(\.dynamicTypeSize,.medium))
        renderer.scale = 1
        return renderer.uiImage?.jpegData(compressionQuality:0.9)
    }
}
