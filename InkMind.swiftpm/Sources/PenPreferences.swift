import SwiftUI

@MainActor final class PenWords:ObservableObject {
    static let shared=PenWords()
    private let key="penCorrections.v1"
    @Published private(set) var list=[PenCorrection]()
    private init(){
        if let data=UserDefaults.standard.data(forKey:key),
           let saved=try? JSONDecoder().decode([PenCorrection].self,from:data) {list=saved}
    }
    func update(_ entry:PenCorrection){
        var next=list.filter{$0.id != entry.id && $0.from.lowercased() != entry.from.lowercased()}
        next.insert(entry,at:0)
        persist(next)
    }
    func remove(_ entry:PenCorrection){persist(list.filter{$0.id != entry.id})}
    private func persist(_ next:[PenCorrection]){
        guard let data=try? JSONEncoder().encode(next) else{return}
        UserDefaults.standard.set(data,forKey:key)
        list=next
    }
}

struct PenCorrectionEditor:View {
    @State var entry:PenCorrection
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var words=PenWords.shared
    @AppStorage("paper") private var paper=Paper.paper
    private var from:String {entry.from.trimmingCharacters(in:.whitespacesAndNewlines)}
    private var to:String {entry.to.trimmingCharacters(in:.whitespacesAndNewlines)}
    private var replaces:Bool {words.list.contains{$0.from.lowercased()==from.lowercased() && $0.id != entry.id}}
    var body:some View {
        NavigationStack{
            Form{
                Section("Распознано"){
                    TextField("Например, астролябня",text:$entry.from)
                }
                Section("Исправлять на"){
                    TextField("Астролябия",text:$entry.to)
                }
                Text("До 64 знаков в каждом поле. Замена действует только на целые слова и фразы при следующем распознавании рукописи.").font(.footnote)
                if replaces {Text("В словаре уже есть такая запись. Сохранение заменит её.")}
            }.autocorrectionDisabled().textInputAutocapitalization(.never)
            .navigationTitle("Запомнить исправление").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Отмена"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){
                    Button(replaces ? "Заменить":"Сохранить"){
                        words.update(PenCorrection(id:entry.id,from:from,to:to))
                        dismiss()
                    }.disabled(from.isEmpty || to.isEmpty || from==to || from.count>64 || to.count>64)
                }
            }
        }.printed(on:paper)
    }
}

private struct CorrectionList:View {
    @ObservedObject private var words=PenWords.shared
    @State private var edit:PenCorrection?
    @State private var query=""
    @AppStorage("paper") private var paper=Paper.paper
    private var visible:[PenCorrection] {
        words.list.filter{query.isEmpty || ($0.from+" "+$0.to).localizedCaseInsensitiveContains(query)}
    }
    var body:some View {
        List {
            Section{
                Button{edit=PenCorrection(from:"",to:"")}label:{Label("Добавить исправление",systemImage:"plus")}
            }footer:{Text("Правила хранятся на этом iPad. Коснитесь записи для правки или смахните влево, чтобы удалить.")}
            ForEach(visible){item in
                Button{edit=item}label:{
                    HStack{
                        Text(item.from).foregroundStyle(.secondary)
                        Image(systemName:"arrow.right").font(.caption)
                        Text(item.to).fontWeight(.medium)
                    }
                }.swipeActions{
                    Button("Удалить",role:.destructive){words.remove(item)}
                }
            }
        }.navigationTitle("Личный словарь исправлений").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$query,prompt:"Слово или фраза")
            .scrollContentBackground(.hidden).background(paper.color)
            .sheet(item:$edit){PenCorrectionEditor(entry:$0)}
    }
}

struct PenSettings:View {
    @ObservedObject private var models=PenModels.shared
    @ObservedObject private var words=PenWords.shared
    @AppStorage("useDigitalInk") private var digital=true
    @AppStorage("inkInterrupted") private var interrupted=false
    @AppStorage("useInkContext") private var contextual=true
    @AppStorage("usePenWords") private var corrections=true
    @State private var removing:String?
    var body:some View {
        Section{
            WritingLanguage()
            if PenModels.supported {
                Picker("Распознавание",selection:$digital){
                    Text("Digital Ink").tag(true)
                    Text("Apple").tag(false)
                }.pickerStyle(.segmented).onChange(of:digital){_,_ in interrupted=false}
                if interrupted && !digital {Text("После прерванного распознавания включён Apple.").font(.footnote)}
                if digital {
                    ForEach(["ru","en"],id:\.self){code in
                        HStack{
                            Text(PenModels.name(code))
                            Spacer()
                            if models.pending==code {ProgressView().controlSize(.small)}
                            else if models.ready.contains(code) {
                                Label("На iPad",systemImage:"checkmark").font(.subheadline)
                                Button{removing=code}label:{Image(systemName:"trash").frame(width:38,height:36)}
                                    .buttonStyle(.borderless).accessibilityLabel("Удалить модель "+PenModels.name(code))
                                    .disabled(models.pending != nil || models.reading)
                            }else{
                                Button("Загрузить"){models.download(code)}.buttonStyle(.borderless)
                                    .disabled(models.pending != nil)
                            }
                        }
                    }
                    if !models.message.isEmpty {Text(models.message).font(.footnote)}
                }
            }
            Toggle("Учитывать контекст",isOn:$contextual)
            Toggle("Применять мои исправления",isOn:$corrections)
            NavigationLink{CorrectionList()}label:{
                HStack{Text("Личный словарь исправлений");Spacer();Text("\(words.list.count)").foregroundStyle(.secondary)}
            }
        } header:{Text("Распознавание почерка")} footer:{
            if PenModels.supported && digital {
                Text("Загрузите нужный язык по Wi-Fi. Digital Ink читает штрихи на iPad без интернета. «Авто» выбирает язык по контексту и доступным моделям. Apple помогает с изображениями. Google может получать техническую статистику SDK без содержания записей.")
            }else{
                Text("Apple распознаёт изображение рукописи. Правила из словаря применяются только к рукописям.")
            }
        }
        .onAppear{models.refresh()}
        .confirmationDialog("Удалить языковую модель с iPad?",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),titleVisibility:.visible,presenting:removing){code in
            Button("Удалить · "+PenModels.name(code),role:.destructive){models.remove(code)}
        }
    }
}
