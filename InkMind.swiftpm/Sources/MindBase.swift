import SwiftUI
import UniformTypeIdentifiers
import QuickLookThumbnailing

private struct MindThumbnail: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        GeometryReader { geo in
            if let image {
                Image(uiImage:image).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).clipped()
            } else { Image(systemName:"paperclip").frame(maxWidth:.infinity,maxHeight:.infinity).background(.primary.opacity(0.06)) }
        }.frame(height:126).clipShape(RoundedRectangle(cornerRadius:10))
            .task(id:url) {
                let request = QLThumbnailGenerator.Request(fileAt:url,size:CGSize(width:400,height:280),scale:1,representationTypes:.thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request).uiImage
            }
    }
}

struct MindBase: View {
    @ObservedObject var store: MindStore
    let items: [MindNote]
    let tasks: Bool
    @Binding var mode: Int
    let open: (MindNote) -> Void
    let locate: (UUID) -> Void
    @State private var scope = 0
    @State private var order = 0
    @State private var date = Date()
    @State private var erase: MindNote?
    @State private var taskMode = 0
    @State private var orderField = ""
    @AppStorage("paper") private var paper = Paper.paper
    private var scopes: [String] { tasks ? ["Все","Сегодня","Просрочено","Важные","Готово"] : ["Все","Входящие","Избранное","Без связей","Вложения","Шаблоны","Корзина"] }
    private var modes: [String] { tasks ? ["Этапы","Список","Календарь"] : ["Карточки","Список","Таблица","Галерея","Календарь"] }
    private var viewMode: Int { tasks ? taskMode : mode }
    private var fields: [String] { Set(items.flatMap { $0.fields.keys }).sorted() }
    private var listing: [MindNote] {
        let calendar = Calendar.current
        var output: [MindNote]
        if tasks {
            output = items.filter { note in
                guard note.isTask else { return false }
                switch scope {
                case 1:return note.due.map { calendar.isDateInToday($0) } ?? false
                case 2:return note.status != 2 && (note.due ?? Date.distantFuture) < Date()
                case 3:return note.priority > 0
                case 4:return note.status == 2
                default:return true
                }
            }
        } else {
            switch scope {
            case 1: output = items.filter(\.inbox)
            case 2: output = items.filter(\.favorite)
            case 3: output = items.filter { store.index.degree($0.id) == 0 }
            case 4: output = items.filter { !$0.files.isEmpty }
            case 5: output = store.space.notes.filter { $0.template && !$0.deleted }
            case 6: output = store.space.notes.filter(\.deleted)
            default: output = items
            }
            if mode == 3 { output = output.filter { !$0.files.isEmpty } }
        }
        return output.sorted { a,b in
            if !orderField.isEmpty { return (a.fields[orderField] ?? "").localizedStandardCompare(b.fields[orderField] ?? "") == .orderedAscending }
            switch order {
            case 1: return a.display.localizedStandardCompare(b.display) == .orderedAscending
            case 2: return store.index.degree(a.id) > store.index.degree(b.id)
            case 3: return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
            case 4: return a.priority > b.priority
            default: return a.modified > b.modified
            }
        }
    }

    private func commands(_ item: MindNote) -> some View {
        Menu {
            if item.deleted {
                Button("Восстановить") { var n = item; n.deleted = false; store.put(n) }
                Button("Удалить навсегда",role:.destructive) { erase = item }
            } else {
                if item.template { Button("Создать по шаблону") { open(item.duplicate()) } }
                else { Button("На карте",systemImage:"scope") { locate(item.id) } }
                Button(item.inbox ? "Разобрано" : "Во входящие") { var n = item; n.inbox.toggle(); store.put(n) }
                Button(item.favorite ? "Из избранного" : "В избранное") { var n = item; n.favorite.toggle(); store.put(n) }
                Button("Подзадача",systemImage:"plus") { open(MindNote(kind:"Задача",parent:item.id)) }
                Button("В корзину",role:.destructive) { var n = item; n.deleted = true; store.put(n) }
            }
        } label: { Image(systemName:"ellipsis").frame(width:32,height:32) }
    }
    private func card(_ n: MindNote, small: Bool) -> some View {
        let k = store.space.kind(n.kind)
        let children = items.filter { $0.parent == n.id && $0.isTask }
        let done = children.filter { $0.status == 2 }.count
        return VStack(alignment:.leading,spacing:9) {
            HStack(spacing:6) {
                Image(systemName:k.symbol)
                Text(n.kind).font(.caption)
                if n.favorite { Image(systemName:"star.fill").font(.caption2) }
                Spacer()
                if n.isTask && !n.deleted { Button { store.setStatus(n,to:n.status == 2 ? 0 : 2) } label: { Image(systemName:n.status == 2 ? "checkmark.circle.fill":"circle") } }
                commands(n)
            }
            Button {
                if !n.deleted { open(n) }
            } label: {
                VStack(alignment:.leading,spacing:7) {
                    if !small,let asset = n.files.first { MindThumbnail(url:store.file(asset)) }
                    Text(n.display).font(.system(.title3,design:.serif,weight:.medium)).lineLimit(2).strikethrough(n.isTask && n.status == 2)
                    if !small && n.text != n.display { Text(n.text).font(.subheadline).lineLimit(3).foregroundStyle(.secondary) }
                    if let id = n.parent,let parent = store.index.nodes[id] { Label(parent.display,systemImage:"arrow.turn.up.left").font(.caption).lineLimit(1) }
                    if !children.isEmpty { ProgressView(value:Double(done),total:Double(children.count)) { Text("Выполнено \(done) из \(children.count)").font(.caption) } }
                    HStack {
                        if let date = n.due {
                            Text(date.formatted(date:.abbreviated,time:.shortened)).font(.caption2)
                                .foregroundStyle(date < Date() && n.status != 2 && !InkMode.active ? .red : paper.print)
                        } else { Text(n.modified,style:.date).font(.caption2) }
                        Spacer()
                        if n.priority > 0 { Text(n.priority == 1 ? "!" : "!!").font(.headline) }
                        Label("\(store.index.degree(n.id))",systemImage:"link").font(.caption2)
                    }.opacity(0.73)
                    if let tags = store.index.tags[n.id], !tags.isEmpty { Text(tags.joined(separator:" ")).font(.caption).lineLimit(1) }
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(14).background(MindPalette.swatch(k.tint).opacity(InkMode.active ? 0.045 : 0.14),in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(paper.print.opacity(0.15)))
    }
    private func kanban(_ list: [MindNote]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment:.top,spacing:14) {
                ForEach(0..<3,id:\.self) { i in
                    let group = list.filter { $0.status == i }
                    VStack(alignment:.leading) {
                        HStack {
                            Text(MindNote.stages[i]).font(.headline)
                            Text("\(group.count)").foregroundStyle(.secondary)
                            Spacer()
                            Button { open(MindNote(kind:"Задача",status:i)) } label: { Image(systemName:"plus") }
                        }.padding(.vertical,8)
                        ScrollView {
                            LazyVStack {
                                ForEach(group) { n in
                                    card(n,small:true).draggable(n.id.uuidString)
                                }
                            }
                        }
                    }.frame(width:246).padding(10).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:14))
                        .dropDestination(for:String.self) { ids,_ in
                            for raw in ids {
                                if let n = list.first(where:{$0.id.uuidString == raw}), n.status != i { store.setStatus(n,to:i) }
                            }
                            return true
                        }
                }
            }.padding(.horizontal,18)
        }
    }
    private func table(_ list: [MindNote]) -> some View {
        ScrollView([.vertical,.horizontal]) {
            LazyVStack(alignment:.leading,spacing:0) {
                HStack {
                    Text("Название").frame(width:260,alignment:.leading)
                    ForEach(["Тип","Обновлено","Связей"] + fields,id:\.self) { Text($0).frame(width:135,alignment:.leading) }
                }.font(.caption.bold()).padding(.vertical,13)
                ForEach(list) { n in
                    Divider()
                    HStack {
                        HStack { Button(n.display) { if !n.deleted { open(n) } }.lineLimit(1); Spacer(); commands(n) }.frame(width:260)
                        Text(n.kind).frame(width:135,alignment:.leading)
                        Text(n.modified,style:.date).frame(width:135,alignment:.leading)
                        Text("\(store.index.degree(n.id))").frame(width:135,alignment:.leading)
                        ForEach(fields,id:\.self) { field in Text(n.fields[field] ?? "—").frame(width:135,alignment:.leading).lineLimit(1) }
                    }.padding(.vertical,6)
                }
            }.padding(.horizontal,18)
        }
    }
    @ViewBuilder private func bodyList(_ list: [MindNote]) -> some View {
        if tasks && taskMode == 0 { kanban(list) }
        else if !tasks && mode == 2 { table(list) }
        else {
            let dated = (tasks && taskMode == 2) || (!tasks && mode == 4)
            let shown = dated ? list.filter { Calendar.current.isDate($0.due ?? $0.created,inSameDayAs:date) } : list
            ScrollView {
                if dated { DatePicker("Дата",selection:$date,displayedComponents:.date).datePickerStyle(.graphical).frame(maxWidth:510) }
                if shown.isEmpty { Text("Здесь пока нет записей").foregroundStyle(.secondary).padding(44) }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:viewMode == 1 ? 600 : 214),spacing:14,alignment:.top)],spacing:14) {
                    ForEach(shown) { item in card(item,small:viewMode == 1) }
                }.padding(18)
            }
        }
    }
    var body: some View {
        let list = listing
        VStack(spacing:10) {
            HStack {
                Menu {
                    ForEach(scopes.indices,id:\.self) { i in Button(scopes[i]) { scope = i } }
                } label: { HStack { Text(scopes.indices.contains(scope) ? scopes[scope] : "Все"); Text("\(list.count)").opacity(0.6); Image(systemName:"chevron.down") } }
                Spacer()
                Picker("",selection:tasks ? $taskMode : $mode) {
                    ForEach(modes.indices,id:\.self) { i in Text(modes[i]).tag(i) }
                }.pickerStyle(.segmented).frame(maxWidth:430)
                Menu {
                    let sort = ["Изменены","По названию","По связям","По сроку","По приоритету"]
                    ForEach(sort.indices,id:\.self) { i in Button(sort[i]) { order = i; orderField = "" } }
                    ForEach(fields,id:\.self) { field in Button(field) { orderField = field } }
                } label: { Image(systemName:"arrow.up.arrow.down").frame(width:36,height:38) }
            }.padding(.horizontal,18).padding(.top,10)
            bodyList(list)
        }.frame(maxHeight:.infinity,alignment:.top)
            .onChange(of:tasks) { _,_ in scope = 0 }
            .confirmationDialog("Удалить без возможности восстановления?",isPresented:Binding(get:{erase != nil},set:{if !$0 {erase = nil}}),titleVisibility:.visible,presenting:erase) { n in
                Button("Удалить навсегда",role:.destructive) { store.erase(n) }
            }
    }
}

struct MindCalendarTasks: View {
    let date: Date
    @ObservedObject private var store = MindStore.shared
    var body: some View {
        if !store.closed && !store.space.locked {
            let list = store.space.notes.filter { n in n.live && n.due.map { Calendar.current.isDate($0,inSameDayAs:date) } == true }
            if !list.isEmpty {
                VStack(alignment:.leading,spacing:10) {
                    Text("Разум · "+store.space.name).font(.caption.bold())
                    ForEach(list) { n in
                        Button { store.setStatus(n,to:n.status == 2 ? 0 : 2) } label: {
                            HStack { Image(systemName:n.status == 2 ? "checkmark.circle" : "circle"); Text(n.display); Spacer(); Text(n.due ?? date,style:.time) }
                        }
                    }
                }
            }
        }
    }
}
