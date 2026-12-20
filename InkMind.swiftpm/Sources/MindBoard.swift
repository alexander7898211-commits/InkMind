import SwiftUI
import PencilKit

struct MindBoard: View {
    @ObservedObject var store: MindStore
    let open: (MindNote) -> Void
    let legacy: () -> Void
    @State private var surface = MindSurface()
    @State private var owner: UUID?
    @State private var past = [MindSurface]()
    @State private var selection = Set<UUID>()
    @State private var offset = CGSize.zero
    @State private var zoom: CGFloat = 1
    @State private var adding = false
    @State private var creating = false
    @State private var name = ""
    @State private var multi = false
    @State private var sketching = false
    @State private var brush = Brush.ink
    @State private var tint = 1
    @State private var showCards = true
    @State private var showLinks = true
    @State private var showInk = true
    @State private var share: ExportSheet?
    @Environment(\.scenePhase) private var phase
    @State private var viewport = CGSize.zero
    @State private var underlay: UIImage?
    @State private var search = ""
    @GestureState private var pan = CGSize.zero
    @GestureState private var dragging = CGSize.zero
    @GestureState private var moving: UUID?
    @GestureState private var pinch: CGFloat = 1
    @StateObject private var doc = DrawingDocument()
    @AppStorage("paper") private var paper = Paper.paper
    private let styles = ["Точки","Клетка","Бумага","Пробка"]
    private var scale: CGFloat { max(0.08,min(4,zoom*pinch)) }
    private var origin: CGPoint { .init(x:viewport.width/2+offset.width+pan.width,y:viewport.height/2+offset.height+pan.height) }
    private func transform() -> CGAffineTransform {
        CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:origin.x,ty:origin.y)
    }
    private func refreshDrawing() {
        guard let data = surface.ink, let d = try? PKDrawing(data:data),viewport.width > 0 else { underlay = nil; return }
        underlay = d.transformed(using:transform()).image(from:CGRect(origin:.zero,size:viewport),scale:1.6)
    }
    private func load(_ value: MindSurface) {
        surface = value; selection = []; past = []; zoom = 1; offset = .zero; refreshDrawing()
    }
    private func write(_ value: MindSurface,undo: Bool = false) {
        guard owner == store.space.id, !store.closed else { return }
        if store.change(reindex:false,{ space in
            if let i = space.surfaces.firstIndex(where:{ $0.id == value.id }) { space.surfaces[i] = value }
            else { space.surfaces.append(value) }
        }) {
            if !undo { past.append(surface); past = Array(past.suffix(16)) }
            surface = value
        }
    }
    private func position(_ id: UUID) -> CGPoint {
        guard let xy = surface.positions[id] else { return .zero }
        let active = moving == id || (moving.map { selection.contains($0) } == true && selection.contains(id))
        return .init(x:origin.x+xy.x*scale+(active ? dragging.width : 0),y:origin.y+xy.y*scale+(active ? dragging.height : 0))
    }
    private func move(_ id: UUID, _ delta: CGSize) {
        var next = surface
        for key in selection.contains(id) ? selection : Set([id]) {
            if let point = next.positions[key] { next.positions[key] = .init(x:point.x+delta.width/scale,y:point.y+delta.height/scale) }
        }
        write(next)
    }
    private func focusAll() {
        var rect = CGRect.null
        for xy in surface.positions.values { rect = rect.union(CGRect(x:xy.x-110,y:xy.y-65,width:220,height:130)) }
        if let data = surface.ink, let d = try? PKDrawing(data:data) { rect = rect.union(d.bounds) }
        guard !rect.isNull else { zoom = 1; offset = .zero; refreshDrawing(); return }
        zoom = min(2,max(0.08,min(viewport.width/max(1,rect.width),viewport.height/max(1,rect.height))*0.9))
        offset = CGSize(width:-rect.midX*zoom,height:-rect.midY*zoom)
        refreshDrawing()
    }
    private func startInk() {
        let d = surface.ink.flatMap { try? PKDrawing(data:$0) } ?? PKDrawing()
        doc.load(d.transformed(using:transform()).dataRepresentation())
        sketching = true; showInk = true
    }
    private func finishInk() {
        guard sketching else { return }
        var copy = surface
        copy.ink = doc.canvas.drawing.transformed(using:transform().inverted()).dataRepresentation()
        write(copy); sketching = false; refreshDrawing()
    }
    private var toolbar: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:18) {
                if sketching {
                    Button("Готово") { finishInk() }.fontWeight(.semibold)
                    ForEach(Brush.basic,id:\.rawValue) { b in Button { brush = b } label: { Image(systemName:b.symbol).opacity(brush == b ? 1 : 0.45) } }
                    if !InkMode.active {
                        ForEach(0..<6,id:\.self) { i in
                            Button { tint = i } label: { Circle().fill(MindPalette.swatch(i)).frame(width:24,height:24).overlay(Circle().stroke(paper.print,lineWidth:tint == i ? 2 : 0)) }
                        }
                    }
                    if brush == .erase { EraserPicker() }
                    Button { doc.undo() } label: { Image(systemName:"arrow.uturn.backward") }.disabled(!doc.canUndo)
                } else {
                    Menu {
                        ForEach(store.space.surfaces) { b in Button(b.title) { load(b) } }
                        Button("Новый холст",systemImage:"plus") { name = ""; creating = true }
                        Button("Стены с физикой",systemImage:"pin",action:legacy)
                    } label: { Label(surface.title,systemImage:"rectangle.stack").lineLimit(1) }
                    Button { adding = true } label: { Label("Запись",systemImage:"plus") }
                    Button { startInk() } label: { Image(systemName:"pencil.tip") }.accessibilityLabel("Рисование")
                    Button { multi.toggle(); selection = [] } label: { Image(systemName:multi ? "checkmark.circle.fill":"checkmark.circle") }.accessibilityLabel("Несколько карточек")
                    Button { if let last = past.popLast() { write(last,undo:true); selection = []; refreshDrawing() } } label: { Image(systemName:"arrow.uturn.backward") }.disabled(past.isEmpty)
                    Button { focusAll() } label: { Image(systemName:"scope") }.accessibilityLabel("Весь холст")
                    Menu {
                        ForEach(styles.indices,id:\.self) { i in Button(styles[i]) { var next = surface; next.style = i; write(next) } }
                        Divider()
                        Toggle("Карточки",isOn:$showCards)
                        Toggle("Связи",isOn:$showLinks)
                        Toggle("Рисунок",isOn:$showInk)
                    } label: { Image(systemName:"square.3.layers.3d") }
                    Button { export() } label: { Image(systemName:"square.and.arrow.up") }.accessibilityLabel("Экспорт видимой области")
                    Button("Стены",systemImage:"pin",action:legacy)
                    Text("\(Int(zoom*100))%").font(.caption.monospacedDigit())
                }
            }.padding(.horizontal,20).frame(height:52)
        }.buttonStyle(.plain)
    }
    private var background: some View {
        Canvas { ctx,size in
            let bg = surface.style == 3 && !InkMode.active ? Color(red:0.66,green:0.48,blue:0.31) : paper.color
            ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.color(bg))
            if surface.style != 2 {
                let step = max(11,26*scale)
                var path = Path()
                var x = origin.x.truncatingRemainder(dividingBy:step)
                while x < size.width {
                    if surface.style == 1 { path.move(to:.init(x:x,y:0));path.addLine(to:.init(x:x,y:size.height)) }
                    var y = origin.y.truncatingRemainder(dividingBy:step)
                    while y < size.height {
                        if surface.style == 1 {
                            if x <= step { path.move(to:.init(x:0,y:y));path.addLine(to:.init(x:size.width,y:y)) }
                        } else { path.addEllipse(in:.init(x:x,y:y,width:1.4,height:1.4)) }
                        y += step
                    }
                    x += step
                }
                ctx.stroke(path,with:.color(paper.print.opacity(0.15)),lineWidth:0.75)
            }
            if showLinks {
                var links = Path()
                for e in store.index.links where surface.positions[e.from] != nil && surface.positions[e.to] != nil {
                    let a = position(e.from), b = position(e.to), x = (a.x+b.x)/2
                    links.move(to:a);links.addCurve(to:b,control1:.init(x:x,y:a.y),control2:.init(x:x,y:b.y))
                }
                ctx.stroke(links,with:.color(InkMode.active ? .black : Color(red:0.63,green:0.22,blue:0.21)),lineWidth:1.8)
            }
        }
    }
    private func tile(_ note: MindNote) -> some View {
        let k = store.space.kind(note.kind)
        return VStack(alignment:.leading,spacing:6) {
            Label(note.kind,systemImage:k.symbol).font(.caption2.weight(.semibold))
            Text(note.display).font(.system(.headline,design:.serif)).lineLimit(2)
            if note.text != note.display { Text(note.text).font(.caption).lineLimit(2).opacity(0.72) }
            Spacer(minLength:0)
        }.padding(12).frame(width:188,height:112,alignment:.leading)
            .background(paper.color).background(.white)
            .overlay(RoundedRectangle(cornerRadius:11).fill(MindPalette.swatch(k.tint).opacity(0.14)))
            .clipShape(RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).stroke(paper.print.opacity(selection.contains(note.id) ? 1:0.22),lineWidth:selection.contains(note.id) ? 2.5:0.8))
            .shadow(color:.black.opacity(0.1),radius:4,y:3)
            .scaleEffect(scale).frame(width:188*scale,height:112*scale).contentShape(Rectangle())
            .onTapGesture(count:2) { open(note) }
            .onTapGesture { if !multi { selection = [note.id] } else if !selection.insert(note.id).inserted { selection.remove(note.id) } }
            .gesture(DragGesture(minimumDistance:5,coordinateSpace:.named("mind-board"))
                .updating($moving) { _,state,_ in state = note.id }
                .updating($dragging) { value,state,_ in state = value.translation }
                .onEnded { v in move(note.id,v.translation) })
            .position(position(note.id))
    }
    private var canvas: some View {
        ZStack {
            background.contentShape(Rectangle()).onTapGesture { selection = [] }
                .gesture(DragGesture().updating($pan) { v,s,_ in s = v.translation }.onEnded { v in
                    offset.width += v.translation.width; offset.height += v.translation.height; refreshDrawing()
                })
            if showCards {
                ForEach(surface.order,id:\.self) { id in
                    if let n = store.index.nodes[id] { tile(n) }
                }
            }
            if showInk && !sketching, let underlay { Image(uiImage:underlay).resizable().allowsHitTesting(false) }
        }.frame(width:viewport.width,height:viewport.height).clipped()
    }
    private var mini: some View {
        Canvas { ctx,size in
            var bounds = CGRect(x:-origin.x/scale,y:-origin.y/scale,width:viewport.width/scale,height:viewport.height/scale)
            let view = bounds
            for point in surface.positions.values { bounds = bounds.union(CGRect(x:point.x-90,y:point.y-55,width:180,height:110)) }
            let z = min(size.width/max(1,bounds.width),size.height/max(1,bounds.height))
            ctx.translateBy(x:size.width/2,y:size.height/2); ctx.scaleBy(x:z,y:z); ctx.translateBy(x:-bounds.midX,y:-bounds.midY)
            for p in surface.positions.values {
                ctx.fill(Path(CGRect(x:p.x-90,y:p.y-55,width:180,height:110)),with:.color(paper.print.opacity(0.6)))
            }
            ctx.stroke(Path(view),with:.color(paper.print),lineWidth:1/z)
        }.padding(8).frame(width:126,height:88).background(paper.color,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(paper.print.opacity(0.2))).onTapGesture { focusAll() }
    }
    private var actions: some View {
        HStack {
            Text("\(selection.count)")
            if selection.count == 1,let id = selection.first,let n = store.index.nodes[id] {
                Button("Открыть") { open(n) }
            }
            if selection.count == 2 {
                Button("Связать") {
                    let ordered = surface.order.filter { selection.contains($0) }
                    if ordered.count == 2, var a = store.index.nodes[ordered[0]] {
                        let arc = MindArc(target:ordered[1],label:"Связано")
                        if !a.links.contains(arc) { a.links.append(arc); store.put(a) }
                    }
                }
            }
            Button("Наверх") {
                var next = surface
                next.order = surface.order.filter { !selection.contains($0) } + surface.order.filter { selection.contains($0) }
                write(next)
            }
            Button("Снять с холста") {
                var next = surface; next.order.removeAll { selection.contains($0) }
                for id in selection { next.positions[id] = nil }
                write(next); selection = []
            }
        }.padding().background(.regularMaterial,in:Capsule())
    }
    private func export() {
        let renderer = ImageRenderer(content:canvas.foregroundStyle(paper.print))
        renderer.scale = 2
        if let picture = renderer.uiImage { share = ExportSheet(item:picture) }
    }
    private var chooser: some View {
        NavigationStack {
            List(store.space.notes.filter { $0.live && $0.matches(search) && surface.positions[$0.id] == nil }) { n in
                Button(n.display) {
                    var next = surface
                    next.order.append(n.id)
                    let drift = Double(next.order.count % 5 - 2)*28
                    next.positions[n.id] = MindXY(x:-offset.width/scale+drift,y:-offset.height/scale+drift)
                    write(next); adding = false; selection = [n.id]
                }
            }.searchable(text:$search).navigationTitle("На холст")
            .toolbar { Button("Закрыть") { adding = false } }
        }
    }
    var body: some View {
        VStack(spacing:0) {
            toolbar
            GeometryReader { geo in
                ZStack {
                    canvas.allowsHitTesting(!sketching)
                        .simultaneousGesture(MagnificationGesture().updating($pinch) { v,s,_ in s = v }.onEnded { value in
                            zoom = min(4,max(0.08,zoom*value)); refreshDrawing()
                        })
                    if sketching {
                        DrawingCanvas(document:doc,brush:brush,color:InkMode.active ? .black : MindPalette.color(tint),width:3,fitContent:false)
                    } else {
                        if surface.order.isEmpty && surface.ink == nil { Text("Добавь запись на холст или начни рисовать").allowsHitTesting(false) }
                        VStack {
                            Spacer()
                            HStack {
                                if !selection.isEmpty { actions }
                                Spacer()
                                mini
                            }.padding(12)
                        }
                    }
                }.coordinateSpace(name:"mind-board").clipped()
                    .onChange(of:geo.size,initial:true) { _,size in finishInk(); viewport = size; refreshDrawing() }
            }
        }
        .onAppear { owner = store.space.id; if let first = store.space.surfaces.first { load(first) } }
        .onDisappear { finishInk() }
        .onChange(of:phase) { _,state in if state == .inactive { finishInk() } }
        .sheet(isPresented:$adding) { chooser }
        .sheet(item:$share) { SystemShare(item:$0.item) }
        .alert("Новый холст",isPresented:$creating) {
            TextField("Название",text:$name)
            Button("Создать") { let next = MindSurface(title:name.isEmpty ? "Холст" : name); write(next); load(next) }
            Button("Отмена",role:.cancel) {}
        }
    }
}
