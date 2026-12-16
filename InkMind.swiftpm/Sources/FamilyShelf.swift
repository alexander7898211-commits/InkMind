import SwiftUI
import VisionKit
import AVFoundation
import QuickLook

struct FamilyTarget:Identifiable {
    let id=UUID()
    var book:Book?
}

@MainActor private final class FamilyModel:ObservableObject {
    private struct Cache:Codable {
        var entries=[FamilyEntry]()
        var local=[String:UUID]()
        var date:Date?
        var pin:Data?
    }
    private let account="family.windows.1"
    private let key="family.catalog.1"
    @Published private var cache=Cache()
    @Published private(set) var busy=false
    @Published var status=""
    @Published private(set) var address=""
    var entries:[FamilyEntry] {cache.entries}
    var last:Date? {cache.date}
    private var work:Task<Void,Never>?
    init(){
        if let data=UserDefaults.standard.data(forKey:key),let saved=try? JSONDecoder().decode(Cache.self,from:data) {cache=saved}
        if let host=try? credentials() {address=host.address}
    }
    private func persist(){
        if let data=try? JSONEncoder().encode(cache){UserDefaults.standard.set(data,forKey:key)}
    }
    func local(_ entry:FamilyEntry,_ library:Library)->Book? {
        guard let id=cache.local[entry.hash] else{return nil}
        return library.books.first{$0.id==id}
    }
    func forget(){
        do {
            try Vault.clearAccount(account)
            address="";cache=Cache();persist();status="Связь отключена. Скачанные книги остались на iPad."
        } catch {status=error.localizedDescription}
    }
    private func credentials()throws->FamilyHost {
        guard let code=try Vault.readAccount(account) else {throw FamilyError.pair}
        return try FamilyHost(code)
    }
    private func run(_ action:@escaping @MainActor () async throws->Void) {
        guard !busy else{return}
        busy=true
        work=Task {
            defer {busy=false;work=nil}
            do {try await action()}
            catch is CancellationError {status="Остановлено. Полученные книги сохранены."}
            catch {status=error.localizedDescription}
        }
    }
    func cancel(){work?.cancel()}
    func refresh(_ library:Library,all:Bool,code:String?=nil) {
        run { [self] in
            status="Подключаюсь к компьютеру…"
            let host:FamilyHost
            if let code {host=try FamilyHost(code)} else {host=try credentials()}
            let list=try await FamilyLink(host).list()
            try Task.checkCancellation()
            if let code { try Vault.saveAccount(code,for:account) }
            address=host.address
            if cache.pin != host.pin { cache=Cache();cache.pin=host.pin }
            let sources=library.books.map(\.familySource)
            let ids=Set(sources.map(\.id))
            var known=cache.local.filter{ids.contains($0.value)}
            let pending=list.filter{known[$0.hash]==nil}
            let matches=await Task.detached(priority:.utility){FamilySource.match(pending,in:sources)}.value
            known.merge(matches){a,_ in a}
            cache.entries=list;cache.local=known;cache.date=Date();persist()
            let wanted=list.filter{known[$0.hash]==nil}
            if !all || wanted.isEmpty {
                status="На полке — \(list.count). Новых на этом iPad — \(wanted.count)."
                return
            }
            var count=0,errors=[String]()
            for (i,item) in wanted.enumerated(){
                try Task.checkCancellation()
                status="Загружаю \(i+1) из \(wanted.count) · \(item.title)"
                do { _ = try await obtain(item,library:library,host:host);count+=1 }
                catch let error as FamilyError {throw error}
                catch is CancellationError {throw CancellationError()}
                catch { errors.append(item.title) }
            }
            status="Добавлено книг — \(count)." + (errors.isEmpty ? "" : " Не удалось открыть · "+errors.prefix(3).joined(separator:", "))
        }
    }
    private func obtain(_ item:FamilyEntry,library:Library,host:FamilyHost) async throws->Book {
        if let saved=local(item,library){return saved}
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer {try? FileManager.default.removeItem(at:dir)}
        let file=try await FamilyLink(host).download(item,to:dir)
        try Task.checkCancellation()
        let book=try await library.receiveFamily(file)
        cache.local[item.hash]=book.id;persist()
        return book
    }
    func get(_ item:FamilyEntry,library:Library,open:@escaping(Book)->Void) {
        if let saved=local(item,library){open(saved);return}
        run { [self] in
            status="Загружаю · "+item.title
            let book=try await obtain(item,library:library,host:credentials())
            status="Сохранено на этом iPad."
            open(book)
        }
    }
    func put(_ book:Book){
        run { [self] in
            let host=try credentials()
            status="Передаю оригинал…"
            let source=book.familySource
            let item=try await Task.detached(priority:.utility){try source.describe(book.title)}.value
            try await FamilyLink(host).upload(item,from:source)
            cache.local[item.hash]=book.id
            if !cache.entries.contains(where:{$0.id==item.id}) {cache.entries.append(item)}
            persist()
            status="«\(book.title)» на семейной полке. На другом iPad нажмите «Синхронизировать»."
        }
    }
}

struct FamilyShelf:View {
    @ObservedObject var library:Library
    @State var selected:Book?=nil
    @StateObject private var model=FamilyModel()
    @AppStorage("family.fetchAll") private var all=true
    @AppStorage("paper") private var paper=Paper.paper
    @Environment(\.dismiss) private var dismiss
    @State private var pairing=false
    @State private var picker=false
    @State private var reading:Book?
    @State private var quick:URL?
    @State private var search=""
    @State private var disconnect=false
    @State private var scan=""
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:19) {
                    if model.address.isEmpty {
                        Image(systemName:"desktopcomputer").font(.system(size:44,weight:.light)).padding(.top,30)
                        Text("Одна полка на двоих").font(.system(.largeTitle,design:.serif))
                        Text("Откройте InkMind на ПК в той же домашней сети. Включите обмен и нажмите «Подключить iPad». Отсканируйте код на каждом планшете.")
                        Button{pairing=true}label:{Label("Сканировать QR-код",systemImage:"qrcode.viewfinder")}.buttonStyle(.borderedProminent)
                    } else {controls}
                    if !model.status.isEmpty { Text(model.status).font(.callout).textSelection(.enabled) }
                    if model.busy {HStack{ProgressView();Spacer();Button("Остановить"){model.cancel()}}}
                    if let selected,!model.address.isEmpty {confirmation(selected)}
                    Hairline()
                    Text("Общими становятся только оригиналы книг. У каждого своё место чтения, закладки, рисунки и история ИИ. Скачанные книги доступны без ПК.").font(.footnote).foregroundStyle(.secondary)
                    if !model.entries.isEmpty {catalog}
                }.frame(maxWidth:930,alignment:.leading).padding(28)
            }.background(PaperStock(paper:paper).ignoresSafeArea()).navigationTitle("Семейная полка")
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("Книги"){dismiss()}.disabled(model.busy)}
                    ToolbarItem(placement:.primaryAction){
                        Menu{
                            Button("Сканировать код ПК"){pairing=true}
                            if !model.address.isEmpty {Button("Отключить ПК",role:.destructive){disconnect=true}}
                        }label:{Image(systemName:"ellipsis.circle")}.disabled(model.busy)
                    }
                }
        }.printed(on:paper)
            .confirmationDialog("Отключить этот ПК? Книги останутся на iPad.",isPresented:$disconnect,titleVisibility:.visible){ Button("Отключить",role:.destructive){model.forget()} }
            .fullScreenCover(item:$reading){book in Reader(book:book)}
            .quickLookPreview($quick)
            .sheet(isPresented:$pairing,onDismiss:{
                if !scan.isEmpty {let code=scan;scan="";model.refresh(library,all:false,code:code)}
            }){ FamilyScan{code in scan=code;pairing=false} }
            .sheet(isPresented:$picker){bookPicker}
    }
    private var controls:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Label(model.address,systemImage:"desktopcomputer")
                Spacer()
                if let time=model.last {Text(time,format:.dateTime.day().month().hour().minute()).foregroundStyle(.secondary)}
            }.font(.subheadline)
            Toggle("Скачивать новые книги при синхронизации",isOn:$all)
            HStack{
                Button{model.refresh(library,all:all)}label:{Label("Синхронизировать",systemImage:"arrow.triangle.2.circlepath")}.buttonStyle(.borderedProminent)
                Button{picker=true}label:{Label("Добавить на ПК",systemImage:"plus")}.buttonStyle(.bordered)
            }
        }.disabled(model.busy || library.importing)
    }
    private func confirmation(_ book:Book)->some View {
        VStack(alignment:.leading,spacing:12){
            Text("Отправить «\(book.title)» на общий ПК?").bold()
            Text("Проверьте сам файл. В нём могут быть комментарии, добавленные вне InkMind.").font(.footnote)
            HStack { Button("Передать оригинал"){selected=nil;model.put(book)}.buttonStyle(.bordered)
                Button("Отмена"){selected=nil} }
        }.padding(16).background(paper.print.opacity(0.06),in:RoundedRectangle(cornerRadius:10)).disabled(model.busy)
    }
    private var bookPicker:some View {
        NavigationStack {
            List {
                ForEach(library.books){book in
                    let eligible=book.familySource.file != nil
                    Button {selected=book;picker=false} label:{
                        VStack(alignment:.leading){
                            Text(book.title)
                            if !eligible {Text("Старая копия без оригинала. Добавьте исходный файл на ПК.").font(.caption)}
                        }
                    }.disabled(!eligible)
                }
            }.navigationTitle("Передать книгу").toolbar{Button("Отмена"){picker=false}}
        }
    }
    private var catalog:some View {
        LazyVStack(alignment:.leading,spacing:16){
            TextField("Поиск по семейной полке",text:$search).textFieldStyle(.roundedBorder)
            ForEach(model.entries.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)}){entry in
                let book=model.local(entry,library)
                Button{model.get(entry,library:library,open:open)}label:{
                    HStack(spacing:18){
                        if let book {Cover(book:book).frame(width:54,height:77)}
                        else {Image(systemName:"book.closed").font(.title).frame(width:54,height:77).background(paper.print.opacity(0.06))}
                        VStack(alignment:.leading,spacing:6){
                            Text(book?.title ?? entry.title).font(.system(.headline,design:.serif)).lineLimit(2)
                            Text(entry.ext.uppercased()+" · "+ByteCountFormatter.string(fromByteCount:Int64(entry.size),countStyle:.file))
                                .font(.caption).foregroundStyle(.secondary)
                            if let book,book.lastRead != nil {ProgressView(value:book.position/Double(max(1,book.count))).frame(maxWidth:170)}
                        }
                        Spacer()
                        Image(systemName:book==nil ? "arrow.down.circle":"chevron.right")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.busy || library.importing)
                Hairline()
            }
        }
    }
    private func open(_ book:Book){
        if book.previewOnly {quick=book.original}
        else {library.opened(book);reading=book}
    }
}

private struct FamilyScan:View {
    let receive:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera=false
    @State private var pasted=""
    @State private var issue=""
    var body:some View{
        NavigationStack{
            VStack(spacing:18){
                if camera && DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    FamilyCamera(receive:receive).clipShape(RoundedRectangle(cornerRadius:16))
                }else{Image(systemName:"qrcode").font(.largeTitle)}
                Text("Наведите камеру на код в InkMind для Windows. Код даёт доступ к общей полке, не пересылайте его посторонним.").font(.footnote)
                SecureField("Или вставьте код подключения",text:$pasted).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !issue.isEmpty {Text(issue)}
                Button("Подключиться по вставленному коду"){
                    if (try? FamilyHost(pasted)) != nil {receive(pasted)}
                    else {issue=FamilyError.pair.localizedDescription}
                }.disabled(pasted.isEmpty)
            }.task {
                if Bundle.main.object(forInfoDictionaryKey:"NSCameraUsageDescription") != nil {
                    camera=await AVCaptureDevice.requestAccess(for:.video)
                    if !camera {issue="Разрешите доступ к камере в настройках iPad."}
                }
            }.padding(24).navigationTitle("Подключение к ПК").navigationBarTitleDisplayMode(.inline)
                .toolbar{Button("Отмена"){dismiss()}}
        }
    }
}
private struct FamilyCamera:UIViewControllerRepresentable {
    let receive:(String)->Void
    final class Scanner:NSObject,DataScannerViewControllerDelegate {
        let receive:(String)->Void
        var sent=false
        init(_ value:@escaping(String)->Void){receive=value}
        func dataScanner(_ scanner:DataScannerViewController,didAdd addedItems:[RecognizedItem],allItems:[RecognizedItem]){
            guard !sent else{return}
            for item in addedItems {
                if case .barcode(let code)=item,let raw=code.payloadStringValue,(try? FamilyHost(raw)) != nil {
                    sent=true;scanner.stopScanning();receive(raw);return
                }
            }
        }
    }
    func makeCoordinator()->Scanner {Scanner(receive)}
    func makeUIViewController(context:Context)->DataScannerViewController{
        let scanner=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],qualityLevel:.balanced,recognizesMultipleItems:false,isHighlightingEnabled:true)
        scanner.delegate=context.coordinator
        DispatchQueue.main.async{try? scanner.startScanning()}
        return scanner
    }
    func updateUIViewController(_ controller:DataScannerViewController,context:Context){}
    static func dismantleUIViewController(_ controller:DataScannerViewController,coordinator:Scanner){controller.stopScanning()}
}
