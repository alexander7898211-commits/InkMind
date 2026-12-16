import SwiftUI

@MainActor final class ReadingActivity: ObservableObject {
    static let shared = ReadingActivity()
    @Published private(set) var life = ReadingLife()
    @Published private(set) var badge: ReadingBadge?
    @Published private(set) var warning: String?
    private var queue = [ReadingBadge]()
    private var writable = true
    private var dirty = false
    private let file = URL.applicationSupportDirectory.appendingPathComponent("InkMind/activity.json")
    private init(){ reload() }
    func reload() {
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            if FileManager.default.fileExists(atPath:file.path) {
                life = try JSONDecoder().decode(ReadingLife.self,from:Data(contentsOf:file))
            }
        } catch { writable = false; warning = "Не удалось открыть журнал активности. Данные не перезаписаны." }
    }

    func visit(_ date: Date = Date()) {
        guard life.days[ReadingLife.key(date)]?.visited != true else { return }
        life.visit(date)
        dirty = true
        flush()
    }
    func record(_ date: Date, seconds: Double, sample: PageSample?, session: Bool) {
        life.add(date,seconds:seconds,pages:sample?.pages ?? 0,words:sample?.words ?? 0,session:session)
        dirty = true
        let fresh = life.unlock(date)
        if !fresh.isEmpty {
            queue.append(contentsOf:fresh)
            announce()
            flush()
        }
    }
    private func announce() {
        guard badge == nil, !queue.isEmpty else { return }
        badge = queue.removeFirst()
        Task {
            try? await Task.sleep(for:.milliseconds(3400))
            badge = nil
            try? await Task.sleep(for:.milliseconds(850))
            announce()
        }
    }
    func flush() {
        guard writable, dirty else { return }
        do {
            try JSONEncoder().encode(life).write(to:file,options:[.atomic,.completeFileProtection])
            dirty = false
            warning = nil
        } catch { warning = error.localizedDescription }
    }
}

struct BadgeToast: View {
    @ObservedObject private var activity = ReadingActivity.shared
    @Environment(\.accessibilityReduceMotion) private var reduce
    let paper: Paper
    var body: some View {
        ZStack {
            if let badge = activity.badge {
                HStack(spacing:14) {
                    Image(systemName:badge.icon).font(.title2).foregroundStyle(InkColor.seal.display(paper))
                    VStack(alignment:.leading,spacing:4) {
                        Text(badge.title).font(.system(.headline,design:.serif))
                        Text(badge.detail).font(.caption)
                    }
                }.padding(.horizontal,22).padding(.vertical,14)
                    .foregroundStyle(paper.print)
                    .background(paper.color,in:RoundedRectangle(cornerRadius:16))
                    .overlay(RoundedRectangle(cornerRadius:16).stroke(paper.print.opacity(0.25),lineWidth:0.6))
                    .shadow(color:.black.opacity(0.12),radius:8,y:4).padding(.top,7)
                    .transition(reduce ? .opacity : .move(edge:.top).combined(with:.opacity))
            }
        }.frame(maxWidth:.infinity,alignment:.top)
            .animation(.easeInOut(duration:0.45),value:activity.badge?.id).allowsHitTesting(false)
    }
}

struct BadgeCollection: View {
    let life: ReadingLife
    let paper: Paper
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text("Награды").font(.system(.title2,design:.serif))
                Spacer()
                Label("\(life.streak(Date())) дн. подряд",systemImage:"flame")
            }
            Text("Для серии засчитывается минута чтения или одна прочитанная страница за день.")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:175),spacing:12)],alignment:.leading,spacing:12) {
                ForEach(life.badges(Date())) { badge in
                    let earned = life.earned[badge.id]
                    VStack(alignment:.leading,spacing:8) {
                        HStack {
                            Image(systemName:badge.icon).font(.title2)
                                .foregroundStyle(earned == nil ? paper.print.opacity(0.4) : InkColor.seal.display(paper))
                            Spacer()
                            if let earned { Text(earned).font(.caption2.monospacedDigit()) }
                            else { Text("\(badge.value) / \(badge.target)").font(.caption2.monospacedDigit()) }
                        }
                        Text(badge.title).font(.system(.subheadline,design:.serif,weight:.bold)).lineLimit(2)
                        Text(badge.detail).font(.caption).foregroundStyle(.secondary)
                        ProgressView(value:earned == nil ? min(1,Double(badge.value)/Double(badge.target)) : 1)
                            .tint(earned == nil ? paper.print.opacity(0.5) : InkColor.seal.display(paper))
                    }.padding(14).frame(maxWidth:.infinity,minHeight:132,alignment:.topLeading)
                        .background(paper.print.opacity(earned == nil ? 0.035 : 0.09),in:RoundedRectangle(cornerRadius:12))
                }
            }
        }
    }
}
