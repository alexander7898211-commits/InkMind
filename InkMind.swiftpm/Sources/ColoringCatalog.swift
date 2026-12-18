import SwiftUI
import WebKit

// Keep the publisher's ordinary catalogue and thumbnails together. InkMind
// imports only a sheet the reader explicitly selects, never a list of files.
struct ColoringCatalog: View {
    let selected: (URL, String) -> Void
    @AppStorage("paper") private var paper = Paper.paper
    @StateObject private var browser = ColoringBrowser()
    @State private var query = ""
    @FocusState private var editing: Bool

    nonisolated static func validSheet(_ url: URL) -> Bool {
        ColoringSite.sheetID(url) != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    editing = false
                    browser.back()
                } label: { InkGlyph("chevron.left").frame(width: 40, height: 44) }
                    .accessibilityLabel("Назад по каталогу").disabled(!browser.canGoBack)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Дракон, мандала, cat…", text: $query)
                        .focused($editing).submitLabel(.search).onSubmit { search() }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = ""; editing = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(width: 32, height: 42)
                        }.accessibilityLabel("Очистить запрос")
                    }
                }
                .padding(.horizontal, 12).frame(height: 44)
                .background(paper.print.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                Button("Найти", action: search)
                    .font(.subheadline.bold()).padding(.horizontal, 14).frame(height: 44)
                    .foregroundStyle(paper.color).background(paper.print, in: RoundedRectangle(cornerRadius: 9))
                Button { editing = false; browser.retry() } label: {
                    InkGlyph("arrow.clockwise").frame(width: 40, height: 44)
                }.accessibilityLabel("Обновить каталог")
            }.padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ColoringSite.categories, id: \.1) { title, slug in
                        let active = browser.category == slug
                        Button {
                            query = ""
                            editing = false
                            browser.open(ColoringSite.category(slug))
                        } label: {
                            Text(title).font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14).frame(height: 35)
                                .foregroundStyle(active ? paper.color : paper.print)
                                .background(active ? paper.print : paper.print.opacity(0.07), in: Capsule())
                                .frame(minHeight: 44)
                        }.accessibilityAddTraits(active ? .isSelected : [])
                    }
                }.padding(.horizontal, 18)
            }.padding(.top, 5)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { guidance; Spacer(minLength: 0); credit }
                VStack(alignment: .leading, spacing: 3) { guidance; credit }
            }
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 3).padding(.bottom, 10)
            Hairline()
            ZStack(alignment: .top) {
                PublisherCatalogView(page: browser.web)
                    .grayscale(InkMode.active ? 1 : 0)
                if let failure = browser.failure {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark").font(.title2)
                        Text(failure).multilineTextAlignment(.center)
                        Button("Повторить") { browser.retry() }.bold().frame(minHeight: 44)
                    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(paper.color)
                } else if browser.loading {
                    ProgressView("Загружаю каталог").font(.footnote)
                        .padding(12).background(paper.color, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.top, 12).allowsHitTesting(false)
                } else if let notice = browser.notice {
                    HStack {
                        Text(notice).font(.footnote)
                        Button { browser.notice = nil } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.accessibilityLabel("Скрыть подсказку")
                    }.padding(.leading, 14).frame(maxWidth: .infinity).background(paper.color)
                }
            }
        }
        .buttonStyle(.plain).foregroundStyle(paper.print)
        .onAppear {
            browser.selected = selected
            if browser.web.url == nil && !browser.loading { browser.open(ColoringSite.category("")) }
        }
        .onDisappear {
            browser.selected = nil
            browser.web.stopLoading()
            browser.loading = false
        }
    }

    private var guidance: some View {
        Text("Нажмите PDF A4 или PDF Letter, чтобы добавить лист.")
    }
    private var credit: some View {
        Text("Printable Coloring Pages").fixedSize()
    }
    private func search() {
        editing = false
        let term = ColoringSite.term(query)
        browser.open(term.isEmpty ? ColoringSite.category("") : ColoringSite.search(term))
    }
}

private enum ColoringSite {
    static let categories = [
        ("Все разделы",""), ("Для взрослых","adult-relaxation"), ("Мандалы","mandalas"),
        ("Природа","nature"), ("Животные","animals"), ("Цветы","flowers"),
        ("Фэнтези","fantasy"), ("Узоры","patterns"), ("Океан","ocean"), ("Космос","space")
    ]
    private static let host = "printablecoloringpages.ai"

    static func category(_ slug: String) -> URL {
        address("/coloring-pages/" + (slug.isEmpty ? "" : slug + "/"))
    }

    static func search(_ term: String) -> URL {
        address("/search/", query: [URLQueryItem(name: "q", value: term)])
    }

    private static func address(_ path: String, query: [URLQueryItem] = []) -> URL {
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.path = path
        url.queryItems = [URLQueryItem(name: "lang", value: "ru")] + query
        // The host and the paths are internal constants, search is a query item.
        return url.url!
    }

    private static func trusted(_ url: URL) -> URLComponents? {
        guard url.absoluteString.utf8.count <= 2500,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == host,
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              !parts.percentEncodedPath.contains("%"), !parts.path.contains("\\"),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        return parts
    }

    static func sheetID(_ url: URL) -> String? {
        guard let parts = trusted(url), parts.query == nil, parts.fragment == nil else { return nil }
        let path = parts.path.components(separatedBy: "/")
        guard path.count == 5, path[0].isEmpty, path[1] == "static", path[2] == "pages",
              path[3].range(of: #"^[a-z0-9][a-z0-9_-]{0,159}$"#, options: .regularExpression) != nil,
              path[4] == path[3] + "-a4.pdf" || path[4] == path[3] + "-letter.pdf" else { return nil }
        return path[3]
    }

    static func allowedPage(_ url: URL) -> Bool {
        guard let parts = trusted(url) else { return false }
        let path = parts.path
        if ["/search/", "/license/", "/how-to-print-coloring-pages/"].contains(path) { return true }
        return path.range(of: #"^/coloring-(?:pages|page)/(?:[a-zA-Z0-9_-]+/){0,4}$"#, options: .regularExpression) != nil
    }

    // The site localizes navigation but indexes the original English subjects.
    // Translate known keywords locally and leave unfamiliar search terms intact.
    private static let terms = [
        "мандала":"mandala", "мандалы":"mandala", "узор":"pattern", "узоры":"pattern",
        "антистресс":"anti stress", "для взрослых":"adult", "сердце":"heart", "дракон":"dragon",
        "драконы":"dragon", "фея":"fairy", "замок":"castle", "единорог":"unicorn", "русалка":"mermaid",
        "кошка":"cat", "кот":"cat", "коты":"cat", "кошки":"cat", "котёнок":"kitten", "котенок":"kitten",
        "щенок":"puppy", "собака":"dog", "лошадь":"horse", "волк":"wolf", "лиса":"fox", "сова":"owl",
        "медведь":"bear", "бабочка":"butterfly", "птица":"bird", "птицы":"bird", "слон":"elephant",
        "тигр":"tiger", "лев":"lion", "панда":"panda", "олень":"deer", "дельфин":"dolphin", "рыба":"fish",
        "цветы":"flower", "цветок":"flower", "роза":"rose", "пион":"peony", "лотос":"lotus", "букет":"bouquet",
        "сакура":"cherry blossom", "сад":"garden", "лес":"forest", "дерево":"tree", "горы":"mountain",
        "вода":"water", "водопад":"waterfall", "море":"ocean", "океан":"ocean", "закат":"sunset",
        "космос":"space", "луна":"moon", "солнце":"sun", "дом":"house", "город":"city", "книга":"book",
        "машина":"car", "самолёт":"airplane", "поезд":"train", "динозавр":"dinosaur", "зима":"winter",
        "лето":"summer", "осень":"autumn", "весна":"spring", "новый год":"new year", "рождество":"christmas"
    ]

    static func term(_ query: String) -> String {
        let text = String(query.prefix(120)).lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return terms[text] ?? text.split(separator: " ").map { terms[String($0)] ?? String($0) }.joined(separator: " ")
    }

    static func title(_ slug: String, in page: URL?, caption: String?) -> String {
        if page?.pathComponents == ["/", "coloring-page", slug], let caption,
           let first = caption.components(separatedBy: " Coloring Page").first, first != caption, !first.isEmpty {
            return String(first.prefix(100))
        }
        let words = slug.replacingOccurrences(of: #"-(?:[0-9a-f]{6,12}|[0-9]{1,5})$"#,
                                               with: "", options: .regularExpression)
        let text = words.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return String(text.prefix(1)).uppercased() + String(text.dropFirst().prefix(99))
    }
}

private struct PublisherCatalogView: UIViewRepresentable {
    let page: WKWebView
    func makeUIView(context: Context) -> WKWebView { page }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
private final class ColoringBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView
    var selected: ((URL,String) -> Void)?
    @Published var canGoBack = false
    @Published var category: String? = ""
    @Published var loading = false
    @Published var failure: String?
    @Published var notice: String?
    private var requested: URL?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = false
        web.scrollView.keyboardDismissMode = .onDrag
    }

    func open(_ url: URL) {
        guard ColoringSite.allowedPage(url) else { return }
        requested = url
        failure = nil
        notice = nil
        loading = true
        web.load(URLRequest(url: url, timeoutInterval: 24))
    }

    func retry() { open(requested ?? web.url ?? ColoringSite.category("")) }

    func back() {
        if web.canGoBack { web.goBack() }
        else { open(ColoringSite.category("")) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, action.request.httpMethod == "GET",
              action.targetFrame?.isMainFrame != false else {
            decisionHandler(.cancel)
            return
        }
        if let slug = ColoringSite.sheetID(url) {
            decisionHandler(.cancel)
            // Some WebKit releases mark an HTML download link as a download
            // action. Both routes open InkMind's confirmation before any PDF IO.
            guard action.sourceFrame.isMainFrame, let page = webView.url,
                  ColoringSite.allowedPage(page),
                  action.navigationType == .linkActivated || action.shouldPerformDownload else { return }
            let title = ColoringSite.title(slug, in: webView.url, caption: webView.title)
            selected?(url,title)
            return
        }
        guard ColoringSite.allowedPage(url), !action.shouldPerformDownload else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated {
                notice = "В каталоге доступны раскраски. Чтобы добавить лист, нажмите PDF A4 или PDF Letter."
            }
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { open(url) }
            return
        }
        requested = url
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame, let http = response.response as? HTTPURLResponse,
              let url = http.url, ColoringSite.allowedPage(url), http.mimeType == "text/html",
              (200..<300).contains(http.statusCode) else {
            decisionHandler(.cancel)
            if response.isForMainFrame { failed() }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
        notice = nil
        loading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        canGoBack = webView.canGoBack
        let path = webView.url?.pathComponents ?? []
        category = path.count >= 2 && path[1] == "coloring-pages" ? (path.count > 2 ? path[2] : "") : nil
    }

    private func failed() {
        loading = false
        canGoBack = web.canGoBack
        failure = "Не удалось открыть каталог. Проверьте соединение или откройте «Мои листы»."
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }
}
