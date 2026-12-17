import SwiftUI

struct PadCover:View {
    let pad:PadFile
    static let names = ["Каштан","Хвоя","Индиго","Корица","Бордо","Графит","Лён","Море","Слива","Охра","Туман","Роза"]
    static let pigments = [0x764537,0x334E42,0x2F425D,0x9F6334,0x6E303D,0x393834,0xBAA987,0x235665,0x573454,0xC89D55,0xB4C3C9,0xC79B9B]
    static let seals = ["leaf","moon.stars","sun.max","mountain.2","pencil.tip","book.closed","sparkles","heart","globe","flask","music.note","camera","brain","briefcase","graduationcap","pawprint","bookmark","feather","airplane","house"]
    static func color(_ n:Int)->Color {
        let c = pigments[pigments.indices.contains(n) ? n:0]
        return Color(red:Double(c >> 16)/255,green:Double((c>>8)&255)/255,blue:Double(c&255)/255)
    }
    private var tone:Color {Self.color(pad.coverFinish ?? Int(pad.id.uuid.0)%6)}
    private var gold:Color { [6,9,10,11].contains(pad.coverFinish ?? -1) ? Color(white:0.14) : InkMode.active ? .white:Color(red:0.98,green:0.88,blue:0.65) }
    var body:some View {
        GeometryReader { geo in
            let w=geo.size.width
            let h=geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius:9).fill(Color(white:0.84)).offset(x:2,y:5)
                    .overlay(RoundedRectangle(cornerRadius:9).stroke(.black.opacity(0.35),lineWidth:0.7).offset(x:2,y:4))
                ZStack {
                    tone
                    LinearGradient(colors:[.white.opacity(0.11),.clear,.black.opacity(0.15)],startPoint:.topLeading,endPoint:.bottomTrailing)
                    if let tile=PaperStock.tile {
                        Image(decorative:tile,scale:1,orientation:.up).resizable(resizingMode:.tile).blendMode(.overlay).opacity(0.27)
                    }
                    RoundedRectangle(cornerRadius:6).inset(by:6).stroke(gold.opacity(0.5),style:StrokeStyle(lineWidth:0.6,dash:[3,2]))
                    VStack(spacing:h*0.07) {
                        InkGlyph(pad.coverSeal ?? "leaf",size:w*0.15).font(.system(size:w*0.15,weight:.light))
                        Rectangle().frame(width:w*0.3,height:0.6)
                        Text(pad.title).font(.system(size:w*0.118,weight:.medium,design:.serif))
                            .minimumScaleFactor(0.6).lineLimit(4).multilineTextAlignment(.center)
                    }.padding(.horizontal,w*0.19).foregroundStyle(gold)
                    HStack(spacing:0){
                        LinearGradient(colors:[.black.opacity(0.62),.white.opacity(0.08),.black.opacity(0.26),.black.opacity(0.64),.clear],startPoint:.leading,endPoint:.trailing)
                            .frame(width:w*0.15)
                        Spacer()
                        if pad.elastic != false {
                            LinearGradient(colors:[.black.opacity(0.32),.black.opacity(0.65),.black.opacity(0.42)],startPoint:.leading,endPoint:.trailing)
                                .frame(width:w*0.055).shadow(radius:2,x:1).padding(.trailing,w*0.08)
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius:9))
                Rectangle().fill(tone).frame(width:10,height:14).position(x:w*0.72,y:h+6)
            }.shadow(color:.black.opacity(0.12),radius:3,x:1,y:4)
        }.aspectRatio(0.74,contentMode:.fit)
    }
}

struct PadCoverOptions:View {
    @Binding var pad:PadFile
    var body:some View {
        Section("Переплёт") {
            HStack(spacing:24) {
                PadCover(pad:pad).frame(width:110,height:158)
                VStack(alignment:.leading,spacing:15) {
                    if !InkMode.active {
                        let chosen=pad.coverFinish ?? Int(pad.id.uuid.0)%6
                        Text("Кожа · "+(PadCover.names.indices.contains(chosen) ? PadCover.names[chosen]:"Каштан")).font(.subheadline)
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:38),spacing:5)],spacing:5){
                            ForEach(PadCover.names.indices,id:\.self){ i in
                                Button{pad.coverFinish=i}label:{
                                    Circle().fill(PadCover.color(i)).frame(width:32,height:32)
                                        .overlay(Circle().stroke(Color.primary,lineWidth:1.6).padding(-3).opacity(chosen==i ? 1:0))
                                        .frame(width:38,height:40)
                                }.buttonStyle(.plain).accessibilityLabel(PadCover.names[i])
                                    .accessibilityAddTraits(chosen==i ? .isSelected:[])
                            }
                        }
                    }
                    Toggle("Резинка",isOn:Binding(get:{pad.elastic ?? true},set:{pad.elastic=$0}))
                }
            }
            Text("Знак на обложке").font(.subheadline)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:42))]) {
                ForEach(PadCover.seals,id:\.self) { icon in
                    Button {pad.coverSeal=icon} label:{
                        InkGlyph(icon).frame(width:40,height:40)
                            .background((pad.coverSeal ?? "leaf")==icon ? Color.primary.opacity(0.14):.clear)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
