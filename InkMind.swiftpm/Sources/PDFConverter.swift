import SwiftUI

@MainActor final class PDFJob:ObservableObject {
    enum Phase {case options,reading,paused,packing,preview,saving,done,failed}
    @Published var book:Book?
    @Published var settings=ReflowSettings()
    @Published var phase=Phase.options
    @Published var count=0
    @Published var total=0
    @Published var seconds:Int?
    @Published var scans=0
    @Published var images=0
    @Published var empty=0
    @Published var omitted=0
    @Published var status=""
    @Published var blocks=[ReflowBlock]()
    @Published var result:Book?
    private var file:URL?
    private var worker:Task<Void,Never>?
    private var waiter:CheckedContinuation<Void,Never>?
    private var identity=UUID()

    var headline:String {
        switch phase {
        case .options:return "Преобразовать в EPUB"
        case .reading:return "Обработка · \(count) из \(total)"
        case .paused:return "На паузе · \(count) из \(total)"
        case .packing:return "Сборка EPUB"
        case .preview:return "Проверьте результат"
        case .saving:return "Добавление в библиотеку"
        case .done:return "EPUB в библиотеке"
        case .failed:return "Преобразование прервано"
        }
    }
    func select(_ source:Book){
        if book?.id != source.id {
            reset();book=source
        }
    }
    private func clean(){
        if let file {try? FileManager.default.removeItem(at:file.deletingLastPathComponent())}
        file=nil
    }
    func reset(){
        guard phase != .saving else{return}
        identity=UUID()
        worker?.cancel();worker=nil
        waiter?.resume();waiter=nil
        clean()
        blocks=[];phase = .options;result=nil;status=""
        count=0;total=0;seconds=nil;scans=0;images=0;empty=0;omitted=0
    }
    func pause(){
        if phase == .reading {phase = .paused}
        else if phase == .paused {
            phase = .reading;waiter?.resume();waiter=nil
        }
    }
    private func checkpoint(_ id:UUID) async throws {
        guard id==identity else{throw CancellationError()}
        if phase == .paused {await withCheckedContinuation{waiter=$0}}
        try Task.checkCancellation()
    }
    private func update(_ id:UUID,_ n:Int,_ pages:Int,_ elapsed:Double,_ ocr:Int,_ pictures:Int,_ blanks:Int,_ lost:Int) {
        guard id==identity else{return}
        count=n;total=pages;scans=ocr;images=pictures;empty=blanks;omitted=lost
        if n>=3 && n<pages {seconds=max(1,Int((elapsed/Double(n))*Double(pages-n)))}
        else {seconds=nil}
    }
    private func packing(_ id:UUID){
        if id==identity {phase = .packing}
    }
    private func finish(_ id:UUID,_ values:[ReflowBlock],_ url:URL)->Bool{
        guard id==identity else{return false}
        file=url;blocks=values;phase = .preview;worker=nil;return true
    }
    private func fail(_ id:UUID,_ error:Error){
        if id==identity {phase = .failed;status=error.localizedDescription;worker=nil}
    }
    func start(){
        guard let source=book,phase == .options else{return}
        reset();phase = .reading;total=source.count
        let config=settings,id=identity
        worker=Task.detached(priority:.utility){ [self] in
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("pdf-"+id.uuidString)
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let reader=try PDFExtraction(url:source.pdf,folder:folder)
                var pages=[[PrintLine]](),bytes=0,rows=0,elapsed=0.0
                for n in 0..<reader.total {
                    try await self.checkpoint(id)
                    let start=ProcessInfo.processInfo.systemUptime
                    let page=try autoreleasepool{try reader.page(n,settings:config)}
                    bytes+=page.reduce(0,{$0+$1.text.utf8.count});rows+=page.count
                    guard bytes<=9_500_000,rows<=150000 else{throw BookError.tooLarge}
                    pages.append(page)
                    elapsed+=ProcessInfo.processInfo.systemUptime-start
                    await self.update(id,n+1,reader.total,elapsed,reader.scans,reader.images,reader.empty,reader.omitted)
                }
                try await self.checkpoint(id)
                await self.packing(id)
                let values=try PaperFlow.convert(pages,config)
                pages.removeAll()
                let cover=try? Data(contentsOf:source.displayCover)
                let url=try EPubWriter.write(values,title:source.title,author:source.author,center:config.center,folder:folder,cover:cover)
                try Task.checkCancellation()
                if await self.finish(id,values,url){return}
            }catch{
                await self.fail(id,error)
            }
            try? FileManager.default.removeItem(at:folder)
        }
    }
    func save(_ library:Library){
        guard phase == .preview,let book,let file else{return}
        phase = .saving;status=""
        Task{
            do {
                result=try await library.addConverted(file,original:book)
                blocks=[];clean();phase = .done
            } catch {status=error.localizedDescription;phase = .preview}
        }
    }
}

struct PDFConverter:View {
    @ObservedObject var job:PDFJob
    let library:Library
    @AppStorage("paper") private var paper=Paper.paper
    @Environment(\.dismiss) private var dismiss
    @State private var section=0
    @State private var confirmCancel=false
    private var options:some View {
        Group {
            Section("Текст"){
                Picker("Распознавание",selection:$job.settings.ocr){
                    Text("Авто · только сканы").tag(0)
                    Text("Все страницы").tag(1)
                    Text("Только текст PDF").tag(2)
                }
                Toggle("Убирать номера страниц и колонтитулы",isOn:$job.settings.clean)
                Toggle("Убирать адреса сайтов",isOn:$job.settings.removeWeb)
                Toggle("Соединять переносы слов",isOn:$job.settings.hyphens)
                Toggle("Сохранять курсив и жирный шрифт",isOn:$job.settings.emphasis)
            }
            Section("Структура"){
                Toggle("Главы и подглавы",isOn:$job.settings.headings)
                if job.settings.headings {
                    Toggle("По центру",isOn:$job.settings.center)
                    Toggle("Нумеровать заголовки без номера",isOn:$job.settings.number)
                }
                Toggle("Сохранять книжные сноски",isOn:$job.settings.notes)
                Toggle("Крупные иллюстрации",isOn:$job.settings.pictures)
            }
            Section{
                Button("Начать преобразование"){section=0;job.start()}.font(.headline)
            } footer:{
                Text("Можно свернуть окно и продолжить чтение. Обработка идёт на iPad. На сканах и в сложных макетах проверьте порядок текста и сноски.")
            }
        }
    }
    private var progress:some View {
        Section{
            Text(job.headline).font(.headline)
            ProgressView(value:Double(job.count),total:Double(max(job.total,1)))
            if let s=job.seconds,job.phase == .reading {
                Text(s<60 ? "Примерно \(s) с до сборки EPUB":"Примерно \((s+59)/60) мин до сборки EPUB")
                    .font(.subheadline)
            }
            if job.phase != .packing {
                Button(job.phase == .paused ? "Продолжить":"Пауза"){job.pause()}
            }
            Button("Отменить преобразование",role:.destructive){confirmCancel=true}
        } footer:{
            Text("Распознано сканов · \(job.scans)   Иллюстраций · \(job.images)")
        }
    }
    private var review:some View {
        let chunks=max(1,(job.blocks.count+15)/16)
        let start=min(section*16,job.blocks.count)
        let end=min(start+16,job.blocks.count)
        let preview=Array(job.blocks[start..<end])
        return Group {
            Section{
                Text("Глав · \(job.blocks.filter{$0.level==1}.count)   Сносок · \(job.blocks.reduce(0,{$0+$1.notes.count}))   Рисунков · \(job.images)")
                    .font(.subheadline)
                if job.empty>0 {Text("Страниц без содержимого · \(job.empty). Если это сканы, попробуйте распознавание всех страниц.")}
                if job.omitted>0 {Text("Иллюстраций за пределами лимита · \(job.omitted). В оригинале они сохранятся.")}
                Button("Сохранить EPUB в библиотеку"){job.save(library)}.font(.headline)
                Button("Изменить параметры"){job.reset();section=0}
            }
            Section {
                HStack{
                    Button("Назад"){section=max(0,section-1)}.disabled(section==0)
                    Spacer()
                    Text("Фрагмент \(section+1) из \(chunks)").font(.caption).monospacedDigit()
                    Spacer()
                    Button("Далее"){section+=1}.disabled(section+1>=chunks)
                }.buttonStyle(.borderless)
                if chunks>1 {
                    Slider(value:Binding(get:{Double(section)},set:{section=Int($0)}),in:0...Double(chunks-1),step:1)
                        .accessibilityLabel("Фрагмент предварительного просмотра")
                }
                ForEach(preview.indices,id:\.self){i in
                    let block=preview[i]
                    VStack(alignment:.leading,spacing:6){
                        Text(block.plain)
                            .font(.system(block.level==1 ? .title2:.body,design:.serif))
                            .fontWeight(block.level>0 ? .bold:.regular)
                            .frame(maxWidth:.infinity,alignment:block.level>0 && job.settings.center ? .center:.leading)
                        ForEach(block.notes.keys.sorted(),id:\.self){key in
                            Text(block.notes[key] ?? "").font(.footnote).foregroundStyle(.secondary)
                        }
                    }.textSelection(.enabled)
                }
            } header:{Text("Предварительный просмотр текста")}
        }
    }
    var body:some View {
        NavigationStack {
            Form{
                Section{
                    Text(job.book?.title ?? "").font(.system(.title3,design:.serif))
                    Text("PDF и все его пометки останутся на полке. У EPUB будет свой прогресс.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !job.status.isEmpty {Text(job.status).font(.callout)}
                switch job.phase {
                case .options:options
                case .reading,.paused,.packing:progress
                case .preview:review
                case .saving:ProgressView("Проверка и сохранение EPUB…")
                case .failed:Button("Вернуться к параметрам"){job.reset()}
                case .done:
                    Section {
                        Label("EPUB добавлен в библиотеку",systemImage:"checkmark.circle")
                        if let result=job.result {ShareLink(item:result.shareURL){Label("Сохранить в «Файлы» или отправить",systemImage:"square.and.arrow.up")}}
                        Button("Готово"){dismiss();job.reset();job.book=nil}
                    }
                }
            }
            .navigationTitle("PDF → EPUB").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){
                Button(job.phase == .options || job.phase == .done ? "Закрыть":"Свернуть"){dismiss()}
            }}
            .confirmationDialog("Остановить обработку? Исходный PDF сохранится.",isPresented:$confirmCancel){
                Button("Остановить",role:.destructive){job.reset()}
                Button("Продолжить обработку",role:.cancel){}
            }
        }.printed(on:paper)
    }
}
