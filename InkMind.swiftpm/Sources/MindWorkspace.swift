import SwiftUI

struct MindWorkspace: View {
    @ObservedObject var store: MindStore
    let library: Library
    let items: [MindNote]
    @Binding var selection: UUID?
    let importing: () -> Void
    let resetFilters: () -> Void
    @State private var opened: UUID?
    @State private var folders = true
    @State private var drawer = false
    @State private var pane = Pane.both
    @State private var name = ""
    @State private var creating = false
    @State private var parent: UUID?
    @AppStorage("mind.graphLeft") private var graphLeft = false
    @AppStorage("mind.noteFraction") private var fraction = 0.50
    @GestureState private var shift = CGFloat.zero
    private enum Pane { case map, note, both }
    private var item: MindNote? { opened.flatMap { store.index.nodes[$0] } }
    private var layout: MindLayout { store.space.layout }

    private func open(_ n: MindNote) {
        guard store.flushEditor() else { return }
        if store.index.nodes[n.id] == nil {
            if n.title.isEmpty && n.text.isEmpty { create(n.folderID); return }
            guard store.put(n) else { return }
        }
        if !items.contains(where:{$0.id == n.id}) { resetFilters() }
        selection = n.id
        opened = n.id
        if pane == .map { pane = .both }
        drawer = false
    }
    private func create(_ id: UUID?) {
        parent = id
        name = ""
        creating = true
    }
    private func endWriting() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
    }
    private func closeNote() {
        guard store.flushEditor() else { return }
        opened = nil
        selection = nil
        pane = .both
    }
    private func tab(_ title: String, _ symbol: String, _ target: Pane) -> some View {
        let active = item == nil || pane == target || pane == .both
        return Button {
            if item != nil, store.flushEditor() {
                if target == .map { endWriting() }
                pane = target
            }
        } label: {
            HStack(spacing:6) {
                Image(systemName:symbol).font(.system(size:14))
                Text(title).lineLimit(1).font(.system(size:14,weight:.medium))
            }.padding(.horizontal,10).frame(maxWidth:200,minHeight:35,alignment:.leading)
                .background(active ? layout.surface : Color.clear,in:UnevenRoundedRectangle(topLeadingRadius:8,topTrailingRadius:8))
                .opacity(active ? 1 : 0.65)
        }
    }
    private func tabs(_ dock: Bool, _ canSplit: Bool) -> some View {
        HStack(spacing:3) {
            Button { if dock { folders.toggle() } else { drawer.toggle() } } label: {
                Image(systemName:"sidebar.left").frame(width:38,height:40)
            }.accessibilityLabel("Папки и пути")
            HStack(alignment:.bottom,spacing:2) {
                if graphLeft || item == nil { tab("Вселенная","point.3.connected.trianglepath.dotted",.map) }
                if let item {
                    tab(item.display,"doc.text",.note)
                    Button(action:closeNote) { Image(systemName:"xmark").font(.caption).frame(width:28,height:35) }.accessibilityLabel("Закрыть запись")
                    if !graphLeft { tab("Вселенная","point.3.connected.trianglepath.dotted",.map) }
                }
            }.frame(maxHeight:.infinity,alignment:.bottom)
            Spacer(minLength:0)
            if item != nil && canSplit {
                Button { pane = pane == .both ? .note : .both } label: {
                    Image(systemName:pane == .both ? "rectangle.split.2x1.fill" : "rectangle.split.2x1").frame(width:37,height:40)
                }.accessibilityLabel(pane == .both ? "Развернуть запись" : "Открыть рядом")
                Button { graphLeft.toggle(); pane = .both } label: {
                    Image(systemName:"arrow.left.arrow.right").frame(width:37,height:40)
                }.accessibilityLabel("Поменять панели местами")
            }
        }.buttonStyle(.plain).padding(.horizontal,6).frame(height:44).background(layout.textColor.opacity(0.055))
    }
    private func divider(_ available: CGFloat, _ x: CGFloat, _ height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(layout.accent.opacity(0.78)).frame(width:1.5)
            Capsule().fill(layout.accent).frame(width:4,height:34)
        }.frame(width:22,height:height).contentShape(Rectangle()).position(x:x,y:height/2)
            .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                .updating($shift) { value,state,_ in state = value.translation.width }
                .onEnded { v in
                    let delta = Double(v.translation.width/available) * (graphLeft ? -1 : 1)
                    let limit = Double(282/available)
                    fraction = min(1-limit,max(limit,fraction+delta))
                })
            .onTapGesture(count:2) { fraction = 0.5 }
            .accessibilityLabel("Ширина записи")
            .accessibilityAdjustableAction { d in fraction = max(0.32,min(0.68,fraction + (d == .increment ? 0.05 : -0.05))) }
    }
    private func panes(_ size: CGSize) -> some View {
        let w = max(size.width,1), h = max(size.height,1)
        let split = item != nil && pane == .both && w >= 570
        let showNote = item != nil && pane != .map
        let showMap = !showNote || split
        let noteWidth = split ? max(282,min(w-282,w*CGFloat(fraction) + (graphLeft ? -shift : shift))) : w
        let mapWidth = split ? w-noteWidth : w
        return ZStack(alignment:.topLeading) {
            MindUniverse(store:store,items:items,selection:$selection,open:open,importing:importing,resetFilters:resetFilters)
                .frame(width:mapWidth,height:h).clipped().offset(x:split && !graphLeft ? noteWidth : 0)
                .opacity(showMap ? 1 : 0).allowsHitTesting(showMap).accessibilityHidden(!showMap)
            if let item {
                MindEditor(store:store,library:library,item:item,inline:true,locate:{ id in
                    if let target = store.index.nodes[id] { open(target) }
                }).id(item.id)
                    .frame(width:noteWidth,height:h).clipped().offset(x:split && graphLeft ? mapWidth : 0)
                    .opacity(showNote ? 1 : 0).allowsHitTesting(showNote).accessibilityHidden(!showNote)
            }
            if split { divider(w,graphLeft ? mapWidth : noteWidth,h) }
        }.frame(width:w,height:h,alignment:.topLeading).clipped()
    }
    private var tree: some View {
        MindTree(store:store,selected:opened ?? selection,open:open,create:create)
    }
    var body: some View {
        GeometryReader { geo in
            let dock = geo.size.width >= (item == nil || pane != .both ? 635 : 804)
            let width = min(252,max(208,geo.size.width*0.215))
            let sidebar: CGFloat = folders && dock ? width : 0
            let remaining = max(1,geo.size.width-sidebar)
            ZStack(alignment:.leading) {
                VStack(spacing:0) {
                    tabs(dock,remaining >= 570 || geo.size.width >= 570)
                    GeometryReader { inside in panes(inside.size) }
                }.frame(width:remaining).offset(x:sidebar)
                if drawer && !dock {
                    Color.black.opacity(0.24).onTapGesture { drawer = false }
                }
                if sidebar > 0 || (drawer && !dock) {
                    tree.frame(width:width).overlay(alignment:.trailing) { Divider() }
                }
            }.frame(width:geo.size.width,height:geo.size.height,alignment:.leading).clipped()
                .onChange(of:dock) { _,_ in drawer = false }
        }
        .background(layout.surface)
        .alert("Новая заметка",isPresented:$creating) {
            TextField("Название",text:$name)
            Button("Создать") {
                let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
                open(MindNote(title:title.isEmpty ? "Без названия" : title,kind:"Заметка",folderID:parent))
            }
            Button("Отмена",role:.cancel) {}
        } message: { Text(store.space.folderName(parent)) }
        .onChange(of:store.generation) { _,_ in
            if opened != nil && item == nil { opened = nil; selection = nil; pane = .both }
        }
        #if INK_CHECK
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("MindTestSwap"))) { _ in graphLeft.toggle(); pane = .both }
        #endif
    }
}
