import SwiftUI
import UniformTypeIdentifiers

private enum MindPanel: String, CaseIterable, Identifiable {
    case graph = "Карта", notes = "База", boards = "Холсты", tasks = "Дела", insights = "Обзор"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .graph: return "cube.transparent"
        case .notes: return "square.grid.2x2"
        case .boards: return "rectangle.on.rectangle.angled"
        case .tasks: return "checklist"
        case .insights: return "chart.xyaxis.line"
        }
    }
}

struct MindHome: View {
    @ObservedObject var library: Library
    @ObservedObject private var store = MindStore.shared
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @Environment(\.scenePhase) private var phase
    @State private var panel = MindPanel.graph
    @State private var note: MindNote?
    @State private var source = false
    @State private var settings = false
    @State private var ai = false
    @State private var legacy = false
    @State private var query = ""
    @State private var kind = ""
    @State private var tag = ""
    @State private var focus: UUID?
    @State private var creating = false
    @State private var name = ""
    @State private var listMode = 0
    @State private var privacy = false
    private var night: Bool { panel == .graph && !InkMode.active }
    private var fg: Color { night ? .white : paper.print }
    private var bg: Color { night ? MindPalette.night : paper.color }
    private var shown: [MindNote] {
        store.space.notes.filter { item in
            item.live && (kind.isEmpty || item.kind == kind) && (tag.isEmpty || store.index.tags[item.id]?.contains(tag) == true) && item.matches(query)
        }
    }
    private var spaceMenu: some View {
        Menu {
            ForEach(store.available) { head in
                Button { store.activate(head) } label: {
                    Label(head.name,systemImage:head.id == store.space.id ? "checkmark" : head.locked ? "lock" : "square.stack")
                }
            }
            Divider()
            Button("Новое пространство",systemImage:"plus") { name = ""; creating = true }
            if store.space.locked && !store.closed { Button("Заблокировать",systemImage:"lock") { store.secure() } }
        } label: {
            HStack(spacing:6) {
                Image(systemName:"circle.hexagongrid").font(.title2)
                VStack(alignment:.leading,spacing:1) {
                    Text("Разум").font(.system(.title3,design:.serif,weight:.semibold))
                    Text(store.space.name).lineLimit(1).font(.caption2).opacity(0.7)
                }.frame(maxWidth:112,alignment:.leading)
                Image(systemName:"chevron.down").font(.caption2)
            }.fixedSize(horizontal:false,vertical:true)
        }.frame(width:128)
    }
    private var header: some View {
        HStack(spacing:10) {
            spaceMenu
            if !store.closed {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:3) {
                        ForEach(MindPanel.allCases) { mode in
                            Button { panel = mode } label: {
                                Label(mode.rawValue,systemImage:mode.symbol)
                                    .font(.system(size:14,weight:.medium))
                                    .padding(.horizontal,11).frame(height:36)
                                    .foregroundStyle(panel == mode ? bg : fg)
                                    .background(panel == mode ? fg : .clear,in:Capsule())
                            }
                        }
                    }
                }
                Button { settings = true } label: { Image(systemName:"slider.horizontal.3").frame(width:36,height:42) }
                    .accessibilityLabel("Настройки пространства и обмен")
                Menu {
                    Button("Новая запись",systemImage:"square.and.pencil") { note = MindNote() }
                    Button("Задача",systemImage:"checklist") { note = MindNote(kind:"Задача",due:Date().addingTimeInterval(3600)) }
                    Button("Дневник",systemImage:"calendar") { diary() }
                    Button("Из InkMind",systemImage:"books.vertical") { source = true }
                    ForEach(store.space.notes.filter { $0.template && !$0.deleted }) { draft in
                        Button(draft.display) { note = draft.duplicate() }
                    }
                    Divider()
                    Button("Помощник",systemImage:"wand.and.stars") { ai = true }
                } label: {
                    Image(systemName:"plus").font(.headline).frame(width:37,height:37).background(fg,in:Circle()).foregroundStyle(bg)
                }.accessibilityLabel("Добавить в Разум")
            } else { Spacer() }
        }.buttonStyle(.plain).padding(.horizontal,16).padding(.vertical,10)
    }
    private func diary() {
        note = store.space.notes.first { $0.live && $0.kind == "Дневник" && Calendar.current.isDateInToday($0.created) }
            ?? MindNote(title:Date().formatted(date:.long,time:.omitted),text:"## События\n\n## Мысли\n\n## На завтра\n- [ ] ",kind:"Дневник",inbox:false)
    }
    private var filters: some View {
        HStack(spacing:14) {
            HStack(spacing:9) {
                Image(systemName:"magnifyingglass").opacity(0.7)
                TextField("Найти мысль, тег или файл",text:$query).textFieldStyle(.plain).submitLabel(.search)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") } }
            }.padding(.horizontal,12).frame(height:37).background(fg.opacity(0.075),in:RoundedRectangle(cornerRadius:11))
            Menu {
                Button("Все типы") { kind = "" }
                ForEach(store.space.kinds) { k in Button(k.name,systemImage:k.symbol) { kind = k.name } }
            } label: { Label(kind.isEmpty ? "Тип" : kind,systemImage:"square.stack").lineLimit(1) }
            Menu {
                Button("Все теги") { tag = "" }
                ForEach(Set(store.index.tags.values.flatMap { $0 }).sorted(),id:\.self) { t in Button(t) { tag = t } }
            } label: { Label(tag.isEmpty ? "Теги" : tag,systemImage:"number").lineLimit(1) }
            if !tag.isEmpty || !kind.isEmpty || !query.isEmpty {
                Button { clear() } label: { Image(systemName:"xmark") }.accessibilityLabel("Сбросить фильтры")
            }
            Button { ai = true } label: { Image(systemName:"wand.and.stars").frame(width:32,height:37) }.accessibilityLabel("Помощник")
        }.font(.subheadline).buttonStyle(.plain).padding(.horizontal,18).padding(.bottom,10)
    }
    private func clear() { query = ""; kind = ""; tag = "" }
    private func show(_ id: UUID) { clear(); focus = id; panel = .graph }
    @ViewBuilder private var content: some View {
        if store.closed {
            Spacer()
            Image(systemName:"lock.circle").font(.system(size:48))
            Text("Пространство закрыто").font(.title2)
            Button("Разблокировать") { Task { await store.authenticate() } }.buttonStyle(.borderedProminent).padding()
            Spacer()
        } else {
            if panel != .boards && panel != .insights { filters }
            Divider().overlay(fg.opacity(0.1))
            switch panel {
            case .graph:
                MindUniverse(store:store,items:shown,selection:$focus,open:{note = $0},importing:{ source = true },resetFilters:clear)
            case .notes,.tasks:
                MindBase(store:store,items:shown,tasks:panel == .tasks,mode:$listMode,open:{ note = $0 },locate:show)
            case .boards:
                MindBoard(store:store,open:{note = $0},legacy:{legacy = true})
            case .insights:
                MindInsights(store:store,open:{ note = $0 },show:show,analyze:{ ai = true })
            }
        }
    }
    var body: some View {
        VStack(spacing:0) {
            header
            content
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .foregroundStyle(fg).background(bg).tint(night ? Color(red:0.65,green:0.79,blue:1) : paper.print)
            .environment(\.colorScheme,night ? .dark : paper.scheme)
            .overlay { if privacy { bg.ignoresSafeArea() } }
            .sheet(item:$note) { item in
                MindEditor(store:store,library:library,item:item,locate:show).environment(\.colorScheme,paper.scheme)
            }
            .sheet(isPresented:$source) { MindSources(library:library,store:store) }
            .sheet(isPresented:$settings) { MindSettings(store:store) }
            .sheet(isPresented:$ai) { MindAssistant(store:store,initial:focus,open:{ id in show(id) }) }
            .fullScreenCover(isPresented:$legacy) {
                VStack(spacing:0) {
                    HStack {
                        Button("К холстам") { legacy = false }
                        Spacer()
                        Button("Перенести новые карточки в «Разум»") { store.addWalls(); legacy = false }
                    }.padding()
                    Cabinet(library:library)
                }
            }
            .alert("Новое пространство",isPresented:$creating) {
                TextField("Название",text:$name)
                Button("Создать") { store.create(name) }
                Button("Отмена",role:.cancel) {}
            }
            .alert("Разум",isPresented:Binding(get:{store.issue != nil && note == nil && !settings},set:{ if !$0 { store.issue = nil } })) {
                Button("Понятно") { store.issue = nil }
            } message: { Text(store.issue ?? "") }
            .onChange(of:store.space.id) { _,_ in clear(); focus = nil; panel = .graph; listMode = 0 }
            .onChange(of:store.closed) { _,locked in if locked { clear(); focus = nil; panel = .graph; listMode = 0 } }
            .onChange(of:phase) { _,next in
                privacy = next != .active && store.space.locked
                if next == .background && store.space.locked { note = nil; source = false; ai = false; settings = false; legacy = false }
            }
    }
}


private struct MindSceneKey: Equatable {
    var generation: UUID, ids: [UUID], local: UUID?, depth: Int, forces: Bool, attraction: Double, isolated: Bool
}

private struct MindUniverse: View {
    @ObservedObject var store: MindStore
    let items: [MindNote]
    @Binding var selection: UUID?
    let open: (MindNote) -> Void
    let importing: () -> Void
    let resetFilters: () -> Void
    @State private var geometry = MindCloud()
    @State private var revision = UUID()
    @State private var depth = 0
    @State private var reset = 0
    @State private var options = false
    @State private var progress = 1.0
    @State private var playing = false
    @State private var timeline = false
    @State private var guide = false
    @State private var quick = ""
    @State private var path: UUID?
    @State private var branches: MindNote?
    @State private var linkType = "Связано"
    @State private var autoscale = false
    private var ink: Bool { InkMode.active }
    private var fg: Color { ink ? .black : .white }
    private var card: Color { ink ? .white : Color(red:0.077,green:0.103,blue:0.19) }
    private var current: MindNote? { selection.flatMap { store.index.nodes[$0] } }
    private var config: MindLayout { store.space.layout }
    private var key: MindSceneKey { MindSceneKey(generation:store.generation,ids:items.map(\.id),local:depth > 0 ? selection : nil,depth:depth,
                                                    forces:config.forces,attraction:config.attraction,isolated:config.isolated) }
    private var count: Int { min(geometry.points.count,Int(ceil(Double(geometry.points.count)*progress))) }

    private func setting<T>(_ key: WritableKeyPath<MindLayout,T>) -> Binding<T> {
        Binding(get:{store.space.layout[keyPath:key]},set:{ value in store.change(reindex:false) { $0.layout[keyPath:key] = value } })
    }
    private func arrange() async {
        let local = depth > 0 ? selection : nil
        let space = store.space, idx = store.index, source = items, distance = depth
        let job = Task.detached(priority:.userInitiated) { () -> MindCloud in
            let around = local.map { idx.nearby($0,depth:distance) }
            let selected = source.filter { n in
                (around?.contains(n.id) ?? true) && (space.layout.isolated || idx.degree(n.id) > 0 || n.id == local)
            }.sorted { $0.created < $1.created }
            return MindCloud(selected,index:idx,space:space)
        }
        let cloud = await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
        guard !Task.isCancelled else { return }
        let first = geometry.points.isEmpty
        geometry = cloud; revision = UUID()
        if first && selection != nil { reset += 1 }
        if let id = selection, !cloud.points.contains(where:{ $0.id == id }) { selection = nil; depth = 0; path = nil; reset += 1 }
        if autoscale || local != nil { reset += 1; autoscale = false }
    }
    private func pin(_ id: UUID, _ point: SIMD3<Float>?) {
        guard var n = store.index.nodes[id] else { return }
        n.pin = point; store.put(n)
    }
    private func pick(_ id: UUID?) {
        if let old = path, let next = id, next != old, var n = store.index.nodes[old] {
            let arc = MindArc(target:next,label:linkType)
            if !n.links.contains(arc) { n.links.append(arc); store.put(n) }
            path = nil
        }
        selection = id
        if id == nil { depth = 0; path = nil }
    }
    @ViewBuilder private var controls: some View {
        HStack(spacing:16) {
            Label("\(count)",systemImage:"circle.grid.3x3")
            Label("\(geometry.lines.count)",systemImage:"point.3.connected.trianglepath.dotted")
            Spacer()
            Button { guide = true } label: { Image(systemName:"questionmark.circle") }
                .popover(isPresented:$guide) {
                    VStack(alignment:.leading,spacing:14) {
                        Text("Навигация").font(.headline)
                        Text("Один палец вращает карту. Два перемещают её и меняют масштаб.")
                        Text("Коснись звезды, чтобы увидеть связи. Двойное касание открывает запись. Зажми звезду и перетащи, чтобы закрепить её в пространстве.")
                        Text("Двойное касание фона возвращает общий вид. Для связи выбери запись, нажми цепочку, затем вторую звезду. Для маленьких шариков нажми «Добавить ветку».")
                    }.padding(24).frame(width:330)
                }
            Button { timeline.toggle(); playing = false; progress = 1 } label: { Image(systemName:"clock.arrow.circlepath") }.accessibilityLabel("Рост карты")
            Button { reset += 1 } label: { Image(systemName:"scope") }.accessibilityLabel("В центр")
            Button { options = true } label: { Image(systemName:"switch.2") }.accessibilityLabel("Вид и физика")
                .popover(isPresented:$options) {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Вид карты").font(.headline)
                        Toggle("Подписи",isOn:setting(\.labels))
                        Toggle("Стрелки",isOn:setting(\.arrows))
                        Toggle("Без связей",isOn:setting(\.isolated))
                        if !ink { Toggle("Звёздный фон",isOn:setting(\.stars)) }
                        Toggle("Притяжение и отталкивание",isOn:setting(\.forces))
                        if config.forces { Text("Сила притяжения").font(.caption); Slider(value:setting(\.attraction),in:0.1...1,step:0.1) }
                        Text("Размер точек").font(.caption); Slider(value:setting(\.size),in:0.6...2,step:0.1)
                        Text("Толщина связей").font(.caption); Slider(value:setting(\.width),in:0.5...3,step:0.25)
                    }.padding(22).frame(width:320)
                }
        }.font(.system(size:16,weight:.medium)).monospacedDigit().buttonStyle(.plain)
            .padding(.horizontal,16).frame(height:43).background(card.opacity(0.9),in:Capsule())
    }
    private var timebar: some View {
        HStack {
            if !ink {
                Button { if progress >= 1 { progress = 0 }; playing.toggle() } label: { Image(systemName:playing ? "pause.fill" : "play.fill") }
            }
            Slider(value:$progress,in:0...1)
            if count > 0, let n = store.index.nodes[geometry.points[count-1].id] {
                Text(n.created,style:.date).font(.caption)
            }
        }.padding(.horizontal,18).frame(height:46).background(card,in:Capsule())
        .task(id:playing) {
            guard playing && !ink else { return }
            while progress < 1 && !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(95)) } catch { return }
                progress = min(1,progress + 1/85)
            }
            playing = false
        }
    }
    private func inspector(_ n: MindNote) -> some View {
        let k = store.space.kind(n.kind)
        let edges = (store.index.incoming[n.id] ?? []) + (store.index.outgoing[n.id] ?? [])
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Label(k.name,systemImage:k.symbol).font(.caption.bold()).foregroundStyle(ink ? .black : MindPalette.swatch(k.tint))
                Spacer()
                Button { pick(nil) } label: { Image(systemName:"xmark.circle") }
            }
            Text(n.display).font(.system(.title2,design:.serif,weight:.medium)).lineLimit(2)
            if !n.text.isEmpty { Text(n.text).font(.subheadline).opacity(0.8).lineLimit(3) }
            HStack {
                Button("Открыть") { open(n) }.buttonStyle(.bordered)
                Spacer()
                Menu {
                    ForEach(MindArc.choices,id:\.self) { label in
                        Button(label) { linkType = label; path = n.id; depth = 0 }
                    }
                } label: { Image(systemName:"link.badge.plus").frame(width:34,height:34) }
                if n.branchOf == nil { Button { pin(n.id,n.pin == nil ? geometry.points.first(where:{$0.id == n.id})?.p : nil) } label: {
                    Image(systemName:n.pin == nil ? "pin" : "pin.slash").frame(width:34,height:34)
                } }
            }
            Button {
                branches = n
            } label: {
                Label("Добавить ветку",systemImage:"point.3.connected.trianglepath.dotted")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity).padding(.vertical,10)
                    .background(fg.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
            }.buttonStyle(.plain)
            if let parent = n.branchOf {
                HStack {
                    if store.index.nodes[parent] != nil {
                        Button("К основе") { selection = parent; reset += 1 }
                    }
                    Spacer()
                    Button("Отсоединить") { if store.branch(n,under:nil) { autoscale = true } }
                }.font(.caption)
            }
            Picker("Глубина",selection:$depth) {
                Text("Все").tag(0)
                ForEach(1...3,id:\.self) { Text("+\($0)").tag($0) }
            }.pickerStyle(.segmented)
            if !edges.isEmpty {
                Text("СВЯЗИ  \(edges.count)").font(.caption2.weight(.semibold)).tracking(1.7).opacity(0.66)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:11) {
                        ForEach(edges.prefix(120)) { e in
                            let target = e.from == n.id ? e.to : e.from
                            Button { selection = target; reset += 1 } label: {
                                VStack(alignment:.leading,spacing:3) {
                                    Text((e.from == n.id ? "→ " : "← ") + e.label).font(.caption).opacity(0.67)
                                    Text(store.index.nodes[target]?.display ?? "").lineLimit(1).font(.subheadline)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight:150)
            }
        }.padding(18).frame(width:268).background(card,in:RoundedRectangle(cornerRadius:19))
            .overlay(RoundedRectangle(cornerRadius:19).stroke(fg.opacity(0.17)))
    }
    private func add() {
        let text = quick.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var n = MindNote(title:String(text.prefix(74)),text:text)
        if let id = selection { n.links = [.init(target:id,label:"Связано")] }
        if store.put(n) { quick = ""; resetFilters(); selection = n.id; autoscale = true; progress = 1 }
    }
    private var composer: some View {
        HStack(spacing:12) {
            Button { open(MindNote()) } label: { Image(systemName:"square.and.pencil") }.accessibilityLabel("Редактор")
            TextField(selection == nil ? "Быстрая мысль…" : "Добавить связанную мысль…",text:$quick)
                .textFieldStyle(.plain).submitLabel(.send).onSubmit(add)
            Button(action:add) { Image(systemName:"arrow.up.circle.fill").font(.title2) }.disabled(quick.isEmpty)
        }.padding(.horizontal,17).frame(maxWidth:510,minHeight:52).background(card,in:Capsule())
            .overlay(Capsule().stroke(fg.opacity(0.22))).buttonStyle(.plain)
    }
    private var empty: some View {
        VStack(spacing:17) {
            Image(systemName:"point.3.connected.trianglepath.dotted").font(.system(size:55,weight:.thin))
            Text(store.index.nodes.isEmpty ? "С чего начнём?" : "Нет совпадений").font(.system(size:30,weight:.medium,design:.serif))
            if store.index.nodes.isEmpty {
                Text("Запиши первую мысль или выбери материал из своей библиотеки.\nСвязи появятся, когда ты укажешь [[название записи]].")
                    .font(.subheadline).multilineTextAlignment(.center).opacity(0.8)
                HStack { Button("Первая запись") { open(MindNote()) }; Button("Из InkMind",action:importing) }.buttonStyle(.bordered)
            } else {
                Button("Показать всё") { resetFilters(); depth = 0; setting(\.isolated).wrappedValue = true }
            }
        }.padding()
    }
    var body: some View {
        ZStack {
            MindMap(cloud:geometry,revision:revision,options:config,selected:selection,count:count,reset:reset,ink:ink,choose:pick,edit:{ id in
                if let n = store.index.nodes[id] { open(n) }
            },pin:{ pin($0,$1) })
            if geometry.points.isEmpty { empty }
            VStack(spacing:9) {
                controls
                if timeline { timebar }
                if path != nil { Button("\(linkType) · выбери вторую звезду   ×") { path = nil }.padding(10).background(card,in:Capsule()) }
                if let n = current, path == nil, !timeline {
                    HStack { Spacer(); ScrollView(showsIndicators:false) { inspector(n) }.frame(width:270) }
                }
                Spacer(minLength:0)
                composer
            }.padding(16)
        }.clipped().foregroundStyle(fg)
            .sheet(item:$branches) { n in
                MindBranches(store:store,host:n) { id in
                    resetFilters(); selection = id; depth = 0; progress = 1; reset += 1
                }
            }
            .onChange(of:store.closed) { _,closed in if closed { branches = nil } }
            .task(id:key) { await arrange() }
            .onChange(of:ink) { _,_ in playing = false }
    }
}