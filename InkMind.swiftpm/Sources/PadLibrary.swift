import SwiftUI
import PencilKit

struct PadLibrary:View {
    @AppStorage("paper") private var paper=Paper.paper
    @State private var search=""
    @State private var sketches=false
    var body:some View {
        VStack(spacing:0) {
            Picker("Блокнот",selection:$sketches) {
                Text("Блокноты").tag(false)
                Text("Скетчи").tag(true)
            }.pickerStyle(.segmented).frame(maxWidth:390).padding(.vertical,12).padding(.horizontal)
                .frame(maxWidth:.infinity).printed(on:paper)
            if sketches { SketchGallery() }
            else {
                NavigationStack {
                    ScrollView { PadCatalog(search:$search).padding(26) }
                        .background(PaperStock(paper:paper).ignoresSafeArea())
                        .navigationTitle("Блокнот").navigationBarTitleDisplayMode(.inline)
                        .searchable(text:$search,prompt:"Название, группа, метка или текст")
                }.printed(on:paper)
            }
        }
    }
}

struct PadCatalog:View {
    @Binding var search:String
    var records=false
    @State private var draft: PadFile?
    @State private var newest: UUID?
    private static let newCover=PadFile(title:"Новый\nблокнот",coverFinish:0,coverSeal:"plus.circle",elastic:false)
    @ObservedObject private var store=PadStore.shared
    @AppStorage("padOrder") private var order=PadOrder.recent
    @State private var open:PadFile?
    @State private var editing:PadFile?
    @State private var deletion:PadFile?
    @State private var starred=false
    @State private var group:String?
    @State private var grade = -1
    private var groups:[String] { PadMetadata.groups(store.pads) }
    private var matches:[PadFile] {
        order.ordered(store.pads.filter { pad in
            guard !starred || pad.favorite, grade<0 || pad.grade==grade,
                  group == nil || group==pad.groupName else{return false}
            return search.isEmpty || [pad.title,pad.tags,pad.groupName].contains{$0.localizedCaseInsensitiveContains(search)}
                || pad.bodyText.localizedCaseInsensitiveContains(search)
        })
    }
    private func begin() {
        let titles = Set(store.pads.map(\.title))
        var n=1
        while titles.contains("Блокнот \(n)") { n+=1 }
        var pad=PadFile(title:"Блокнот \(n)")
        pad.favorite=starred;pad.group=group;pad.priority=max(0,grade)
        draft=pad
    }
    private func quickNote() {
        var pad=PadFile(title:"Заметка · \(Date().formatted(date:.numeric,time:.shortened))")
        pad.favorite=starred;pad.group=group;pad.priority=max(0,grade)
        open=pad
    }
    var body:some View {
        let list=matches
        let fresh=list.first{$0.id==newest}
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:16) {
                Text(records ? "Записи":"Мои блокноты").font(.system(.title2,design:.serif))
                Text("\(list.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button{quickNote()}label:{Label("Быстрая запись",systemImage:"square.and.pencil")}
            }
            Hairline()
            filters
            if let issue=store.issue {Text(issue).foregroundStyle(.secondary)}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:154,maximum:220),spacing:26,alignment:.top)],spacing:24) {
                if !records {
                    Button(action:begin) {
                        PadCover(pad:Self.newCover).padding(.bottom,9).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Новый блокнот")
                        .accessibilityHint("Выбрать бумагу, ориентацию и обложку")
                }
                if let fresh {card(fresh)}
                ForEach(list.filter{$0.id != newest}) { card($0) }
            }
            if list.isEmpty && (records || !store.pads.isEmpty) {
                Text(store.pads.isEmpty ? (records ? "Создайте блокнот в разделе «Блокнот» или сделайте быструю запись." : "Создайте первый блокнот или быструю запись.") : "Ничего не найдено. Проверьте текст поиска и фильтры.").foregroundStyle(.secondary)
            }
        }
        .onChange(of:groups){_,names in if let group,!group.isEmpty,!names.contains(group){self.group=nil}}
        .fullScreenCover(item:$open){pad in
            PadEditor(pad:pad,initial:search.isEmpty ? 0 : (pad.pages.firstIndex{$0.searchableText.localizedCaseInsensitiveContains(search)} ?? 0))
        }
        .onChange(of:order){_,_ in newest=nil}
        .sheet(item:$draft) { value in
            PadDetails(pad:value,created:{ saved in
                search="";starred=false;grade = -1;group=nil
                newest=saved.id
            })
        }
        .sheet(item:$editing){pad in PadDetails(pad:pad)}
        .alert("Удалить блокнот вместе со всеми листами?",isPresented:Binding(get:{deletion != nil},set:{if !$0 {deletion=nil}})){
            Button("Удалить",role:.destructive){if let deletion {store.erase(deletion)}}
            Button("Отмена",role:.cancel){}
        }
    }

    private var filters:some View {
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:19){
                Menu {
                    Button("Все группы"){group=nil}
                    Button("Без группы"){group=""}
                    ForEach(groups,id:\.self){name in Button(name){group=name}}
                }label:{Label(group.map{$0.isEmpty ? "Без группы":$0} ?? "Все группы",systemImage:"folder")}
                Menu {
                    Picker("Приоритет",selection:$grade) {
                        Text("Все уровни").tag(-1)
                        ForEach(PadMetadata.grades.indices,id:\.self){i in Text(PadMetadata.grades[i]).tag(i)}
                    }
                }label:{Label(grade<0 ? "Все уровни":PadMetadata.grades[grade],systemImage:"flag")}
                Button{starred.toggle()}label:{InkGlyph(starred ? "star.fill":"star")}.accessibilityLabel("Избранное")
                Menu {
                    Picker("Сортировка",selection:$order){
                        ForEach(PadOrder.allCases,id:\.self){o in Text(o.rawValue).tag(o)}
                    }
                }label:{Label(order.rawValue,systemImage:"arrow.up.arrow.down")}
                if starred || grade>=0 || group != nil {
                    Button("Сбросить"){starred=false;grade = -1;group=nil}
                }
            }.font(.subheadline).frame(minHeight:44)
        }
    }
    private func card(_ pad:PadFile)->some View {
        VStack(alignment:.leading,spacing:4){
            Button{open=pad}label:{
                PadCover(pad:pad).padding(.bottom,9).contentShape(Rectangle())
            }.buttonStyle(.plain).contextMenu{actions(pad)}
            HStack(spacing:6){
                if pad.favorite {Image(systemName:"star.fill")}
                Text("\(pad.pages.count) стр.").monospacedDigit()
                Text(pad.updated,format:.dateTime.day().month(.abbreviated)).foregroundStyle(.secondary)
                Spacer(minLength:0)
                Menu {actions(pad)} label:{Image(systemName:"ellipsis.circle").font(.title3).frame(width:40,height:42)}
                    .accessibilityLabel("Настройки блокнота \(pad.title)")
            }.font(.caption)
            if !pad.groupName.isEmpty {Label(pad.groupName,systemImage:"folder").font(.caption).lineLimit(1)}
            if pad.grade>0 {Label(PadMetadata.grades[pad.grade],systemImage:pad.grade==2 ? "flag.fill":"flag").font(.caption)}
            if !pad.tags.isEmpty {Text(pad.tags).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
        }
    }
    @ViewBuilder private func actions(_ pad:PadFile)->some View {
        Button{editing=pad}label:{Label("Название, обложка и группа",systemImage:"slider.horizontal.3")}
        Button(pad.favorite ? "Убрать из избранного":"В избранное"){var copy=pad;copy.favorite.toggle();store.save(copy)}
        Button("Дублировать"){var copy=pad;copy.id=UUID();copy.source=nil;copy.title+=" · копия";store.save(copy)}
        Button("Удалить",role:.destructive){deletion=pad}
    }
}

private struct PadMetadata:View {
    @Binding var pad:PadFile
    static let grades=["Обычный","Важный","Приоритетный"]
    static func groups(_ pads:[PadFile])->[String] {
        Set(pads.map(\.groupName).filter{!$0.isEmpty}).sorted{$0.localizedStandardCompare($1) == .orderedAscending}
    }
    var body:some View {
        Section("Блокнот"){
            TextField("Название",text:$pad.title)
            HStack {
                TextField("Группа, например «Учёба»",text:Binding(get:{pad.group ?? ""},set:{pad.group=$0}))
                Menu{
                    Button("Без группы"){pad.group=nil}
                    ForEach(Self.groups(PadStore.shared.pads),id:\.self){name in Button(name){pad.group=name}}
                }label:{Image(systemName:"folder").frame(width:42,height:38)}.accessibilityLabel("Выбрать группу")
            }
            Picker("Приоритет",selection:Binding(get:{pad.grade},set:{pad.priority=$0})){
                ForEach(Self.grades.indices,id:\.self){i in Text(Self.grades[i]).tag(i)}
            }
            TextField("Метки через запятую",text:$pad.tags)
            Toggle("Избранное",isOn:$pad.favorite)
        }
    }
}

private struct PadDetails:View {
    @State var pad:PadFile
    var created: ((PadFile) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store=PadStore.shared
    @AppStorage("paper") private var paper=Paper.paper
    var body:some View {
        NavigationStack {
            Form{
                PadMetadata(pad:$pad)
                if created != nil {
                    Section("Листы") {
                        HStack(spacing:18) {
                            Image(uiImage:PagePrint.paper(pad.pages[0].style,bounds:pad.pages[0].sheetBounds))
                                .resizable().scaledToFit().frame(width:100,height:110)
                                .shadow(color:.black.opacity(0.14),radius:3,y:2)
                            VStack(spacing:12) {
                                Picker("Бумага",selection:$pad.pages[0].style) {
                                    ForEach(LeafStyle.allCases,id:\.self){ style in Text(style.rawValue).tag(style) }
                                }
                                Picker("Ориентация",selection:Binding(get:{pad.pages[0].landscape ?? false},set:{pad.pages[0].landscape=$0})) {
                                    Text("Книжная").tag(false)
                                    Text("Альбомная").tag(true)
                                }.pickerStyle(.segmented)
                            }
                        }
                    }
                }
                if created != nil {
                    Section("Поля") {
                        HStack {
                            Slider(value:Binding(get:{pad.pages[0].layout?.margin ?? 36},set:{ value in
                                var settings=pad.pages[0].layout ?? PageLayout()
                                settings.margin=value;pad.pages[0].layout=settings
                            }),in:18...95,step:1)
                            Text("\(Int(pad.pages[0].layout?.margin ?? 36)) пт").monospacedDigit()
                        }
                        Toggle("Линия на левом поле",isOn:Binding(get:{pad.pages[0].layout?.ruled ?? false},set:{ flag in
                            var settings=pad.pages[0].layout ?? PageLayout()
                            settings.ruled=flag;pad.pages[0].layout=settings
                        }))
                    }
                }
                PadCoverOptions(pad:$pad)
                if let issue=store.issue {Text(issue)}
            }.navigationTitle(created == nil ? "Оформление блокнота":"Новый блокнот").navigationBarTitleDisplayMode(.inline)
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("Отмена"){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){
                        Button(created == nil ? "Сохранить":"Создать") {
                            pad.title=pad.title.trimmingCharacters(in:.whitespacesAndNewlines)
                            if store.save(pad) { created?(pad);dismiss() }
                        }
                            .disabled(pad.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }
        }.printed(on:paper)
    }
}

private extension Brush {
    var usage:String {
        switch self {
        case .ink: return "Ровная линия для записей и подписей."
        case .pencil: return "Лёгкие фактурные штрихи для набросков."
        case .fountain: return "Выразительная линия для рукописного текста."
        case .liner: return "Одинаковая толщина для схем и контуров."
        case .marker: return "Полупрозрачная полоса для выделения слов."
        case .wide: return "Выделяет строку или большую область."
        case .watercolor: return "Накладывайте мазки для смешивания оттенков."
        case .crayon: return "Плотный зернистый штрих для закрашивания."
        case .lasso: return "Обведите штрихи, затем перетащите их."
        case .erase: return "Стирайте целый штрих или только под пальцем."
        }
    }
}

struct PadEditor: View {
    @State private var pad:PadFile
    @State private var index:Int
    @State private var layer=0
    @StateObject private var doc:DrawingDocument
    @State private var pop=""
    @State private var mode=""
    @State private var preview:UIImage?
    @State private var share:ExportSheet?
    @State private var source:ReadingMaterial?
    @State private var status=""
    @State private var saveTask:Task<Void,Never>?
    @AppStorage("leftHand") private var leftHand=false
    @AppStorage("snapShapes") private var snap=true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private let turn:((Int)->Void)?
    init(pad:PadFile, initial:Int=0, turn:((Int)->Void)?=nil) {
        let i=min(max(0,initial),pad.pages.count-1)
        _pad=State(initialValue:pad); _index=State(initialValue:i)
        _doc=StateObject(wrappedValue:DrawingDocument(initial:pad.pages[i].layers[0].ink))
        self.turn=turn
    }
    private var current:PadPage {pad.pages[index]}
    private var brush:Brush {Brush(rawValue:pad.tool) ?? .ink}
    private var tint:UIColor {
        if InkMode.active {return UIColor.black.withAlphaComponent(pad.opacity)}
        let rgb=pad.color
        return UIColor(red:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:pad.opacity)
    }
    private func capture(){
        pad.pages[index].layers[layer].ink=doc.canvas.drawing.dataRepresentation()
    }
    @discardableResult private func persist()->Bool {
        saveTask?.cancel();capture()
        guard PadStore.shared.save(pad) else {status=PadStore.shared.issue ?? "Ошибка записи";return false}
        return true
    }
    private func later(){
        saveTask?.cancel()
        saveTask=Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(850))
            if !Task.isCancelled {persist()}
        }
    }
    private func activate(_ i:Int,_ l:Int=0){
        index=i;layer=l;doc.load(current.layers[l].ink);pop="";status=""
    }
    @State private var expanded = false
    @State private var changingPage = false
    @State private var toolHint:Brush?
    @State private var hintJob:Task<Void,Never>?
    private func pick(_ tool:Brush){
        if tool == brush {pop="pen"}
        pad.tool=tool.rawValue
        hintJob?.cancel()
        toolHint=tool
        hintJob=Task{@MainActor in
            do {try await Task.sleep(for:.milliseconds(2100))} catch {return}
            toolHint=nil
        }
        later()
    }
    private func handwritten(_ action:String){
        guard persist() else{return}
        if action=="write" {preview=nil}
        else {
            var page=current
            if action=="typeInk" {
                page.showPicture=false
                guard page.layers.contains(where:{layer in
                    layer.visible && ((try? PKDrawing(data:layer.ink))?.strokes.isEmpty == false)
                }) else {status="Сначала напишите текст на видимом слое";return}
            }
            preview=PagePrint.image(page,onlyContent:true)
        }
        mode=action
    }
    private func flip(_ step:Int){
        if InkMode.active {
            guard !changingPage else{return}; changingPage=true
            Task { @MainActor in
                try? await Task.sleep(for:.milliseconds(145))
                changePage(step);changingPage=false
            }
        } else {changePage(step)}
    }
    private func changePage(_ step:Int){
        guard persist() else{return}
        if pad.pages.indices.contains(index+step) {activate(index+step)}
        else if let turn {turn(step);dismiss()}
    }
    private func add(_ page:PadPage){
        capture()
        var newPage = page
        if newPage.layout == nil { newPage.layout=current.layout?.emptyCopy }
        if newPage.landscape == nil { newPage.landscape = current.landscape ?? false }
        pad.pages.insert(newPage,at:index+1);activate(index+1);persist()
    }
    private func setOrientation(_ wide: Bool) {
        guard wide != (current.landscape ?? false) else { return }
        capture()
        var page = current
        page.landscape = wide
        let box = page.sheetBounds
        // Use the same transform for visible and hidden layers. Shrink only
        // when ink would otherwise be cropped by the shorter edge.
        let drawings = page.layers.map { try? PKDrawing(data: $0.ink) }
        let extent = drawings.compactMap { $0?.bounds }.filter { !$0.isEmpty }.reduce(CGRect.null) { $0.union($1) }
        if !extent.isEmpty {
            let factor = min(1, (box.width - 4) / max(1, extent.maxX), (box.height - 4) / max(1, extent.maxY))
            if factor < 1 {
                for i in page.layers.indices {
                    if let drawing = drawings[i] {
                        page.layers[i].ink = drawing.transformed(using: CGAffineTransform(scaleX: factor, y: factor)).dataRepresentation()
                    }
                }
            }
        }
        pad.pages[index] = page
        activate(index, layer)
        persist()
    }

    private func icon(_ name:String,_ label:String,_ action:@escaping ()->Void)->some View {
        Button(action:action){InkGlyph(name).frame(width:36,height:39)}.accessibilityLabel(label)
    }
    private func shown(_ key:String)->Binding<Bool>{
        Binding(get:{pop==key},set:{if !$0 {pop=""}})
    }
    var body:some View {
        VStack(spacing:expanded ? 0:5) {
            if !expanded {
            top
            Hairline()
            if brush == .erase { EraserPicker().padding(.vertical, 4) }
            }
            HStack(spacing:0){
                if !expanded && !leftHand {rail}
                GeometryReader { geo in
                    let box = current.sheetBounds
                    let zoom=min(geo.size.width/box.width,geo.size.height/box.height)
                    sheet.frame(width:box.width,height:box.height).scaleEffect(zoom)
                        .frame(width:geo.size.width,height:geo.size.height)
                        .overlay(alignment:leftHand ? .topTrailing:.topLeading){
                            if let toolHint {
                                VStack(alignment:.leading,spacing:4){
                                    Text(toolHint.rawValue).font(.headline)
                                    Text(toolHint.usage).font(.subheadline)
                                }.padding(12).frame(maxWidth:262,alignment:.leading)
                                    .background(.white,in:RoundedRectangle(cornerRadius:12))
                                    .overlay(RoundedRectangle(cornerRadius:12).stroke(.black.opacity(0.23)))
                                    .padding(10).allowsHitTesting(false)
                            }
                        }
                }
                if !expanded && leftHand {rail}
            }
            if !expanded { HStack(spacing:12){
                icon("chevron.left","Назад"){flip(-1)}.disabled(index==0 && turn==nil)
                Button("\(index+1) / \(pad.pages.count)"){pop="pages"}.monospacedDigit()
                    .popover(isPresented:shown("pages")){pagesMenu}
                icon("chevron.right","Вперёд"){flip(1)}.disabled(index==pad.pages.count-1 && turn==nil)
                icon("plus","Следующий лист"){add(PadPage(style:current.style))}
                Button(current.checked ? "Готово ✓":"Отметить"){pad.pages[index].checked.toggle();later()}.font(.footnote)
                if !status.isEmpty {Text(status).font(.caption)}
            }
            }
        }.padding(expanded ? 0 : 10).background(Color(red:0.93,green:0.918,blue:0.877).ignoresSafeArea())
            .ignoresSafeArea(.container, edges: expanded ? .all : [])
            .overlay {
                if expanded {
                    DrawingFocus(doc:doc,brush:Binding(get:{brush},set:{pad.tool=$0.rawValue;later()}),expanded:$expanded)
                }
            }.statusBarHidden(expanded)
            .tint(Color(white:0.2)).preferredColorScheme(.light).modifier(InkScreen())
            .onChange(of:doc.version){_,_ in later()}
            .onChange(of:phase){_,v in if v != .active {persist()} }
            .onDisappear{hintJob?.cancel();persist()}
            .sheet(isPresented:Binding(get:{!mode.isEmpty},set:{if !$0 {mode=""}})){modal.grayscale(InkMode.active ? 1:0)}
            .sheet(item:$share){SystemShare(item:$0.item)}
            .sheet(item:$source){material in BookAnalysis(source:material,keep:{text in add(PadPage(text:text));source=nil})}
    }
    private var top:some View {
        HStack(spacing:6){
            icon("chevron.backward","Закрыть"){if persist(){dismiss()}}
            Button{mode="info"}label:{Text(pad.title).font(.system(.headline,design:.serif)).lineLimit(1)}
            Spacer()
            icon("arrow.up.left.and.arrow.down.right","Рисовать на весь экран"){toolHint=nil;expanded=true}
            icon("arrow.uturn.backward","Отменить"){doc.undo()}.disabled(!doc.canUndo)
            icon("arrow.uturn.forward","Вернуть"){doc.redo()}.disabled(!doc.canRedo)
            icon("square.3.layers.3d","Слои"){pop="layers"}.popover(isPresented:shown("layers")){layers}
            icon("textformat","Текст и вставки"){compose()}
            Menu {
                Button {compose()} label:{Label("Текст и поля листа",systemImage:"textformat")}
                ForEach(PageElementKind.allCases,id:\.self) { kind in
                    Button {compose(kind)} label:{Label(kind.rawValue,systemImage:kind.symbol)}
                        .disabled((current.layout?.elements.count ?? 0)>=100)
                }
            } label:{ InkGlyph("plus.square").frame(width:36,height:39) }
            .accessibilityLabel("Вставить таблицу, список или поле")
            Menu {
                Button("Написать и вставить"){handwritten("write")}
                Button("Текст с этого листа"){handwritten("typeInk")}
                Button("Распознать для поиска"){handwritten("ocr")}
            } label:{
                ViewThatFits(in:.horizontal) {
                    Label("Рукопись → текст",systemImage:"pencil.and.scribble").fixedSize()
                    InkGlyph("pencil.and.scribble").frame(width:38,height:40)
                }
            }.accessibilityLabel("Рукопись в печатный текст")
            Menu {
                Button("Распознать написанное на листе"){handwritten("typeInk")}
                if InferenceMode.enabled {
                    Button("ИИ · лист"){analyze(current.searchableText)}
                    Button("ИИ · весь блокнот"){analyze(pad.bodyText)}
                }
                Button("На стену"){capture();if WallStore.shared.put(WallObject(caption:pad.title,kind:"Лист"),image:PagePrint.image(current)){status="В кабинете"}}
                Picker("Ориентация листа", selection: Binding(get: { current.landscape ?? false }, set: setOrientation)) {
                    Label("Книжная", systemImage: "rectangle.portrait").tag(false)
                    Label("Альбомная", systemImage: "rectangle").tag(true)
                }
                Menu("Бумага"){ForEach(LeafStyle.allCases,id:\.self){item in Button(item.rawValue){pad.pages[index].style=item;later()}}}
                Toggle("Выравнивать фигуры",isOn:$snap)
                Divider()
                ForEach(["pdf","png","svg","html"],id:\.self){ext in
                    Button(ext=="pdf" ? "Весь блокнот · PDF" : ext=="html" ? "Текст · веб-заметка" : "Лист · "+ext.uppercased()){
                        capture()
                        do {share=ExportSheet(item:try PagePrint.export(pad,index,ext))}
                        catch {status=error.localizedDescription}
                    }
                }
                Button("Передать редактируемую копию"){
                    capture()
                    var copy=pad
                    copy.id=UUID();copy.source=nil;copy.section=nil;copy.anchor=nil
                    let url=FileManager.default.temporaryDirectory.appendingPathComponent(copy.id.uuidString+".json")
                    do{try StudioDisk.save(copy,to:url);share=ExportSheet(item:url)}
                    catch{status=error.localizedDescription}
                }
                Button("Slack или Miro"){mode="send"}.disabled(pad.bodyText.isEmpty)
            } label:{InkGlyph("ellipsis.circle").frame(width:38,height:40)}.accessibilityLabel("Бумага, ИИ и обмен")
        }
    }
    private func analyze(_ text:String){
        source=ReadingMaterial(title:pad.title,text:String(text.prefix(48000)),excerpt:text.count>48000)
    }
    private var rail:some View {
        ScrollView(.vertical,showsIndicators:false){
            VStack(spacing:6){
                ForEach(Brush.studio,id:\.self){tool in
                    icon(tool.symbol,tool.rawValue){pick(tool)}.accessibilityHint(tool.usage).help(tool.rawValue+" · "+tool.usage)
                        .foregroundStyle(InkMode.active && tool==brush ? Color.white : Color.black)
                        .background(tool==brush ? Color.black.opacity(InkMode.active ? 1:0.11):.clear,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:17))
                }
                Button{pop="pen"}label:{Circle().fill(Color(uiColor:tint)).frame(width:26,height:26).overlay(Circle().stroke(.gray))}
                    .popover(isPresented:shown("pen")){penSettings}
                icon("slider.horizontal.3","Толщина и цвет"){pop="pen"}
            }.padding(6)
        }.frame(width:52)
    }
    private var penSettings:some View {
        VStack(alignment:.leading,spacing:15){
            Text(brush.rawValue).font(.title2)
            Text(brush.usage).font(.subheadline)
            if brush == .erase { EraserPicker() } else {
            Text("Толщина · \(pad.thickness.formatted())")
            Slider(value:$pad.thickness,in:1...12,step:0.5)
            Text("Насыщенность · \(Int(pad.opacity*100)) %")
            Slider(value:$pad.opacity,in:0.1...1)
            if !InkMode.active {
            ColorPicker("Цвет",selection:Binding(get:{Color(uiColor:tint.withAlphaComponent(1))},set:{color in
                var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
                UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a)
                pad.color=Int(255*r)*65536+Int(255*g)*256+Int(255*b)
            }),supportsOpacity:false)
            Text("Для смешивания пройдитесь акварелью или полупрозрачным маркером поверх другого цвета.").font(.footnote)
            }
            }
        }.padding(24).frame(width:312).onDisappear{later()}
    }
    private var sheet:some View {
        ZStack {
            PadBackground(page:backgroundPage).equatable().allowsHitTesting(false)
            ForEach(current.layers.indices,id:\.self){i in
                if i == layer {
                    DrawingCanvas(document:doc,brush:brush,color:tint,width:pad.thickness)
                        .opacity(current.layers[i].visible ? 1:0).allowsHitTesting(current.layers[i].visible)
                } else if current.layers[i].visible {
                    PadInk(data:current.layers[i].ink,box:current.sheetBounds).equatable().allowsHitTesting(false)
                }
            }
        }.clipped().background(Color.white.shadow(color:.black.opacity(0.09),radius:5,y:2))
    }
    @State private var frozen:PadPage?
    @State private var insertedBlock:UUID?
    private var backgroundPage:PadPage {
        if let frozen,mode=="text" {return frozen}
        var p=current;p.layers=[];return p
    }
    private func compose(_ kind:PageElementKind?=nil) {
        capture()
        frozen=backgroundPage
        insertedBlock=nil
        if let kind {
            var layout=current.layout ?? PageLayout()
            let element=PageElement(kind)
            layout.elements.append(element)
            insertedBlock=element.id
            pad.pages[index].layout=layout
            pad.pages[index].showText=true
            later()
        }
        mode="text"
    }
    private var pagesMenu:some View {
        List {
            ForEach(pad.pages.indices,id:\.self){i in
                Button{capture();activate(i)}label:{
                    HStack {Image(systemName:pad.pages[i].landscape == true ? "rectangle":"rectangle.portrait");Text("\(i+1)").monospacedDigit();Text(pad.pages[i].text.isEmpty ? pad.pages[i].style.rawValue:pad.pages[i].text).lineLimit(1)
                        if pad.pages[i].checked {InkGlyph("checkmark")}
                    }
                }
            }
            Button("Дублировать лист"){capture();var p=current;p.id=UUID();p.landscape=current.landscape ?? false;add(p)}
            Button("Лист выше"){capture();pad.pages.swapAt(index,index-1);activate(index-1);persist()}.disabled(index==0)
            Button("Удалить лист",role:.destructive){pop="";mode="delete"}.disabled(pad.pages.count==1)
        }.frame(width:330,height:395)
    }
    private var layers:some View {
        List {
            Button("Добавить слой"){capture();pad.pages[index].layers.append(InkLayer(name:"Слой \(current.layers.count+1)"));activate(index,current.layers.count-1)}
            ForEach(current.layers.indices.reversed(),id:\.self){i in
                HStack {
                    Button {pad.pages[index].layers[i].visible.toggle();later()}label:{InkGlyph(current.layers[i].visible ? "eye":"eye.slash")}
                    Button{capture();pad.pages[index].layers[i].visible=true;activate(index,i)}label:{
                        Text(current.layers[i].name).bold(layer==i)
                    }
                    Spacer()
                    if i==layer{InkGlyph("pencil")}
                    Menu {
                        Button("Выше"){capture();pad.pages[index].layers.swapAt(i,i+1);activate(index,i+1)}.disabled(i+1==current.layers.count)
                        Button("Объединить с нижним"){merge(i)}.disabled(i==0)
                        Button("Удалить слой",role:.destructive){pop="";mode="remove\(i)"}.disabled(current.layers.count<2)
                    }label:{InkGlyph("ellipsis.circle")}
                }.buttonStyle(.borderless)
            }
            Toggle("Текст",isOn:$pad.pages[index].showText)
            if current.picture != nil {Toggle("Вырезка",isOn:$pad.pages[index].showPicture)}
            Text("Выберите слой для рисования. Лассо перемещает штрихи выбранного слоя. Порядок в списке соответствует наложению.").font(.footnote)
        }.frame(width:340,height:428).onDisappear{later()}
    }
    private func merge(_ i:Int){
        capture()
        let bottom=(try? PKDrawing(data:current.layers[i-1].ink)) ?? PKDrawing()
        let top=(try? PKDrawing(data:current.layers[i].ink)) ?? PKDrawing()
        pad.pages[index].layers[i-1].ink=PKDrawing(strokes:bottom.strokes+top.strokes).dataRepresentation()
        pad.pages[index].layers[i-1].visible=true
        pad.pages[index].layers.remove(at:i)
        activate(index,i-1);persist()
    }
    @ViewBuilder private var modal:some View {
        if ["write","ocr","typeInk"].contains(mode) {
            WriteText(image:preview,page:mode=="write" ? nil:current,notebookMode:mode,
                      context:PenContext(preceding:current.text,nearby:pad.title+" "+pad.tags)){v in
                if mode=="ocr" {pad.pages[index].recognition=v;status="Текст сохранён для поиска"}
                else if mode=="typeInk" {
                    // Preserve the handwritten original, including hidden layers.
                    add(PadPage(style:current.style,text:v))
                    status="Печатный лист добавлен. Рукопись на предыдущем листе"
                } else {append(v);status="Текст вставлен"}
                persist()
            }
        } else if mode=="send" {TeamSend(text:pad.bodyText)}
        else if mode=="text" {
            PageComposer(page:$pad.pages[index],layout:Binding(
                get:{current.layout ?? PageLayout()},
                set:{pad.pages[index].layout=$0;pad.pages[index].showText=true;later()}
            ),initialBlock:insertedBlock,finish:{if persist(){mode=""}})
            .onChange(of:current.text){_,_ in pad.pages[index].showText=true;later()}
            .onDisappear{frozen=nil;persist()}
        } else {
            NavigationStack {
                Form {
                    if mode=="info" {
                        PadMetadata(pad:$pad)
                        PadCoverOptions(pad:$pad)
                    } else {
                        Button(mode=="delete" ? "Удалить лист безвозвратно":"Удалить слой безвозвратно",role:.destructive){
                            capture()
                            if mode=="delete" && pad.pages.count>1 {pad.pages.remove(at:index);activate(max(0,index-1))}
                            else if let i=Int(mode.dropFirst(6)),current.layers.indices.contains(i),current.layers.count>1 {
                                pad.pages[index].layers.remove(at:i);activate(index)
                            }
                            persist();mode=""
                        }
                    }
                }.navigationTitle("Блокнот")
                    .toolbar{Button("Готово"){if persist(){mode=""}}}
            }.onDisappear{persist()}
        }
    }
    private func append(_ v:String){
        let joined=current.text.isEmpty ? v : current.text+"\n"+v
        pad.pages[index].text=joined;pad.pages[index].showText=true
    }
}

private struct PadBackground:View,Equatable {
    let page:PadPage
    static func ==(a:Self,b:Self)->Bool {
        let x=a.page,y=b.page
        return x.layout==y.layout && x.landscape==y.landscape && x.style==y.style && x.text==y.text && x.picture==y.picture && x.showText==y.showText && x.showPicture==y.showPicture
    }
    var body:some View {Image(uiImage:PagePrint.image(page)).resizable()}
}
private struct PadInk:View,Equatable {
    let data:Data
    let box:CGRect
    var body:some View {
        if let img=PagePrint.ink(data,bounds:box) {Image(uiImage:img).resizable()}
    }
}
