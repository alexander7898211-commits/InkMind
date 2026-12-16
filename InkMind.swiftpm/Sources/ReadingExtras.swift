import SwiftUI

struct QuillIcon: View {
    var body: some View {
        ZStack {
            Path { p in
                p.move(to:CGPoint(x:3,y:25))
                p.addQuadCurve(to:CGPoint(x:17,y:9),control:CGPoint(x:7,y:17))
                p.move(to:CGPoint(x:6,y:20))
                p.addCurve(to:CGPoint(x:20,y:4),control1:CGPoint(x:6,y:11),control2:CGPoint(x:14,y:4))
                p.addQuadCurve(to:CGPoint(x:17,y:14),control:CGPoint(x:20,y:10))
                p.addLine(to:CGPoint(x:13,y:15));p.addLine(to:CGPoint(x:15,y:16))
                p.addQuadCurve(to:CGPoint(x:6,y:20),control:CGPoint(x:11,y:20))
            }.stroke(style:StrokeStyle(lineWidth:1.55,lineCap:.round,lineJoin:.round))
            Image(systemName:"sparkle").font(.system(size:10,weight:.medium)).offset(x:9,y:-9)
        }.frame(width:28,height:28)
    }
}
struct BookClip:Identifiable {
    let id=UUID()
    let image:UIImage
}
struct ClipOptions:View {
    let image:UIImage
    let book:Book
    let section:Int
    let offset:Int
    @Environment(\.dismiss) private var dismiss
    @State private var note=""
    @State private var share=false
    @State private var reading=false
    @State private var status=""
    @ObservedObject private var pads=PadStore.shared
    @AppStorage("paper") private var paper=Paper.paper
    var body:some View {
        VStack(spacing:18) {
            HStack {Text("Вырезка").font(.system(.title,design:.serif));Spacer();Button("Готово"){dismiss()}}
            Image(uiImage:image).resizable().scaledToFit().shadow(color:.black.opacity(0.13),radius:6,y:4)
            TextField("Подпись или распознанный текст",text:$note,axis:.vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
            Button("Распознать текст"){reading=true;Task{let result=await WrittenText.read(image);reading=false
                if result.isEmpty{status="Текст не найден"}else{note=result}
            }}.disabled(reading)
            if reading {ProgressView()}
            HStack(spacing:18){
                Button {
                    let item=WallObject(caption:note.isEmpty ? book.title:note,kind:"Вырезка",bookID:book.id,section:section,offset:offset)
                    if WallStore.shared.put(item,image:image){dismiss()}else{status=WallStore.shared.issue ?? ""}
                }label:{Label("На стену",systemImage:"pin")}
                Menu {
                    Button("Новый блокнот"){insert(nil)}
                    ForEach(pads.pads){pad in Button(pad.title){insert(pad)}}
                }label:{Label("В блокнот",systemImage:"book.closed")}
                Button{share=true}label:{Image(systemName:"square.and.arrow.up")}.accessibilityLabel("Поделиться")
            }.buttonStyle(.bordered)
            Text(status).font(.footnote)
        }.padding(24).printed(on:paper).sheet(isPresented:$share){SystemShare(item:image)}
    }
    private func insert(_ dest:PadFile?){
        var pad=dest ?? PadFile(title:"Вырезки · "+book.title,pages:[])
        pad.pages.append(PadPage(text:note,picture:image.pngData()))
        if pads.save(pad){dismiss()}else{status=pads.issue ?? ""}
    }
}
struct MarginTools:View {
    let paper:Paper
    let tool:MarkTool
    let pick:(MarkTool)->Void
    @AppStorage("railOpacity") private var opacity=0.94
    var body:some View {
        ScrollView(.vertical,showsIndicators:false){
            VStack(spacing:4){
                ForEach(MarkTool.tools,id:\.self){mode in
                    Button{pick(mode)}label:{
                        Image(systemName:mode.symbol).frame(width:38,height:40)
                            .foregroundStyle(mode==tool ? paper.color:paper.print)
                            .background(mode==tool ? paper.print:.clear,in:Circle())
                    }.accessibilityLabel(mode.rawValue)
                }
            }.padding(4)
        }.frame(width:46).frame(maxHeight:360).background(paper.color.opacity(opacity),in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).stroke(paper.print.opacity(0.2)))
            .shadow(color:.black.opacity(0.08),radius:4,y:3).padding(.horizontal,4)
    }
}
struct InkLook: View {
    @AppStorage("leftHand") private var leftHand=false
    @AppStorage("sideTools") private var side=true
    @AppStorage("railOpacity") private var opacity=0.94
    @AppStorage("snapShapes") private var snap=true
    @AppStorage("paperGrain") private var grain=1.0
    var body:some View {
        Group {
            Toggle("Боковая панель пера",isOn:$side)
            Toggle("Панель справа для левшей",isOn:$leftHand)
            HStack {Text("Фон панели");Slider(value:$opacity,in:0.36...1)}
            HStack {Text("Фактура бумаги");Slider(value:$grain,in:0...1.8)}
            Toggle("Выравнивать фигуры при задержке",isOn:$snap)
        }.font(.subheadline)
    }
}
