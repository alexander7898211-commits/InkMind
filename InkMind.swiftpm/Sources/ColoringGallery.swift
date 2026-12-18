import SwiftUI
import UniformTypeIdentifiers

enum ColoringPalette {
    static let names = ["Ботаника","Сумерки","Акварель","Терракота"]
    private static let swatches:[[UInt32]] = [
        [0xF5EED5,0xD6DBA3,0xB8D9DF,0x517D9E,0xF5D589,0xD8A646,0xE08B62,0xB34C41,0x93B36E,0x487B57,0x193F38,0x453731],
        [0xEEDFEF,0xFFCE8D,0xA1BDD3,0x6184B1,0xD0B8DC,0x9272AB,0xED8F93,0xB34667,0x9CC8C0,0x3A7885,0x582F65,0x20243C],
        [0xF8F1D6,0xF3E2A3,0x9BD7DB,0x8AB6CE,0xF7C59D,0xEC998E,0xBAA4D9,0x838ABD,0xD3DEAA,0x83B196,0x61537B,0x735246],
        [0xFAEED6,0xF6DBAB,0x9BC9CE,0x296776,0xF0AD78,0xCCA147,0xCF764E,0xA95232,0x96A378,0x3F604B,0x44291F,0x384353]
    ]
    static func colors(_ slot:Int, mono:Bool) -> [UInt32] {
        if mono {
            let count = slot == -1 ? 7 : 12
            return (0..<count).map { i in
                let shade = UInt32(228-(i*222)/(count-1))
                return UInt32(0xFF000000) | (shade * 0x010101)
            }
        }
        if slot == -1 { return ColoringButterfly.palette }
        return swatches[swatches.indices.contains(slot) ? slot : 0].map { rgb in
            0xff000000 | (rgb & 255) << 16 | rgb & 0x00ff00 | (rgb >> 16)
        }
    }
    static func tint(_ packed:UInt32) -> Color {
        Color(red:Double(packed & 255)/255,green:Double((packed>>8) & 255)/255,blue:Double((packed>>16) & 255)/255)
    }
}

private struct ColoringChoice:Identifiable {
    let id = UUID()
    let title:String
    var remote:URL?
    var data:Data?
    var pages = 1
    var sample:Bool { remote == nil && data == nil }
}

struct ColoringGallery:View {
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("coloring.online") private var online = true
    @State private var items = [ColoringSheet]()
    @State private var pending:ColoringChoice?
    @State private var active:ColoringSheet?
    @State private var next:ColoringSheet?
    @State private var remove:ColoringSheet?
    @State private var importing = false
    @State private var warning:String?

    var body:some View {
        VStack(spacing:0) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:24) { heading; Spacer(); picker.frame(width:257); add }
                VStack(spacing:12) { HStack { heading; Spacer(); add }; picker }
            }.padding(.horizontal,22).padding(.vertical,14)
            Hairline()
            ZStack {
                if online {
                    ColoringCatalog { url,title in
                        guard pending == nil, active == nil else { return }
                        pending = ColoringChoice(title:title,remote:url)
                    }.opacity(online ? 1:0).allowsHitTesting(online)
                }
                if !online { saved }
            }
        }
        .printed(on:paper)
        .onAppear { reload() }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.pdf,.png,.jpeg,.heic],allowsMultipleSelection:false) { result in
            do {
                guard let url = try result.get().first else { return }
                Task {
                    do {
                        let (data,pages) = try await Task.detached(priority:.userInitiated) { try ColoringFiles.local(url) }.value
                        pending = ColoringChoice(title:url.deletingPathExtension().lastPathComponent,data:data,pages:pages)
                    } catch { warning = error.localizedDescription }
                }
            } catch { warning = error.localizedDescription }
        }
        .sheet(item:$pending,onDismiss:{
            if let next { online = false; active = next; self.next = nil }
        }) { choice in
            ColoringSetup(choice:choice,existing:items.first(where:{choice.remote != nil && $0.origin == choice.remote})) { sheet in
                next = sheet
                pending = nil
            }
        }
        .fullScreenCover(item:$active,onDismiss:reload) { sheet in
            ColoringEditor(sheet:sheet)
        }
        .alert("Не удалось открыть раскраску",isPresented:Binding(get:{warning != nil},set:{if !$0 { warning=nil }})) {
            Button("Закрыть") {}
        } message:{Text(warning ?? "")}
        .confirmationDialog("Удалить раскраску вместе с её цветами?",isPresented:Binding(
            get:{remove != nil},set:{if !$0 { remove = nil }}),titleVisibility:.visible,presenting:remove) { item in
                Button("Удалить «\(item.title)»",role:.destructive) {
                    do { try FileManager.default.removeItem(at:item.directory); reload() }
                    catch { warning = error.localizedDescription }
                }
                Button("Отмена",role:.cancel){}
        }
    }

    private var heading:some View {
        Text("Раскраски").font(.system(size:31,weight:.bold,design:.serif)).fixedSize()
    }

    private var picker:some View {
        Picker("Раздел",selection:$online) {
            Text("Каталог").tag(true)
            Text("Мои листы · \(items.count)").tag(false)
        }.pickerStyle(.segmented)
    }

    @ViewBuilder private var add:some View {
        Button {
            pending = ColoringChoice(title:"Витражная бабочка")
        } label: {
            Label("Пример",systemImage:"ladybug").font(.subheadline.weight(.medium)).fixedSize().frame(minHeight:44)
        }.buttonStyle(.plain)
        Button { importing = true } label: {
            Label("Из файлов",systemImage:"plus").font(.subheadline.weight(.semibold))
                .fixedSize().padding(.horizontal,15).frame(minHeight:44)
                .foregroundStyle(paper.color).background(paper.print,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:10))
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var saved:some View {
        if items.isEmpty {
            ContentUnavailableView {
                Label("Здесь будут ваши работы",systemImage:"paintpalette")
            } description: {
                Text("Выберите рисунок в каталоге или добавьте свой PDF, PNG или JPEG. После открытия лист доступен без интернета.")
            } actions: {
                Button("Выбрать рисунок") { online = true }.buttonStyle(.bordered)
            }
        } else {
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:200,maximum:330),spacing:26)],alignment:.leading,spacing:30) {
                    ForEach(items) { sheet in
                        Button { active = sheet } label: {
                            VStack(alignment:.leading,spacing:10) {
                                ColoringThumbnail(sheet:sheet)
                                Text(sheet.title).font(.system(.headline,design:.serif))
                                    .multilineTextAlignment(.leading).lineLimit(2,reservesSpace:true)
                                HStack {
                                    Label(sheet.numbered ? "По номерам":"Свободно",
                                          systemImage:sheet.numbered ? "number":"pencil.tip")
                                    Spacer()
                                    Image(systemName:"arrow.down.circle.fill").accessibilityLabel("На iPad")
                                }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .contextMenu {
                                Button("Продолжить",systemImage:"pencil") { active = sheet }
                                Button("Удалить",systemImage:"trash",role:.destructive) { remove = sheet }
                            }
                    }
                }.padding(26)
            }
        }
    }

    private func reload() {
        do { items = try ColoringFiles.list() } catch { warning = error.localizedDescription }
    }
}

private struct ColoringThumbnail:View {
    let sheet:ColoringSheet
    @State private var preview:UIImage?
    var body:some View {
        Color.white.aspectRatio(0.76,contentMode:.fit)
            .overlay {
                if let preview { Image(uiImage:preview).resizable().scaledToFit().padding(8) }
                else { Image(systemName:"doc").foregroundStyle(.gray) }
            }
            .overlay(Rectangle().stroke(.black.opacity(0.14),lineWidth:1))
            .shadow(color:.black.opacity(InkMode.active ? 0:0.11),radius:5,x:1,y:4)
            .task(id:sheet.modified) {
                let url = sheet.preview
                preview = await Task.detached(priority:.utility) { UIImage(contentsOfFile:url.path) }.value
            }
    }
}

private struct ColoringSetup: View {
    let choice:ColoringChoice
    let existing:ColoringSheet?
    let open:(ColoringSheet)->Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("coloring.numbered") private var numbered = true
    @AppStorage("coloring.palette") private var palette = 0
    @State private var page = 1
    @State private var title = ""
    @State private var running:Task<Void,Never>?
    @State private var phase = ""
    @State private var warning:String?
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    TextField("Название листа",text:$title).font(.system(.title2,design:.serif).bold())
                        .textFieldStyle(.roundedBorder)
                    if choice.pages > 1 {
                        Stepper("Страница \(page) из \(choice.pages)",value:$page,in:1...choice.pages)
                    }
                    if let existing {
                        Button { open(existing) } label: {
                            Label("Продолжить сохранённую работу",systemImage:"arrow.uturn.right.circle")
                        }.font(.headline)
                    }
                    Picker("Способ",selection:$numbered) {
                        Text("По номерам").tag(true)
                        Text("Свободно").tag(false)
                    }.pickerStyle(.segmented)
                    if choice.sample {
                        Text(numbered ? "Семь цветов образца. Коснитесь номера в палитре, затем участка с таким же номером." : "Раскрасьте бабочку своими цветами.").foregroundStyle(.secondary)
                        HStack(spacing:4) {
                            ForEach(ColoringPalette.colors(-1,mono:InkMode.active),id:\.self) { value in
                                ColoringPalette.tint(value).frame(height:34)
                            }
                        }.clipShape(RoundedRectangle(cornerRadius:5))
                    } else {
                    Text(numbered ? "InkMind найдёт замкнутые области и подпишет их номерами выбранной палитры. Мелкие детали без номера можно залить любым цветом." :
                         "Подбирайте свои оттенки, заливайте области касанием или рисуйте карандашом и кистью.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !InkMode.active {
                        ForEach(ColoringPalette.names.indices,id:\.self) { i in
                            Button { palette = i } label: {
                                VStack(alignment:.leading,spacing:10) {
                                    HStack {
                                        Text(ColoringPalette.names[i]).font(.headline)
                                        Spacer()
                                        Image(systemName:palette == i ? "checkmark.circle.fill":"circle")
                                    }
                                    HStack(spacing:4) {
                                        ForEach(ColoringPalette.colors(i,mono:false),id:\.self) { value in
                                            ColoringPalette.tint(value).frame(height:29)
                                        }
                                    }.clipShape(RoundedRectangle(cornerRadius:4))
                                }.padding(12)
                                    .background(paper.print.opacity(palette == i ? 0.075:0.025),in:RoundedRectangle(cornerRadius:11))
                                    .overlay(RoundedRectangle(cornerRadius:11).stroke(paper.print.opacity(palette == i ? 0.7:0.14)))
                            }.buttonStyle(.plain)
                        }
                    } else { Label("В E-ink доступны оттенки серого",systemImage:"circle.lefthalf.filled") }
                    }
                    if let warning { Text(warning).font(.subheadline).foregroundStyle(.secondary) }
                }.padding(24).disabled(running != nil)
            }.scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge:.bottom) {
                    VStack {
                        Hairline()
                        if running != nil { ProgressView(phase).padding() }
                        else {
                            Button(action:start) {
                                Text(existing == nil ? "Раскрасить" : "Начать новый лист")
                                    .font(.headline).frame(maxWidth:.infinity,minHeight:50)
                                    .foregroundStyle(paper.color).background(paper.print,in:RoundedRectangle(cornerRadius:10))
                            }.buttonStyle(.plain).padding(.horizontal,24).padding(.bottom,12)
                        }
                    }.background(paper.color)
                }
                .navigationTitle("Новая раскраска").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) {
                    Button("Отмена") { running?.cancel(); dismiss() }
                } }
                .toolbarBackground(paper.color,for:.navigationBar).printed(on:paper)
        }.task { title = choice.title }
            .interactiveDismissDisabled(running != nil)
            .onDisappear { running?.cancel() }
    }

    private func start() {
        guard running == nil else { return }
        warning = nil
        let trimmed = title.trimmingCharacters(in:.whitespacesAndNewlines)
        let item = ColoringSheet(id:UUID(),title:trimmed.isEmpty ? "Раскраска":String(trimmed.prefix(160)),
                                 origin:choice.remote,numbered:numbered,palette:choice.sample ? -1:palette,created:Date())
        phase = "Загружаю лист…"
        running = Task {
            defer { running = nil }
            do {
                let data:Data?
                if let local = choice.data { data = local }
                else if let url = choice.remote { data = try await ColoringFiles.download(url) }
                else { data = nil }
                try Task.checkCancellation()
                phase = "Готовлю контуры…"
                let selected = page
                let worker = Task.detached(priority:.userInitiated) {
                    if let data { try ColoringFiles.create(sheet:item,data:data,page:selected) }
                    else { try ColoringFiles.example(item) }
                }
                try await withTaskCancellationHandler(operation:{ try await worker.value },onCancel:{ worker.cancel() })
                try Task.checkCancellation()
                open(item)
            } catch {
                if !Task.isCancelled { warning = error is URLError ? ColoringError.network.localizedDescription : error.localizedDescription }
            }
        }
    }
}
