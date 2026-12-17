import SwiftUI

struct PageComposer:View {
    @Binding var page:PadPage
    @Binding var layout:PageLayout
    let initialBlock:UUID?
    let finish:()->Void
    @AppStorage("paper") private var paper=Paper.paper
    @State private var preview=false
    @State private var pending:UUID?
    @State private var target:UUID?
    private var insert:some View {
        Menu {
            ForEach(PageElementKind.allCases,id:\.self) { kind in
                Button {
                    let element=PageElement(kind)
                    layout.elements.append(element)
                    target=element.id
                } label:{Label(kind.rawValue,systemImage:kind.symbol)}
            }
        } label: {Label("Вставить",systemImage:"plus.circle").labelStyle(.titleAndIcon)}
            .disabled(layout.elements.count>=100)
    }
    var body:some View {
        NavigationStack {
            ScrollViewReader { reader in
                List {
                    Section {
                        HStack {
                            Text("Поля листа")
                            Slider(value:$layout.margin,in:18...95,step:1)
                            Text("\(Int(layout.margin)) пт").monospacedDigit()
                        }
                        Toggle("Линия на левом поле",isOn:$layout.ruled)
                    }
                    Section("Основной текст") {
                        TextEditor(text:$page.text).frame(minHeight:92,maxHeight:240)
                        if !page.recognition.isEmpty {
                            DisclosureGroup("Поисковый текст рукописи") {
                                TextEditor(text:$page.recognition).frame(minHeight:100)
                                Button("Вставить в печатный текст"){
                                    page.text += (page.text.isEmpty ? "":"\n") + page.recognition
                                    page.recognition=""
                                }
                            }
                        }
                    }
                    Section {
                        ForEach($layout.elements) { $element in
                            EditElement(item:$element,erase:{pending=element.id})
                                .id(element.id)
                        }.onMove{from,to in layout.elements.move(fromOffsets:from,toOffset:to)}
                        HStack {
                            insert
                            Spacer()
                            if layout.elements.count>1 {EditButton()}
                        }.buttonStyle(.borderless)
                    } header: { Text("На листе") } footer: { Text("В режиме правки перетаскивайте блоки за правый край. На заполненном листе текст уменьшается. Проверьте вид перед сохранением.") }
                }
                .onAppear { if target==nil {target=initialBlock} }
                .onChange(of:target){_,id in
                    if let id {DispatchQueue.main.async{reader.scrollTo(id,anchor:.center)}}
                }
            }
            .navigationTitle("Текст и вставки").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading){insert}
                ToolbarItemGroup(placement:.topBarTrailing) {
                    Button {preview=true} label:{Label("Предпросмотр",systemImage:"eye")}
                    Button("Готово"){finish()}
                }
            }
            .confirmationDialog("Удалить блок с листа?",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),presenting:pending) { id in
                Button("Удалить",role:.destructive){layout.elements.removeAll{$0.id==id}}
                Button("Отмена",role:.cancel){}
            }
            .sheet(isPresented:$preview) {
                NavigationStack {
                    Image(uiImage:PagePrint.image(page)).resizable().scaledToFit().padding(12)
                        .navigationTitle("Лист").navigationBarTitleDisplayMode(.inline)
                        .toolbar{Button("Готово"){preview=false}}
                }.printed(on:paper)
            }
        }.printed(on:paper)
    }
}

private struct EditElement:View {
    @Binding var item:PageElement
    let erase:()->Void
    @State private var removeRow:Int?
    @State private var removeColumn:Int?
    private func cell(_ i:Int,_ j:Int,_ title:String)->some View {
        TextField(title,text:Binding(get:{
            guard item.cells.indices.contains(i),item.cells[i].indices.contains(j) else{return ""}
            return item.cells[i][j]
        },set:{ value in
            if item.cells.indices.contains(i),item.cells[i].indices.contains(j) {item.cells[i][j]=value}
        }),axis:.vertical).lineLimit(1...8)
    }
    private var addRow:some View {
        Button {
            item.cells.append(Array(repeating:"",count:item.width))
        } label:{Label(item.kind.list ? "Пункт":"Строка",systemImage:"plus")}
            .disabled(item.cells.count>=40)
    }
    private func remove(_ i:Int)->some View {
        Button {removeRow=i} label:{Image(systemName:"minus.circle").frame(width:32,height:37)}
            .disabled(item.cells.count<=1).accessibilityLabel("Удалить строку \(i+1)")
    }
    private var table:some View {
        VStack(spacing:8) {
            ScrollView(.horizontal) {
                Grid(horizontalSpacing:1,verticalSpacing:1) {
                    GridRow {
                        Color.clear.frame(width:32,height:24)
                        ForEach(0..<item.width,id:\.self) { j in
                            Menu {
                                Button("Удалить столбец",role:.destructive){removeColumn=j}.disabled(item.width<=1)
                            } label:{Label("Столбец \(j+1)",systemImage:"chevron.down").font(.caption)}
                        }
                    }
                    ForEach(item.cells.indices,id:\.self) { i in
                        GridRow {
                            remove(i)
                            ForEach(0..<item.width,id:\.self) { j in
                                let head=i==0 && item.heading
                                cell(i,j,head ? "Заголовок":"")
                                    .font(head ? .headline:.body).padding(9)
                                    .frame(width:148).frame(minHeight:45,maxHeight:.infinity,alignment:.leading)
                                    .background(Color.primary.opacity(head ? 0.1:0.025))
                                    .overlay(Rectangle().stroke(.secondary.opacity(0.35),lineWidth:0.6))
                                    .accessibilityLabel("Строка \(i+1), столбец \(j+1)")
                            }
                        }
                    }
                }.padding(.bottom,9)
            }
            HStack(spacing:24) {
                addRow
                Button {item.addColumn()} label:{Label("Столбец",systemImage:"plus")}
                    .disabled(item.width>=8)
                Spacer()
            }
            Toggle("Первая строка — заголовок",isOn:$item.heading)
        }
    }
    private var rows:some View {
        VStack(alignment:.leading,spacing:4) {
            ForEach(item.cells.indices,id:\.self) { i in
                HStack {
                    if item.kind == .tasks {
                        Button {
                            if item.done.contains(i) {item.done.remove(i)} else {item.done.insert(i)}
                        } label:{
                            Image(systemName:item.done.contains(i) ? "checkmark.circle.fill":"circle")
                                .font(.title3).frame(width:34,height:40)
                        }.accessibilityLabel(item.done.contains(i) ? "Снять отметку":"Выполнено")
                    } else {Text(item.prefix(i))}
                    cell(i,0,"Пункт \(i+1)").strikethrough(item.done.contains(i))
                    remove(i)
                }
            }
            addRow
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label(item.kind.rawValue,systemImage:item.kind.symbol).font(.subheadline.bold()).foregroundStyle(.secondary)
                Spacer()
                Button(action:erase){Image(systemName:"trash").frame(width:38,height:36)}.accessibilityLabel("Удалить блок")
            }
            switch item.kind {
            case .table:table
            case .tasks,.bullets,.numbered:rows
            case .field:
                HStack {cell(0,0,"Название").bold().frame(maxWidth:160);Divider();cell(0,1,"Значение")}
            case .line:Hairline()
            case .title:cell(0,0,"Заголовок").font(.system(.title2,design:.serif,weight:.bold))
            case .quote:cell(0,0,"Введите цитату").font(.system(.body,design:.serif)).italic()
            case .body:cell(0,0,"Текст абзаца")
            }
        }.buttonStyle(.borderless).padding(.bottom,8)
            .confirmationDialog("Удалить строку?",isPresented:Binding(get:{removeRow != nil},set:{if !$0 {removeRow=nil}}),presenting:removeRow) { i in
                Button("Удалить строку",role:.destructive){item.removeRow(i)}
            }
            .confirmationDialog("Удалить столбец?",isPresented:Binding(get:{removeColumn != nil},set:{if !$0 {removeColumn=nil}}),presenting:removeColumn) { i in
                Button("Удалить столбец",role:.destructive){item.removeColumn(i)}
            }
    }
}
