import SwiftUI
import SafariServices

private final class DiscussionConnection: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 35
        return URLSession(configuration:config)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func fetch(_ target: FlibustaCommunity.Target, page: Int) async throws -> FlibustaCommunity {
        guard let url = target.url(page:page) else { throw URLError(.badURL) }
        if case .reviews(let id) = target, page == 0,
           let saved = await FlibustaClient.cachedReviews(id) { return saved }
        var request = URLRequest(url:url,timeoutInterval:18)
        request.setValue("InkMind (iPad)",forHTTPHeaderField:"User-Agent")
        request.setValue("text/html",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await session.bytes(for:request,delegate:DiscussionConnection())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.expectedContentLength <= Int64(FlibustaCommunity.maxBytes) else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < FlibustaCommunity.maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard let result = FlibustaCommunity.parse(data,target:target,page:page) else {
            throw URLError(.cannotParseResponse)
        }
        return result
    }
}

struct FlibustaReviews: View {
    let bookID: String
    let paper: Paper
    let accent: Color
    @State private var expanded = false

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Button { expanded.toggle() } label: {
                HStack(spacing:10) {
                    Image(systemName:"text.bubble")
                    Text("Оценки и отзывы").font(.system(.headline,design:.serif))
                    Spacer()
                    Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.footnote)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(accent)
            if expanded {
                DiscussionPane(target:.reviews(bookID),accent:accent,page:.constant(0))
                    .id(bookID)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(paper.print)
    }
}

struct FlibustaForum: View {
    let paper: Paper
    let accent: Color
    @AppStorage("shade") private var shade = 0.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ForumPage(target:.forum,title:"Форум",paper:paper,accent:accent,close:{dismiss()})
                .navigationDestination(for:FlibustaCommunity.Link.self) { link in
                    ForumPage(target:link.target,title:link.title,paper:paper,accent:accent,close:{dismiss()})
                }
        }.printed(on:paper,shade:shade)
    }
}

private struct ForumPage: View {
    let target: FlibustaCommunity.Target
    let title: String
    let paper: Paper
    let accent: Color
    let close: () -> Void
    @State private var page = 0

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text(title).font(.system(.title,design:.serif).bold())
                if page > 0 { Text("Страница \(page + 1)").font(.caption).foregroundStyle(.secondary) }
                DiscussionPane(target:target,accent:accent,page:$page)
            }.frame(maxWidth:750,alignment:.leading).padding(24).frame(maxWidth:.infinity)
        }.id(page)
            .background(PaperStock(paper:paper).ignoresSafeArea())
            .navigationTitle("Флибуста").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(paper.color,for:.navigationBar)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) { Button("Готово",action:close) }
            }
    }
}

private struct DiscussionPane: View {
    let target: FlibustaCommunity.Target
    let accent: Color
    @Binding var page: Int
    @State private var content: FlibustaCommunity?
    @State private var failed = false
    @State private var retry = 0
    @State private var visible = 3
    @State private var showingSource = false

    private var reviews: Bool {
        if case .reviews = target { return true }
        return false
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            if let content {
                if reviews { summary(content) }
                else if content.next != nil || page > 0 { pager(content) }
                entries(content)
                if !reviews && (content.next != nil || page > 0) { pager(content) }
            } else if failed {
                Text(reviews ? "Сейчас не удалось получить отзывы к этому изданию." : "Сейчас не удалось загрузить форум.")
                    .foregroundStyle(.secondary)
                HStack(spacing:22) {
                    if page > 0 { Button("Назад") { page -= 1 } }
                    Button("Повторить") { failed = false; retry += 1 }
                }.font(.subheadline.bold()).foregroundStyle(accent)
            } else {
                ProgressView(reviews ? "Загружаю отзывы" : "Загружаю форум")
                    .frame(maxWidth:.infinity,minHeight:65)
            }
            if let url = target.url(page:page) {
                Button { showingSource = true } label: {
                    Label(reviews ? "Карточка на сайте" : "Открыть на сайте",systemImage:"safari")
                        .font(.footnote).foregroundStyle(.secondary).frame(minHeight:40)
                }.sheet(isPresented:$showingSource) { DiscussionSource(url:url).ignoresSafeArea() }
            }
        }
        .buttonStyle(.plain)
        .task(id:retry) {
            guard content == nil else { return }
            do {
                let result = try await DiscussionConnection.fetch(target,page:page)
                try Task.checkCancellation()
                content = result
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    @ViewBuilder private func summary(_ result: FlibustaCommunity) -> some View {
        if let rating = result.rating {
            HStack(alignment:.firstTextBaseline,spacing:10) {
                Image(systemName:"star.fill").foregroundStyle(accent)
                Text(rating.average,format:.number.precision(.fractionLength(1))).font(.title2.bold())
                Text("из 5   ·   Оценок \(rating.count)").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        if result.posts.isEmpty {
            Text("У этого издания пока нет текстовых отзывов.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            Text("Отзывы к этому изданию").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func entries(_ result: FlibustaCommunity) -> some View {
        LazyVStack(alignment:.leading,spacing:0) {
            ForEach(result.links) { row in
                Hairline()
                NavigationLink(value:row) {
                    HStack(spacing:14) {
                        VStack(alignment:.leading,spacing:5) {
                            Text(row.title).font(.system(.headline,design:.serif))
                            if !row.detail.isEmpty { Text(row.detail).font(.caption).foregroundStyle(.secondary) }
                        }.multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName:"chevron.right").font(.footnote).foregroundStyle(accent)
                    }.padding(.vertical,15).contentShape(Rectangle())
                }
            }
            ForEach(0..<(reviews ? min(visible,result.posts.count) : result.posts.count),id:\.self) { i in
                let post = result.posts[i]
                Hairline()
                VStack(alignment:.leading,spacing:7) {
                    Text(verbatim:post.author).font(.subheadline.bold()).foregroundStyle(accent)
                    if !post.details.isEmpty {
                        Text(verbatim:post.details).font(.caption).foregroundStyle(.secondary)
                    }
                    if !post.text.isEmpty {
                        Text(verbatim:post.text).font(.system(.body,design:.serif)).lineSpacing(3)
                            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    } else if !reviews {
                        Text("Вложение на сайте").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical,15)
            }
        }
        if reviews && visible < result.posts.count {
            Button("Ещё отзывы") { visible += 10 }.foregroundStyle(accent).font(.subheadline.bold())
        }
    }

    private func pager(_ result: FlibustaCommunity) -> some View {
        HStack(spacing:18) {
            if page > 1 {
                Button { page = 0 } label: { Image(systemName:"chevron.backward.2").frame(width:40,height:44) }
                    .accessibilityLabel("Первая страница")
            }
            Button { page = max(0,page-1) } label: { Image(systemName:"chevron.backward").frame(width:38,height:44) }
                .disabled(page == 0).accessibilityLabel("Предыдущая страница")
            Spacer()
            Text("\(page + 1)").font(.headline.monospacedDigit())
            Spacer()
            Button { if let next = result.next { page = next } } label: {
                Image(systemName:"chevron.forward").frame(width:38,height:44)
            }.disabled(result.next == nil).accessibilityLabel("Следующая страница")
            if let last = result.last, last > page + 1 {
                Button { page = last } label: { Image(systemName:"chevron.forward.2").frame(width:40,height:44) }
                    .accessibilityLabel("Последняя страница")
            }
        }.foregroundStyle(accent)
    }
}

private struct DiscussionSource: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url:url)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
