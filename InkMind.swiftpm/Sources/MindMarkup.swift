import SwiftUI

enum MindMarkup {
    static let commands: [(name:String,mark:String)] = [
        ("Заголовок","## "),("Список","- "),("Задача","- [ ] "),("Нумерация","1. "),
        ("Цитата","> "),("Жирный","**текст**"),("Курсив","*текст*"),("Сайт","[Сайт](https://)"),
        ("Таблица","| Поле | Значение |\n| --- | --- |\n|  |  |"),("Формула","$E = mc^2$"),
        ("Сноска","Текст[^1]\n[^1]: Примечание"),("Дата",Date().formatted(date:.numeric,time:.omitted))
    ]
    static func markdown(_ n: MindNote, notes: [UUID:MindNote]) -> String {
        var lines = ["# " + n.display, "", n.text, ""]
        if !n.tags.isEmpty { lines.append(n.tags.split { $0.isWhitespace || $0 == "," }.map { $0.hasPrefix("#") ? String($0) : "#"+$0 }.joined(separator:" ")) }
        lines.append("Тип: " + n.kind)
        for key in n.fields.keys.sorted() { lines.append("- "+key+": "+(n.fields[key] ?? "")) }
        for link in n.links {
            if let other = notes[link.target] { lines.append("- \(link.label) → [[\(other.display)]]") }
        }
        if let id = n.parent, let parent = notes[id] { lines.append("- Часть → [[\(parent.display)]]") }
        if let id = n.branchOf, let parent = notes[id] { lines.append("- Ветка → [[\(parent.display)]]") }
        for item in n.files { lines.append("![\(item.name)](Files/\(item.key))") }
        return lines.joined(separator:"\n")
    }
    static func filename(_ n: MindNote) -> String {
        let cleaned = n.display.components(separatedBy:CharacterSet(charactersIn:"\\/:*?\"<>|\n\r").union(.controlCharacters)).joined(separator:"-")
        let name = String(cleaned.prefix(48)).trimmingCharacters(in:CharacterSet(charactersIn:" ."))
        return name.isEmpty ? n.id.uuidString : name
    }
    @MainActor static func export(_ n: MindNote, notes: [UUID:MindNote]) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Mind-"+n.id.uuidString)
        let url = dir.appendingPathComponent(filename(n)+".md")
        do { try StudioDisk.write(Data(markdown(n,notes:notes).utf8),to:url); return url }
        catch { return nil }
    }
    static func formula(_ line: String) -> String {
        var text = String(line.dropFirst().dropLast())
        let up = Array("⁰¹²³⁴⁵⁶⁷⁸⁹"), down = Array("₀₁₂₃₄₅₆₇₈₉")
        for i in 0...9 {
            text = text.replacingOccurrences(of:"^\(i)",with:String(up[i])).replacingOccurrences(of:"_\(i)",with:String(down[i]))
        }
        for (src,dst) in [("\\pi","π"),("\\times","×"),("\\sum","∑"),("\\sqrt","√"),("\\alpha","α"),("\\beta","β"),("\\infty","∞"),("\\leq","≤"),("\\geq","≥"),("\\int","∫")] {
            text = text.replacingOccurrences(of:src,with:dst)
        }
        return text.replacingOccurrences(of:#"\\frac\{([^}]+)\}\{([^}]+)\}"#,with:"($1) ⁄ ($2)",options:.regularExpression)
    }
}

struct MindPreview: View {
    @Binding var note: MindNote
    let index: MindIndex
    let open: (MindNote) -> Void
    @State private var folded = Set<Int>()
    @State private var footnote = ""
    private struct Block: Identifiable {
        let id: Int
        let line: String
        var rows = [[String]]()
        var level = 0
    }
    private var blocks: [Block] {
        let lines = note.text.components(separatedBy:"\n")
        var result = [Block](), hidden = 0
        for (i,s) in lines.enumerated() {
            let hash = s.prefix(while:{$0 == "#"}).count
            if hash > 0 && s.dropFirst(hash).first == " " {
                if hidden > 0 && hash > hidden { continue }
                hidden = folded.contains(i) ? hash : 0
                result.append(Block(id:i,line:String(s.dropFirst(hash+1)),level:hash))
            } else if hidden == 0 {
                if s.hasPrefix("|") && s.hasSuffix("|") {
                    let row = s.dropFirst().dropLast().split(separator:"|",omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespaces) }
                    if row.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" } }) && s.contains("-") { continue }
                    if result.last?.rows.isEmpty == false { result[result.count-1].rows.append(row) }
                    else { result.append(Block(id:i,line:"",rows:[row])) }
                } else { result.append(Block(id:i,line:s)) }
            }
        }
        return result
    }
    private func inline(_ line: String) -> Text {
        let markdown = line.replacingOccurrences(of:#"\[\^(\d+)\](?!:)"#,with:"[⁽$1⁾](mindfoot://$1)",options:.regularExpression)
        let rich = (try? AttributedString(markdown:markdown,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
        return Text(rich)
    }
    private func toggle(_ i: Int) {
        var lines = note.text.components(separatedBy:"\n")
        guard lines.indices.contains(i) else { return }
        let done = lines[i].lowercased().hasPrefix("- [x]")
        lines[i] = (done ? "- [ ]" : "- [x]") + lines[i].dropFirst(5)
        note.text = lines.joined(separator:"\n")
    }
    @ViewBuilder private func render(_ b: Block) -> some View {
        let s = b.line
        if b.level > 0 {
            Button { if !folded.insert(b.id).inserted { folded.remove(b.id) } } label: {
                HStack { Image(systemName:folded.contains(b.id) ? "chevron.right" : "chevron.down").font(.caption)
                    Text(s).font(.system(b.level == 1 ? .title : .title2,design:.serif,weight:.medium)) }
            }.padding(.top,6)
        } else if !b.rows.isEmpty {
            ScrollView(.horizontal) {
                Grid(alignment:.leading,horizontalSpacing:1,verticalSpacing:1) {
                    ForEach(b.rows.indices,id:\.self) { i in
                        GridRow {
                            ForEach(b.rows[i].indices,id:\.self) { j in
                                inline(b.rows[i][j]).fontWeight(i == 0 ? .bold : .regular).padding(10)
                                    .frame(minWidth:100,maxWidth:260,alignment:.leading).background(.primary.opacity(i == 0 ? 0.13 : 0.05))
                            }
                        }
                    }
                }
            }
        } else if s.hasPrefix("- [ ]") || s.lowercased().hasPrefix("- [x]") {
            Button { toggle(b.id) } label: {
                HStack { Image(systemName:s.hasPrefix("- [ ]") ? "circle" : "checkmark.circle.fill"); inline(String(s.dropFirst(5))) }
            }
        } else if s.hasPrefix("![[") && s.hasSuffix("]]"), let id = index.names[MindSpace.canonical(String(s.dropFirst(3).dropLast(2)))], let target = index.nodes[id] {
            Button { open(target) } label: {
                VStack(alignment:.leading,spacing:9) {
                    Label(target.display,systemImage:"text.insert").font(.headline)
                    Text(target.text).lineLimit(5)
                }.frame(maxWidth:.infinity,alignment:.leading).padding().background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
            }
        } else if s.hasPrefix("> ") {
            HStack { Rectangle().frame(width:3); inline(String(s.dropFirst(2))).italic() }.fixedSize(horizontal:false,vertical:true)
        } else if s.hasPrefix("$") && s.hasSuffix("$") && s.count > 1 {
            Text(MindMarkup.formula(s)).font(.custom("TimesNewRomanPS-ItalicMT",size:23)).frame(maxWidth:.infinity)
        } else if s.hasPrefix("- ") { inline("• "+s.dropFirst(2)) }
        else if !s.hasPrefix("[^") { inline(s).textSelection(.enabled) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:11) {
                ForEach(blocks) { b in render(b) }
                ForEach(index.outgoing[note.id] ?? []) { edge in
                    if let n = index.nodes[edge.to] { Button(n.display,systemImage:"arrow.up.right") { open(n) }.font(.subheadline) }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,12)
        }.font(.system(.body,design:.serif))
        .environment(\.openURL,OpenURLAction { url in
            if url.scheme == "mindfoot",let num = url.host {
                let key = "[^\(num)]:"
                footnote = note.text.components(separatedBy:"\n").first { $0.hasPrefix(key) }.map { String($0.dropFirst(key.count)) } ?? "Примечание отсутствует"
                return .handled
            }
            return ["http","https","mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
        .safeAreaInset(edge:.bottom) {
            if !footnote.isEmpty { HStack { Text(footnote); Spacer(); Button { footnote = "" } label: { Image(systemName:"xmark") } }.padding().background(.thinMaterial) }
        }
    }
}
