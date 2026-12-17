import SwiftUI
import PhotosUI
import PencilKit

struct Cabinet:View {
    @ObservedObject var library:Library
    @ObservedObject private var store = WallStore.shared
    @AppStorage("paper") private var paper=Paper.paper
    @AppStorage("wallLight") private var light=0.61
    @AppStorage("shade") private var shade=0.0
    @State private var mode=WallMode.swing
    @State private var detail:WallObject?
    @State private var tie:ThreadLink?
    @State private var picker=false
    @State private var draw=false
    @State private var photo:PhotosPickerItem?
    @State private var zoom=WallZoom()
    @State private var reader:Book?
    @State private var adding=false
    @State private var name=""
    @State private var removing=false
    @State private var issue:String?
    @State private var lightMenu=false
    @State private var suggest=false
    private var current:Investigation { store.current }
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:14){
                Menu {
                    ForEach(Array(store.boards.enumerated()),id:\.element.id){i,b in
                        Button(b.title){store.select(i)}
                    }
                    Divider()
                    Button("Новая стена"){name="";adding=true}
                    Button("Все предметы"){picker=true}
                    Button("Удалить стену",role:.destructive){removing=true}
                } label:{ HStack{Text(current.title).font(.system(.title3,design:.serif)).lineLimit(1);Image(systemName:"chevron.down").font(.caption)} }
                Spacer()
                Button{suggest=true}label:{Label("Найти связь",systemImage:"sparkles")}.labelStyle(.iconOnly)
                Button{zoom.canvas?.fitAll()}label:{Image(systemName:"arrow.down.right.and.arrow.up.left")}
                    .accessibilityLabel("Вся стена")
                Button{lightMenu=true}label:{Image(systemName:"sun.max")}
                    .popover(isPresented:$lightMenu){VStack{Text("Направление света");Slider(value:$light,in:0.1...0.9)}.padding(22).frame(width:285).printed(on:paper)}
                Menu {
                    Button("Книги, цитаты и вырезки"){picker=true}
                    Button{detail=WallObject(caption:"",kind:"Стикер",stickerColor:0)}label:{Label("Стикер",systemImage:"note")}
                    ForEach(["Мысль","Персонаж","Гипотеза","Место","Цитата"],id:\.self){kind in
                        Button(kind){detail=WallObject(caption:"",kind:kind)}
                    }
                    Button("Скетч"){draw=true}
                }label:{Image(systemName:"plus").frame(width:36,height:42)}
                PhotosPicker(selection:$photo,matching:.images){Image(systemName:"photo").frame(width:36,height:42)}
            }.padding(.horizontal,18).frame(height:58)
            ZStack {
                WallCanvas(board:current,books:library.books,mode:mode,night:paper == .night && !InkMode.active,light:light,controller:zoom,
                           placed:save,select:{detail=$0},thread:connect,open:open)
                if current.items.isEmpty {
                    VStack(spacing:16) {
                        Image(systemName:"pin").font(.largeTitle)
                        Text("С чего начнём расследование?").font(.system(.title2,design:.serif))
                        Button("Повесить книгу или цитату"){picker=true}.buttonStyle(.bordered)
                    }.padding(24).background(paper.color,in:RoundedRectangle(cornerRadius:12))
                }
            }.overlay(alignment:.bottomTrailing){WallControls(zoom:zoom,paper:paper).padding(14)}
            Picker("Действие",selection:$mode){
                ForEach(WallMode.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented).frame(maxWidth:520).padding(.top,13).padding(.horizontal)
            Text(mode == .link ? "Протяните нить между двумя предметами или коснитесь их по очереди." :
                    (mode == .place ? "Перетащите предмет. Сведите пальцы для обзора стены." : "Потяните и отпустите. Дважды коснитесь книги, чтобы её открыть."))
                .font(.footnote).foregroundStyle(.secondary).padding(10)
        }.printed(on:paper,shade:shade)
        .alert("Новая стена",isPresented:$adding){
            TextField("Название",text:$name)
            Button("Создать"){store.create(name.isEmpty ? "Кабинет" : name)}
            Button("Отмена",role:.cancel){}
        }
        .confirmationDialog("Удалить эту стену вместе с нитями?",isPresented:$removing,titleVisibility:.visible){
            Button("Удалить стену",role:.destructive){store.deleteBoard()}
        }
        .sheet(isPresented:$picker){CabinetPicker(books:library.books,store:store,area:zoom.canvas?.insertion){item in picker=false;detail=item}}
        .sheet(isPresented:$draw){
            SketchGallery{ data in
                if let drawing=try? PKDrawing(data:data),let photo=SketchRenderer.image(drawing,limit:1300,paper:true){
                    store.put(WallObject(caption:"Скетч",kind:"Скетч"),image:photo,near:zoom.canvas?.insertion)
                }
            }
        }
        .sheet(item:$detail){ item in
            CardEditor(item:item,exists:current.items.contains(where:{$0.id==item.id}),save:save,remove:{store.update{$0.remove(item.id)}},open:{open(item)})
        }
        .sheet(item:$tie){ link in ThreadEditor(link:link,store:store) }
        .sheet(isPresented:$suggest){ ThreadIdeas(store:store) }
        .fullScreenCover(item:$reader){ Reader(book:$0) }
        .onChange(of:photo){_,item in
            guard let item else{return}
            Task{
                if let bytes=try? await item.loadTransferable(type:Data.self),let image=UIImage(data:bytes){ store.put(WallObject(caption:"Фотография",kind:"Фото"),image:image,near:zoom.canvas?.insertion) }
                else{issue="Не удалось загрузить фото."}
                photo=nil
            }
        }
        .alert("Кабинет",isPresented:Binding(get:{issue != nil || store.issue != nil},set:{if !$0 {issue=nil;store.issue=nil}})){
            Button("Закрыть"){}
        } message:{Text(issue ?? store.issue ?? "")}
    }
    private func save(_ item:WallObject){
        if let n=current.items.firstIndex(where:{$0.id==item.id}) {store.update{$0.items[n]=item}}
        else {store.put(item,near:zoom.canvas?.insertion)}
    }
    private func connect(_ a:UUID,_ b:UUID){tie=current.threads.first{$0.connects(a,b)} ?? ThreadLink(from:a,to:b)}
    private func open(_ item:WallObject){
        guard let id=item.bookID else{detail=item;return}
        guard let book=library.books.first(where:{$0.id==id}) else{issue="Исходной книги больше нет в библиотеке.";return}
        if let n=item.section {
            let count=book.isPDF ? 1:((try? String(contentsOf:book.section(n),encoding:.utf8))?.utf16.count ?? 1)
            UserDefaults.standard.set(Double(n)+min(0.99999,Double(item.offset)/Double(max(1,count))),forKey:book.positionKey)
        }
        library.opened(book);reader=book
    }
}

private struct WallControls:View {
    @ObservedObject var zoom:WallZoom
    let paper:Paper
    var body:some View {
        HStack(spacing:0){
            Button{zoom.canvas?.magnify(0.75)}label:{Image(systemName:"minus").frame(width:44,height:44)}
                .accessibilityLabel("Отдалить").disabled(zoom.percent<=10)
            Menu {
                Button("Показать все предметы"){zoom.canvas?.fitAll()}
                ForEach([10,25,50,75,100,150,200,320],id:\.self){n in
                    Button("\(n) %"){zoom.canvas?.setZoom(CGFloat(n)/100)}
                }
            }label:{Text("\(zoom.percent) %").monospacedDigit().frame(minWidth:62,minHeight:44)}
            Button{zoom.canvas?.magnify(4/3)}label:{Image(systemName:"plus").frame(width:44,height:44)}
                .accessibilityLabel("Приблизить").disabled(zoom.percent>=320)
        }.font(.subheadline).background(paper.color,in:Capsule())
            .overlay(Capsule().stroke(paper.print.opacity(0.18))).shadow(color:.black.opacity(0.1),radius:3,y:2)
    }
}

private struct CabinetPicker:View {
    let books:[Book]
    @ObservedObject var store:WallStore
    let area:CGRect?
    let editItem:(WallObject)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var quotes=[WallObject]()
    var body:some View {
        NavigationStack {
            List {
                Section("На стене") {ForEach(store.current.items){item in Button(item.caption){editItem(item)}}}
                Section("Добавить книгу"){
                    ForEach(books.filter{!$0.previewOnly}){book in Button(book.title){store.put(.book(book),near:area);dismiss()}}
                }
                Section("Добавить цитату"){
                    ForEach(quotes){item in Button(item.caption){store.put(item,near:area);dismiss()}.lineLimit(3)}
                }
                Section("С других стен"){
                    ForEach(store.boards.filter{$0.id != store.current.id}){board in
                        ForEach(board.items){item in Button(item.caption){var copy=item;copy.id=UUID();store.put(copy,near:area);dismiss()}.lineLimit(2)}
                    }
                }
            }.navigationTitle("Предметы").toolbar{Button("Готово"){dismiss()}}
        }.task{
            let list=books
            quotes=await Task.detached(priority:.utility){
                list.flatMap{book -> [WallObject] in
                    let url=book.folder.appendingPathComponent("margins.json")
                    return ((try? StudioDisk.load([Annotation].self,from:url)) ?? []).filter(\.isQuotation).map{WallObject.mark($0,in:book)}
                }
            }.value
        }
    }
}

private struct CardEditor:View {
    @State var item:WallObject
    let exists:Bool
    let save:(WallObject)->Void
    let remove:()->Void
    let open:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var deleting=false
    var body:some View{
        NavigationStack{
            Form{
                if let url=item.imageURL,let image=UIImage(contentsOfFile:url.path){
                    Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:285)
                    ShareLink(item:url)
                }
                TextField("Подпись",text:$item.caption,axis:.vertical).lineLimit(2...8)
                if item.kind=="Стикер" && !InkMode.active {
                    Section("Цвет стикера"){
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:47))]){
                            ForEach(WallArtwork.colors.indices,id:\.self){n in
                                Button{item.stickerColor=n}label:{
                                    RoundedRectangle(cornerRadius:5)
                                        .fill(Color(uiColor:UIColor(rgb:WallArtwork.colors[n])))
                                        .frame(width:44,height:44)
                                        .overlay{if (item.stickerColor ?? 0)==n {Image(systemName:"checkmark").foregroundStyle(.black)}}
                                }.buttonStyle(.plain).accessibilityLabel(WallArtwork.names[n])
                            }
                        }
                    }
                }
                if item.kind=="Книга" {
                    Text("Длина подвеса"); Slider(value:$item.length,in:0.03...0.28)
                }
                Text("Размер");Slider(value:$item.size,in:0.55...1.4)
                if item.bookID != nil { Button("Перейти к источнику"){dismiss();open()} }
                if exists { Button("Снять со стены",role:.destructive){deleting=true} }
            }.navigationTitle(item.kind).toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Отмена"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Готово"){save(item);dismiss()}.disabled(item.caption.isEmpty)}
            }
        }.confirmationDialog("Снять карточку и её нити?",isPresented:$deleting,titleVisibility:.visible){
            Button("Снять",role:.destructive){remove();dismiss()}
        }
    }
}
private struct ThreadEditor:View {
    @State var link:ThreadLink
    @ObservedObject var store:WallStore
    @Environment(\.dismiss) private var dismiss
    @State private var analysis:ReadingMaterial?
    private let kinds=["🔴 Прямая связь","🟡 Предположение","🔵 Противоречие","🟢 Общая идея","⚫ Моя теория"]
    private var pair:[WallObject]{store.current.items.filter{$0.id==link.from || $0.id==link.to}}
    var body:some View{
        NavigationStack{
            Form{
                ForEach(pair){item in Text(item.caption).lineLimit(5)}
                Picker("Нить",selection:$link.category){ForEach(kinds.indices,id:\.self){Text(kinds[$0]).tag($0)}}
                TextField("Что их связывает?",text:$link.note,axis:.vertical).lineLimit(3...9)
                if InferenceMode.enabled {
                    Button("Сопоставить с помощью ИИ"){
                        analysis=ReadingMaterial(title:"Связь",text:pair.map{$0.caption}.joined(separator:"\n\n"),comparison:true)
                    }
                }
                if store.current.threads.contains(where:{$0.id==link.id}){
                    Button("Убрать нить",role:.destructive){store.update{$0.threads.removeAll{$0.id == link.id}};dismiss()}
                }
            }.navigationTitle("Связь").toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Отмена"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Сохранить"){
                    store.update{ board in board.threads.removeAll{$0.connects(link.from,link.to)};board.threads.append(link) };dismiss()
                }}
            }
        }.sheet(item:$analysis){source in BookAnalysis(source:source,keep:{link.note=$0;analysis=nil})}
    }
}

private struct ThreadIdeas:View {
    @ObservedObject var store:WallStore
    @Environment(\.dismiss) private var dismiss
    @State private var tie:ThreadLink?
    @State private var ideas=[ThreadLink]()
    var body:some View {
        NavigationStack{
            List{
                if ideas.isEmpty { Text("Пока нет новых совпадений. Добавьте на стену цитаты или мысли на одну тему.") }
                ForEach(ideas){ idea in
                    Button{tie=idea}label:{
                        VStack(alignment:.leading,spacing:9){
                            Text(idea.note).bold()
                            ForEach(store.current.items.filter{$0.id==idea.from || $0.id==idea.to}){item in Text(item.caption).lineLimit(3)}
                        }
                    }
                }
            }.navigationTitle("Возможные связи").toolbar{Button("Готово"){dismiss()}}
        }.task(id:store.current.threads.count){
            let board=store.current
            ideas=await Task.detached(priority:.utility){
                let objects=Array(board.items.prefix(140))
                let keys=objects.map{TopicMatch.keys($0.caption)}
                var result=[ThreadLink]()
                for i in objects.indices {
                    for j in objects.indices where j>i {
                        let topics=TopicMatch.shared(keys[i],keys[j])
                        let a=objects[i].id,b=objects[j].id
                        if !topics.isEmpty && !board.threads.contains(where:{$0.connects(a,b)}) {
                            result.append(ThreadLink(from:a,to:b,category:3,note:topics.prefix(4).joined(separator:" · ")))
                        }
                        if result.count>=50{return result}
                    }
                }
                return result
            }.value
        }.sheet(item:$tie){ThreadEditor(link:$0,store:store)}
    }
}
