import SwiftUI

struct MindBranches: View {
    @ObservedObject var store: MindStore
    let host: MindNote
    let select: (UUID)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var entry = ""
    @State private var kind = "Мысль"
    @State private var query = ""
    @State private var mode = 0
    @State private var removal: MindNote?
    @FocusState private var focus: Bool

    private var children: [MindNote] { store.space.notes.filter { $0.live && $0.branchOf == host.id } }
    private var choices: [MindNote] {
        store.space.notes.filter { $0.live && $0.id != host.id && $0.branchOf == nil && $0.matches(query) && store.index.canBranch($0.id,under:host.id) }
    }
    private var clean: String { entry.trimmingCharacters(in:.whitespacesAndNewlines) }
    private func create() {
        guard !clean.isEmpty else { return }
        let title = String(clean.prefix(70))
        let child = MindNote(title:title,text:clean.count > 70 ? clean : "",kind:kind,inbox:false,folderID:host.folderID)
        if store.branch(child,under:host.id) { entry = ""; focus = true }
    }
    private func row(_ n: MindNote) -> some View {
        let k = store.space.kind(n.kind)
        return HStack(spacing:12) {
            Circle().fill(.primary.opacity(0.7)).frame(width:10,height:10)
            Button { dismiss(); select(n.id) } label: {
                VStack(alignment:.leading,spacing:4) {
                    Text(n.display).lineLimit(2)
                    Text(k.name).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Button("Отсоединить") { store.branch(n,under:nil) }.font(.subheadline)
            Button(role:.destructive) { removal = n } label: { Image(systemName:"trash").frame(width:32,height:38) }.accessibilityLabel("В корзину")
        }.buttonStyle(.borderless)
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(host.display,systemImage:"circle.circle.fill").font(.system(.title2,design:.serif))
                    Picker("Способ",selection:$mode) {
                        Text("Новая мысль").tag(0)
                        Text("Из записей").tag(1)
                    }.pickerStyle(.segmented)
                    if mode == 0 {
                        HStack {
                            TextField("Название ветки",text:$entry).focused($focus).submitLabel(.done).onSubmit(create)
                            Button("Добавить",systemImage:"plus.circle.fill",action:create).buttonStyle(.borderedProminent).disabled(clean.isEmpty)
                        }
                        Picker("Тип",selection:$kind) {
                            ForEach(store.space.kinds) { k in Label(k.name,systemImage:k.symbol).tag(k.name) }
                        }
                    } else {
                        TextField("Найти запись",text:$query)
                        if choices.isEmpty { Text("Нет свободных записей. Мысль, уже прикреплённую к другой ветке, сначала отсоедини.").font(.footnote) }
                        ForEach(choices.prefix(50)) { n in
                            Button { store.branch(n,under:host.id) } label: {
                                Label(n.display,systemImage:"plus.circle").lineLimit(2)
                            }
                        }
                    }
                } footer: {
                    Text("Только выбранные тобой мысли появятся маленькими шариками. Можно добавить несколько подряд.")
                }
                Section {
                    ForEach(children) { child in row(child) }
                } header: {
                    Text("Ветки · \(children.count)")
                } footer: {
                    Text("Нажми на название, чтобы перейти к ветке. «Отсоединить» вернёт её на карту отдельной планетой вместе с ответвлениями.")
                }
            }.navigationTitle("Ветки").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Готово") { dismiss(); select(host.id) } }
                .confirmationDialog("Переместить запись в корзину? Её дочерние ветки останутся на карте.",isPresented:Binding(get:{removal != nil},set:{if !$0 {removal = nil}}),titleVisibility:.visible,presenting:removal) { item in
                    Button("В корзину",role:.destructive) { var n = item; n.deleted = true; store.put(n) }
                }
        }
    }
}
