import SwiftUI

struct LibraryMenu: View {
    @ObservedObject var library: Library
    @AppStorage("paper") private var paper = Paper.paper
    @Environment(\.scenePhase) private var phase
    private var eink:Bool { InkMode.active }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var anchor = UIView()
    @State private var curtain: UIImage?
    @State private var started = Date()
    @State private var switching=false
    @State private var selected = 0
    @State private var records = [UUID: ReadingRecord]()
    @AppStorage("shade") private var shade = 0.0
    private let tabs = [("Библиотека","books.vertical"), ("Календарь","calendar"),
                        ("Блокнот","book.closed"), ("Словарь","text.book.closed"),
                        ("Связи","link"), ("Кабинет","pin"), ("Статистика","chart.bar"),
                        ("Игры","gamecontroller"), ("Параметры","slider.horizontal.3")]

    private func tab(_ i:Int) -> some View {
        Button {
            guard !switching, selected != i else {return}
            if !eink || reduced {selected=i}
            else {
                switching=true
                Task { @MainActor in
                    try? await Task.sleep(for:.milliseconds(110))
                    selected=i
                    switching=false
                }
            }
        } label: {
            VStack(spacing:6) {
                InkGlyph(tabs[i].1).font(.system(size:21,weight:.medium))
                    .symbolVariant(i == selected ? .fill : .none)
                Text(tabs[i].0).font(.system(size:11,weight:.medium))
                    .lineLimit(1).minimumScaleFactor(0.73)
            }.frame(width:74, height:60)
                .foregroundStyle(i == selected ? paper.color : paper.print)
                .background(i == selected ? paper.print : .clear,in:RoundedRectangle(cornerRadius:eink ? 0 : 12))
        }.buttonStyle(.plain)
            .accessibilityAddTraits(i == selected ? .isSelected : [])
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical,showsIndicators:false) {
                VStack(spacing: 6) {
                    ForEach(tabs.indices, id:\.self) { i in tab(i) }
                }.padding(.vertical,12).frame(width:88)
            }
            Hairline().frame(width:50)
            Button { changeMode() } label: {
                VStack(spacing:5) {
                    Image(systemName:"circle.lefthalf.filled").font(.system(size:21))
                    Text("E-ink").font(.system(size:11,weight:.semibold))
                }.frame(width:74,height:54)
                    .foregroundStyle(eink ? paper.color : paper.print)
                    .background(eink ? paper.print : paper.print.opacity(0.06),
                                in:RoundedRectangle(cornerRadius:eink ? 0:12))
            }.buttonStyle(.plain)
                .accessibilityLabel(eink ? "Выключить E-ink":"Включить E-ink")
                .accessibilityAddTraits(eink ? .isSelected : [])
                .padding(.top,10).padding(.bottom,10)
        }
        .frame(width:88)
        .printed(on:paper,shade:shade)
        // Keep the paper continuous. A dedicated one-point column between the
        // panels exposed the window through its padding and behind the clock.
        .overlay(alignment:.trailing) {
            GeometryReader { proxy in
                let edge = MenuEdge(origin:proxy.frame(in:.global).minY,
                                    inset:proxy.safeAreaInsets.top)
                Rectangle()
                    .fill(eink ? Color.black : (paper == .night ? Color(red:0.66,green:0.63,blue:0.56)
                                                               : Color(red:0.39,green:0.36,blue:0.31)))
                    .padding(.top,edge.start)
                    .padding(.bottom,12)
            }
            .frame(width:1)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func changeMode() {
        guard !switching, phase == .active else { return }
        let oldFrame = reduced ? nil : ModeAnchor.capture(anchor)
        var transaction = Transaction(animation:nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let oldFrame {
                curtain = oldFrame
                started = Date()
                switching = true
            }
            InkMode.change()
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.zIndex(1)
            ZStack {
                // Keep the shelf and its file-open handler alive on every tab.
                Shelf(library:library).opacity(selected == 0 ? 1 : 0)
                    .allowsHitTesting(selected == 0).accessibilityHidden(selected != 0)
                switch selected {
                case 1: CalendarPage(books:library.books, records:records)
                case 2: PadLibrary()
                case 3: DictionaryView(embedded:true)
                case 4: ConnectionsPage(library:library)
                case 5: Cabinet(library:library).id(eink)
                case 6: StatisticsPage(books:library.books, records:records)
                case 7: GamesPage()
                case 8: PreferencesPage(library:library)
                default: EmptyView()
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .background(paper.color.ignoresSafeArea())
        // One surface behind the entire system bar, including where the
        // navigation bar and the sidebar would otherwise use different tints.
        .overlay {
            GeometryReader { proxy in
                let edge = MenuEdge(origin:proxy.frame(in:.global).minY,
                                    inset:proxy.safeAreaInsets.top)
                if edge.barHeight > 0 {
                    PaperStock(paper:paper)
                        .modifier(InkScreen(ordinaryShade:shade))
                        .frame(width:proxy.size.width,height:edge.barHeight)
                        .clipped().offset(y:edge.barOffset)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .background(LockInstaller())
        .background(ModeAnchor(view:anchor).allowsHitTesting(false))
        .allowsHitTesting(!switching)
        .onReceive(NotificationCenter.default.publisher(for:InkMode.toggle)) { _ in changeMode() }
        .overlay {
            if let curtain { PixelCurtain(image:curtain,start:started) }
        }
        .task(id:started) {
            guard switching else { return }
            do { try await Task.sleep(for:.milliseconds(940)) } catch { return }
            curtain=nil
            switching=false
        }
        .overlay(alignment:.top) { BadgeToast(paper:paper) }
        .onChange(of:phase,initial:true) { _, state in
            if state == .active { ReadingActivity.shared.visit() } else { curtain=nil;switching=false;ReadingActivity.shared.flush() }
        }
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) { _ in
            if phase == .active { ReadingActivity.shared.visit() }
        }
        .onOpenURL { if $0.isFileURL { selected = 0 } }
        .tint(paper.print).preferredColorScheme(paper.scheme)
        .task { await Vocabulary.shared.importHistory(library.books) }
        .task(id:selected) {
            guard selected == 1 || selected == 6 else { return }
            let books = library.books
            let snapshot = await Task.detached(priority:.utility) { () -> [UUID:ReadingRecord] in
                var entries = [UUID:ReadingRecord]()
                for book in books { entries[book.id] = book.record() }
                return entries
            }.value
            if !Task.isCancelled { records = snapshot }
        }
    }
}

struct BookDetails: View {
    @State var book: Book
    let save: (Book) -> Void
    @AppStorage("paper") private var paper = Paper.paper
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:22) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Button("Сохранить") {
                    book.genre = book.genre?.trimmingCharacters(in:.whitespacesAndNewlines)
                    book.author = book.author.trimmingCharacters(in:.whitespacesAndNewlines)
                    book.tags = book.tags?.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    save(book)
                    dismiss()
                }.bold()
            }
            Text(book.title).font(.system(.title2,design:.serif))
            Hairline()
            TextField("Автор",text:$book.author).textFieldStyle(.roundedBorder)
            TextField("Жанр",text:Binding(get:{ book.genre ?? "" },set:{ book.genre = $0 })).textFieldStyle(.roundedBorder)
            TextField("Папка",text:Binding(get:{ book.collection ?? "" },set:{ book.collection = $0.isEmpty ? nil : $0 })).textFieldStyle(.roundedBorder)
            TextField("Метки через запятую",text:Binding(get:{ (book.tags ?? []).joined(separator:",") },set:{ book.tags = $0.components(separatedBy:",") })).textFieldStyle(.roundedBorder)
            Toggle("Избранное",isOn:Binding(get:{ book.favorite == true },set:{ book.favorite = $0 }))
            Text("Эти сведения используются в статистике. Файл книги останется прежним.").foregroundStyle(.secondary)
            Spacer()
        }.padding(26).printed(on:paper).presentationDetents([.large])
    }
}

struct StatisticsPage: View {
    let books: [Book]
    let records: [UUID:ReadingRecord]
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @ObservedObject private var activity = ReadingActivity.shared
    @State private var week = 0
    @State private var focusedDay:Date?
    @State private var metric=0
    @AppStorage("dailyTarget") private var target=20
    private var summary: DayReading { activity.life.total }
    private var total: Double { summary.seconds }
    private var activeBooks: [Book] {
        books.filter { (records[$0.id]?.seconds ?? 0) > 0 }
            .sorted { (records[$0.id]?.seconds ?? 0) > (records[$1.id]?.seconds ?? 0) }
    }
    private var days: [Date] {
        let calendar = Calendar.current
        let now = calendar.startOfDay(for:Date())
        return (0...6).compactMap { calendar.date(byAdding:.day,value:$0 - 6 - week * 7,to:now) }
    }
    private func duration(_ date: Date) -> Double {
        activity.life.days[ReadingDates.key(date)]?.seconds ?? 0
    }
    private func favorite(_ key: (Book) -> String) -> (String,Double)? {
        var times = [String:Double]()
        var names = [String:String]()
        for book in activeBooks {
            let name = key(book).trimmingCharacters(in:.whitespacesAndNewlines)
            guard !name.isEmpty, name != "Рассказ для знакомства с InkMind" else { continue }
            names[name.lowercased()] = name
            times[name.lowercased(),default:0] += records[book.id]?.seconds ?? 0
        }
        guard let pair = times.max(by:{ $0.value < $1.value }) else { return nil }
        return (names[pair.key] ?? pair.key,pair.value)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:24) {
                    HStack(alignment:.lastTextBaseline) {
                        VStack(alignment:.leading,spacing:6) {
                            Text("Время чтения").foregroundStyle(.secondary)
                            Text(ReadingDates.duration(total)).font(.system(size:42,weight:.medium,design:.serif))
                        }
                        Spacer()
                        VStack(alignment:.trailing,spacing:4) {
                            Text("За сегодня").foregroundStyle(.secondary)
                            Text(ReadingDates.duration(duration(Date()))).font(.system(.title2,design:.serif))
                        }
                    }
                    Hairline()
                    if let warning = activity.warning { Text(warning) }
                    HStack(alignment:.top,spacing:12) {
                        figure("Средняя сессия",summary.sessions == 0 ? "—" : ReadingDates.duration(total / Double(summary.sessions)))
                        figure("Сессий","\(summary.sessions)")
                        figure("Страниц","\(summary.pages)")
                        figure("Слов","\(summary.words.formatted())")
                    }
                    goal
                    weekly.padding(18).background(paper.print.opacity(0.046),in:RoundedRectangle(cornerRadius:13))
                    Hairline()
                    HStack(alignment:.top,spacing:20) {
                        highlight("Любимый автор", "person", favorite { $0.author })
                        highlight("Любимый жанр", "books.vertical", favorite { $0.genre ?? "" })
                    }
                    Hairline()
                    Text("Больше всего времени").font(.system(.title2,design:.serif))
                    if activeBooks.isEmpty {
                        Text("Откройте книгу и начните читать. Первые результаты появятся здесь после выхода из книги.")
                    }
                    ForEach(activeBooks.prefix(8)) { book in
                        VStack(alignment:.leading,spacing:8) {
                            HStack {
                                Text(book.title).font(.system(.headline,design:.serif))
                                Spacer()
                                Text(ReadingDates.duration(records[book.id]?.seconds ?? 0)).monospacedDigit()
                            }
                            ProgressView(value:(records[book.id]?.seconds ?? 0)/max(total,1)).tint(InkColor.seal.display(paper))
                        }
                    }
                    BadgeCollection(life:activity.life,paper:paper)
                    Hairline()
                    UsagePanel()
                    Text("Автор и жанр определяются по времени чтения. Удерживайте обложку в библиотеке, чтобы указать недостающие данные. Учёт начался с версии 0.3.0.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(30).frame(maxWidth:870)
            }.background(PaperStock(paper:paper).ignoresSafeArea()).navigationTitle("Статистика")
        }.printed(on:paper,shade:shade)
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.title2,design:.serif)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func highlight(_ title: String, _ symbol: String, _ item: (String,Double)?) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Label(title,systemImage:symbol).font(.footnote).foregroundStyle(.secondary)
            Text(item?.0 ?? "Пока нет данных").font(.system(.title2,design:.serif))
            if let item { Text(ReadingDates.duration(item.1)).font(.footnote.monospacedDigit()) }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var goal:some View {
        let today=duration(Date())
        let ratio=min(1,today/(Double(target)*60))
        let daysRead=activity.life.days.values.filter(\.read).count
        let peak=activity.life.days.values.map(\.pages).max() ?? 0
        return VStack(spacing:18) {
            HStack(spacing:20) {
                ZStack {
                    Circle().stroke(paper.print.opacity(0.13),lineWidth:7)
                    Circle().trim(from:0,to:ratio).stroke(InkColor.seal.display(paper),style:StrokeStyle(lineWidth:7,lineCap:.round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(ratio*100)) %").font(.headline.monospacedDigit())
                }.frame(width:82,height:82)
                VStack(alignment:.leading,spacing:9) {
                    Stepper("Цель · \(target) мин в день",value:$target,in:5...180,step:5).font(.system(.title3,design:.serif))
                    Text(ratio==1 ? "Сегодня цель достигнута" : "До цели ещё \(Int(ceil(Double(target)-today/60))) мин").font(.subheadline)
                }
            }
            HStack {
                figure("Дней чтения",String(daysRead))
                figure("Дней подряд",String(activity.life.streak(Date())))
                figure("Рекорд за день","\(peak) стр.")
                figure("Книг в работе",String(activeBooks.filter{$0.position<Double($0.count)*0.99}.count))
            }
        }.padding(19).overlay(RoundedRectangle(cornerRadius:13).stroke(paper.print.opacity(0.22)))
    }
    private func amount(_ date:Date)->Double {
        let value=activity.life.days[ReadingDates.key(date)] ?? DayReading()
        return metric==0 ? value.seconds : Double(metric==1 ? value.pages : value.words)
    }
    private func amountText(_ value:Double)->String {
        value==0 ? "—" : (metric==0 ? ReadingDates.duration(value) : Int(value).formatted())
    }
    private var weekly: some View {
        let high = max(1, days.map(amount).max() ?? 1)
        let day = focusedDay ?? days.last ?? Date()
        let current=activity.life.days[ReadingDates.key(day)] ?? DayReading()
        return VStack(spacing:16) {
            HStack {
                Button { week += 1;focusedDay=nil } label: { InkGlyph("chevron.left").frame(width:40,height:40) }
                Spacer()
                Text(week == 0 ? "Последние 7 дней" : "За неделю").font(.system(.title3,design:.serif))
                Spacer()
                Button { week = max(0,week - 1);focusedDay=nil } label: { InkGlyph("chevron.right").frame(width:40,height:40) }
                    .disabled(week == 0)
            }
            Picker("Показатель",selection:$metric) {
                Text("Время").tag(0);Text("Страницы").tag(1);Text("Слова").tag(2)
            }.pickerStyle(.segmented)
            HStack(alignment:.bottom, spacing:6) {
                ForEach(days,id:\.self) { date in
                    let value = amount(date)
                    let selected = Calendar.current.isDate(day,inSameDayAs:date)
                    Button {focusedDay=date} label:{
                        VStack(spacing:7) {
                            Text(amountText(value)).font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.62)
                            RoundedRectangle(cornerRadius:4)
                                .fill(selected ? InkColor.seal.display(paper) : paper.print.opacity(value == 0 ? 0.16 : 0.44))
                                .frame(width:26,height:max(2,118*value/high))
                            Text(date,format:.dateTime.day().month(.abbreviated)).font(.caption)
                        }.frame(maxWidth:.infinity,minHeight:165,alignment:.bottom)
                            .background(paper.print.opacity(selected ? 0.06:0),in:RoundedRectangle(cornerRadius:6)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Hairline()
            HStack {
                Text(day,format:.dateTime.day().month(.wide)).bold()
                Spacer()
                Text(ReadingDates.duration(current.seconds))
                Text("·  \(current.pages) стр.  ·  \(current.words) сл.  ·  \(current.sessions) сесс.")
            }.font(.subheadline.monospacedDigit())
        }
    }
}

extension InkColor {
    func display(_ paper: Paper) -> Color { Color(uiColor:printed(on:paper)) }
}
