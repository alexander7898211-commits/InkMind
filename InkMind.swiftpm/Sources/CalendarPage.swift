import SwiftUI
import PencilKit

private struct DayEntry: Identifiable, Codable {
    var id = UUID()
    var text = ""
    var task = false
    var done = false
    var color = Pigment.indigo
    var drawing: UUID?
}

private struct DayData: Codable {
    var entries = [String:[DayEntry]]()
    var pins = [String:Pigment]()
}

@MainActor private final class Daybook: ObservableObject {
    @Published private(set) var data = DayData()
    @Published var error: String?
    private let folder = URL.applicationSupportDirectory.appendingPathComponent("InkMind/Calendar")
    private var file: URL { folder.appendingPathComponent("calendar.json") }
    private var writable = true
    init() {
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            if FileManager.default.fileExists(atPath:file.path) {
                data = try JSONDecoder().decode(DayData.self, from:Data(contentsOf:file))
            }
        } catch { writable = false; self.error = "Не удалось открыть календарь. Файл сохранён." }
    }

    private func persist(_ list: DayData) -> Bool {
        guard writable else { error = "Календарь недоступен для записи."; return false }
        do {
            try JSONEncoder().encode(list).write(to:file,options:[.atomic,.completeFileProtection])
            data = list
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func pin(_ color: Pigment?, _ day: String) {
        var next = data
        next.pins[day] = color
        _ = persist(next)
    }
    func drawingURL(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".drawing") }
    func drawing(_ item: DayEntry) -> Data? {
        guard let id = item.drawing else { return nil }
        return try? Data(contentsOf: drawingURL(id))
    }
    func save(_ item: DayEntry, day: String, remove: Bool = false, drawing: Data? = nil) {
        guard writable else { return }
        var copy = item, next = data
        if let drawing {
            let id = UUID()
            do { try drawing.write(to:drawingURL(id),options:[.atomic,.completeFileProtection]) }
            catch { self.error = error.localizedDescription; return }
            copy.drawing = id
        }
        var list = next.entries[day] ?? []
        if let i = list.firstIndex(where:{ $0.id == item.id }) {
            if remove { list.remove(at:i) } else { list[i] = copy }
        } else if !remove { list.append(copy) }
        next.entries[day] = list.isEmpty ? nil : list
        if persist(next) {
            if let id = item.drawing, remove || drawing != nil { try? FileManager.default.removeItem(at:drawingURL(id)) }
        } else if drawing != nil, let id = copy.drawing { try? FileManager.default.removeItem(at:drawingURL(id)) }
    }
}

struct CalendarPage: View {
    let books: [Book]
    let records: [UUID:ReadingRecord]
    @StateObject private var journal = Daybook()
    @ObservedObject private var activity = ReadingActivity.shared
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @State private var date = Date()
    @State private var editing: DayEntry?
    @State private var drawing: DayEntry?
    @State private var deleting: DayEntry?
    private var key: String { ReadingDates.key(date) }
    private var calendar: Calendar { Calendar(identifier:.gregorian) }
    private var first: Date { calendar.dateInterval(of:.month,for:date)?.start ?? date }
    private var days: Int { calendar.range(of:.day,in:.month,for:date)?.count ?? 30 }
    private var leading: Int { (calendar.component(.weekday,from:first) + 5) % 7 }
    private var entries: [DayEntry] { journal.data.entries[key] ?? [] }
    private var active: [Book] { books.filter { (records[$0.id]?.byDay[key] ?? 0) > 0 } }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    if geo.size.width > 930 {
                        HStack(alignment:.top,spacing:27) {
                            month.frame(width:geo.size.width * 0.50)
                            agenda
                        }.padding(24)
                    } else {
                        VStack(alignment:.leading,spacing:22) { month; Hairline(); agenda }.padding(22)
                    }
                }
            }.background(PaperStock(paper:paper).ignoresSafeArea())
                .navigationTitle("Календарь")
                .toolbar { Button("Сегодня") { date = Date() } }
        }.printed(on:paper,shade:shade)
            .sheet(item:$editing) { item in
                EntryEditor(item:item, date:date) { journal.save($0,day:key) }
            }
            .sheet(item:$drawing) { item in
                StickerEditor(mark:nil, initial:journal.drawing(item), title:"Рисунок дня") { data in
                    journal.save(item,day:key,drawing:data)
                } remove: {}
            }
            .confirmationDialog("Удалить запись?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),
                                titleVisibility:.visible, presenting:deleting) { item in
                Button("Удалить",role:.destructive) { journal.save(item,day:key,remove:true) }
                Button("Отмена",role:.cancel) {}
            }
    }

    private var month: some View {
        VStack(spacing:12) {
            HStack {
                Button { shift(-1) } label: { Image(systemName:"chevron.left").frame(width:42,height:42) }
                Spacer()
                Text(date,format:.dateTime.month(.wide).year()).font(.system(.title2,design:.serif))
                Spacer()
                Button { shift(1) } label: { Image(systemName:"chevron.right").frame(width:42,height:42) }
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:7),spacing:5) {
                ForEach(["Пн","Вт","Ср","Чт","Пт","Сб","Вс"],id:\.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                ForEach(0..<(leading + days),id:\.self) { n in
                    if n < leading { Color.clear.frame(height:50) }
                    else if let day = calendar.date(byAdding:.day,value:n-leading,to:first) { dayButton(day) }
                }
            }
            HStack(spacing:14) {
                Label("Вход",systemImage:"seal.fill")
                Label("Чтение",systemImage:"book")
                Label("Запись",systemImage:"note.text")
                Label("Рисунок",systemImage:"paintbrush")
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private func shift(_ delta: Int) { date = calendar.date(byAdding:.month,value:delta,to:first) ?? date }
    private func dayButton(_ day: Date) -> some View {
        let k = ReadingDates.key(day)
        let selected = k == key
        let notes = journal.data.entries[k] ?? []
        let flag = journal.data.pins[k]
        let info = activity.life.days[k] ?? DayReading()
        return Button { date = day } label: {
            VStack(spacing:4) {
                Text("\(calendar.component(.day,from:day))").font(.system(.title3,design:.serif,weight:selected ? .bold : .regular))
                HStack(spacing:3) {
                    if info.visited { Image(systemName:"seal.fill") }
                    if info.read { Image(systemName:"book") }
                    if notes.contains(where: { $0.drawing == nil }) { Image(systemName:"note.text") }
                    if notes.contains(where: { $0.drawing != nil }) { Image(systemName:"paintbrush") }
                }.font(.system(size:10)).frame(height:10)
            }.frame(maxWidth:.infinity).frame(height:52)
                .foregroundStyle(selected ? paper.color : paper.print)
                .background(selected ? paper.print : paper.print.opacity(0.038),in:RoundedRectangle(cornerRadius:7))
                .overlay(RoundedRectangle(cornerRadius:7).stroke(calendar.isDateInToday(day) ? paper.print : Color.clear))
                .overlay(alignment:.topTrailing) {
                    if let flag {
                        Circle().fill(Color(uiColor:flag.color(paper == .night))).frame(width:10,height:10)
                            .overlay(Circle().stroke(paper.color,lineWidth:1)).padding(4)
                    }
                }
        }.buttonStyle(.plain)
    }

    private var agenda: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(date,format:.dateTime.day().month(.wide).weekday(.wide)).font(.system(.title2,design:.serif))
                Spacer()
                Menu {
                    ForEach(Pigment.allCases,id:\.self) { color in
                        Button(color.rawValue) { journal.pin(color,key) }
                    }
                    Button("Снять метку") { journal.pin(nil,key) }
                } label: {
                    Image(systemName:journal.data.pins[key] == nil ? "flag" : "flag.fill")
                        .foregroundStyle(Color(uiColor:(journal.data.pins[key] ?? .graphite).color(paper == .night)))
                        .frame(width:42,height:42)
                }.accessibilityLabel("Цветная метка дня")
            }
            if let day = activity.life.days[key], day.visited {
                VStack(alignment:.leading,spacing:8) {
                    Label("Вы открывали InkMind",systemImage:"seal.fill")
                        .foregroundStyle(InkColor.seal.display(paper)).font(.subheadline)
                    HStack(spacing:15) {
                        Text(ReadingDates.duration(day.seconds))
                        Text("\(day.pages) стр.")
                        Text("\(day.words) сл.")
                    }.monospacedDigit().font(.system(.title3,design:.serif))
                    ForEach(activity.life.badges(date).filter { activity.life.earned[$0.id] == key }) { badge in
                        Label(badge.title,systemImage:badge.icon).font(.subheadline)
                    }
                }
            }
            HStack(spacing:16) {
                Button { editing = DayEntry() } label: { Label("Запись",systemImage:"plus") }
                Button { editing = DayEntry(task:true) } label: { Label("Задача",systemImage:"checkmark.square") }
                Button { drawing = DayEntry(text:"Рисунок") } label: { Label("Рисунок",systemImage:"paintbrush") }
            }.buttonStyle(.bordered).font(.subheadline)
            if let error = journal.error { Text(error) }
            ForEach(entries) { item in
                HStack(alignment:.top,spacing:14) {
                    if item.task {
                        Button {
                            var copy = item; copy.done.toggle(); journal.save(copy,day:key)
                        } label: { Image(systemName:item.done ? "checkmark.square.fill" : "square").font(.title2) }
                    } else { Circle().fill(Color(uiColor:item.color.color(paper == .night))).frame(width:9,height:9).padding(.top,7) }
                    Button {
                        if item.drawing == nil { editing = item } else { drawing = item }
                    } label: {
                        if let id = item.drawing { SketchImage(url:journal.drawingURL(id)).frame(height:135) }
                        else {
                            Text(item.text).font(.system(.body,design:.serif)).strikethrough(item.done)
                                .multilineTextAlignment(.leading).lineSpacing(4)
                        }
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { deleting = item } label: { Image(systemName:"trash").foregroundStyle(.secondary) }
                }
                Hairline()
            }
            if entries.isEmpty { Text("На этот день записей нет.").font(.subheadline).foregroundStyle(.secondary) }
            if !active.isEmpty {
                Text("Чтение за день").font(.system(.headline,design:.serif))
                ForEach(active) { book in
                    HStack { Text(book.title); Spacer(); Text(ReadingDates.duration(records[book.id]?.byDay[key] ?? 0)).monospacedDigit() }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private struct EntryEditor: View {
    @State var item: DayEntry
    let date: Date
    let save: (DayEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    var body: some View {
        VStack(spacing:16) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Text(date,format:.dateTime.day().month(.wide))
                Spacer()
                Button("Сохранить") { save(item); dismiss() }.bold()
                    .disabled(item.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            Toggle("Задача с галочкой",isOn:$item.task)
            Picker("Цвет",selection:$item.color) {
                ForEach(Pigment.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            TextEditor(text:$item.text).scrollContentBackground(.hidden).font(.system(.title3,design:.serif))
                .background(paper.print.opacity(0.035)).accessibilityLabel("Запись на день")
        }.padding(24).printed(on:paper)
    }
}
