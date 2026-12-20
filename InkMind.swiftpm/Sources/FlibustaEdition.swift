import SwiftUI

private extension EditionIllustrations {
    var title: String {
        switch self {
        case .listed, .inPreview: return "С иллюстрациями"
        case .absent, .textOnly: return "Без иллюстраций"
        case .unknown, .inconclusive: return "Иллюстрации не указаны"
        }
    }

    var symbol: String {
        switch self {
        case .listed, .inPreview: return "photo"
        case .absent, .textOnly: return "text.alignleft"
        case .unknown, .inconclusive: return "questionmark.circle"
        }
    }

    var explanation: String {
        switch self {
        case .inPreview: return "В тексте онлайн-версии найден рисунок. Состав файлов разных форматов может отличаться."
        case .listed, .absent: return "По описанию этого издания в каталоге."
        case .textOnly: return "В TXT сохраняется только текст."
        case .unknown: return "В каталоге нет сведений о рисунках внутри книги."
        case .inconclusive: return "В начале книги рисунки не найдены. Они могут быть дальше."
        }
    }
}

private struct IllustrationBadge: View {
    let status: EditionIllustrations
    let paper: Paper
    var body: some View {
        let short = status == .unknown || status == .inconclusive ? "Иллюстрации" : status.title
        HStack(spacing:4) {
            Image(systemName:status.symbol)
            Text(short)
        }
        .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal,7).padding(.vertical,5)
        .foregroundStyle(status.hasArt ? paper.color : paper.print)
        .background((status.hasArt ? paper.print : paper.color).opacity(0.97),in:RoundedRectangle(cornerRadius:4))
        .overlay(RoundedRectangle(cornerRadius:4).stroke(paper.print.opacity(0.16),lineWidth:0.6))
        .padding(5).accessibilityElement(children:.ignore).accessibilityLabel(status.title)
        .allowsHitTesting(false)
    }
}

private struct EditionCover: View {
    let item: OPDSBook
    let paper: Paper
    let accent: Color
    var canLoad = true
    @State private var displayed: (url:URL,image:UIImage)?

    private var artwork: UIImage? {
        if let displayed, displayed.url == item.cover { return displayed.image }
        return OPDSArtwork.cached(item.cover)
    }

    var body: some View {
        Color.clear.aspectRatio(0.68,contentMode:.fit)
            .overlay {
                if let artwork {
                    Image(uiImage:artwork).resizable().scaledToFit().saturation(InkMode.active ? 0 : 1)
                } else {
                    ZStack {
                        paper.print.opacity(0.055)
                        Rectangle().stroke(accent.opacity(0.5),lineWidth:0.7).padding(6)
                        VStack(spacing:12) {
                            Image(systemName:"book.closed").font(.title2)
                            Text(item.title).font(.system(.subheadline,design:.serif).bold())
                                .lineLimit(4).multilineTextAlignment(.center)
                            Rectangle().frame(width:24,height:1)
                            Text(item.author).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                        }.padding(.horizontal,13).foregroundStyle(accent)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius:3))
            .shadow(color:.black.opacity(InkMode.active ? 0 : 0.15),radius:3,x:1,y:3)
            .accessibilityHidden(true)
            .task(id:canLoad ? item.cover : nil) {
                guard canLoad else { return }
                if displayed?.url != item.cover { displayed = nil }
                guard let url = item.cover, displayed == nil,
                      let image = await OPDSArtwork.thumbnail(url), !Task.isCancelled else { return }
                displayed = (url,image)
            }
            .onDisappear { displayed = nil }
    }
}

private struct SaveEdition: View {
    let item: OPDSBook
    let paper: Paper
    let accent: Color
    @ObservedObject var discovery: FlibustaDiscovery
    var compact = false

    var body: some View {
        let saved = discovery.saved.contains { $0.id == item.id }
        let title = saved ? "Убрать из отложенных" : "Отложить"
        return Button { discovery.toggle(item) } label: {
            HStack(spacing:6) {
                Image(systemName:saved ? "heart.fill" : "heart")
                    .font(.subheadline.weight(.semibold))
                    .frame(width:32,height:32)
                    .background(paper.color.opacity(0.96),in:Circle())
                if !compact { Text(saved ? "Отложено" : "Отложить").font(.subheadline) }
            }.foregroundStyle(accent).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
}

struct EditionTile: View {
    let item: OPDSBook
    let paper: Paper
    let accent: Color
    @ObservedObject var library: Library
    @ObservedObject var store: FlibustaStore
    @ObservedObject var discovery: FlibustaDiscovery
    let canLoad: Bool
    let show: (OPDSBook) -> Void
    let read: (Book) -> Void
    @State private var details: OPDSBook?

    private var book: OPDSBook {
        guard item.needsDetails, let details, details.id == item.id else { return item }
        return details
    }

    var body: some View {
        let edition = book
        VStack(alignment:.leading,spacing:4) {
            Button { show(edition) } label: {
                VStack(alignment:.leading,spacing:7) {
                    EditionCover(item:edition,paper:paper,accent:accent,canLoad:canLoad)
                        .overlay(alignment:.bottomLeading) {
                            IllustrationBadge(status:store.pictureStatus(edition),paper:paper)
                        }
                    Text(edition.title).font(.system(.subheadline,design:.serif).bold()).lineLimit(2,reservesSpace:true)
                    Text(edition.author.isEmpty ? edition.genre : edition.author)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1,reservesSpace:true)
                }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
                    .contentShape(Rectangle())
            }.overlay(alignment:.topTrailing) {
                SaveEdition(item:edition,paper:paper,accent:accent,discovery:discovery,compact:true)
            }
            HStack(spacing:5) {
                if let local = library.books.first(where:{$0.catalogSource == item.sourceID}) {
                    Button { read(local) } label: { Label("Читать",systemImage:"book.fill") }
                } else if store.active?.id == item.id {
                    EditionDownloadProgress(state:store.transferState,accent:accent)
                        .layoutPriority(1)
                } else if let file = edition.formats.first {
                    Button {
                        store.download(edition,format:file,into:library)
                    } label: {
                        Label(file.external ? "В «Файлы»" : file.label,systemImage:"arrow.down.circle")
                    }.disabled(store.active != nil)
                } else {
                    Button("Подробнее") { show(edition) }
                }
                Spacer(minLength:0)
            }.font(.caption.weight(.medium)).foregroundStyle(accent).frame(minHeight:38)
        }
        // Search results on the website contain titles before covers and formats.
        // Only fetch details for tiles that stay onscreen after a scroll.
        .task(id:canLoad && item.needsDetails ? item.id : nil,priority:.utility) {
            guard canLoad, edition.needsDetails else { return }
            guard !Task.isCancelled,
                  let result = try? await FlibustaClient.tileDetails(item),
                  !Task.isCancelled, result.id == item.id else { return }
            details = result
        }
    }
}

struct FlibustaEdition: View {
    let item: OPDSBook
    let paper: Paper
    let accent: Color
    @ObservedObject var library: Library
    @ObservedObject var store: FlibustaStore
    @ObservedObject var discovery: FlibustaDiscovery
    let close: () -> Void
    let read: (Book) -> Void
    let series: (String, URL) -> Void
    @State private var details: OPDSBook?
    @State private var failure: String?
    @State private var attempt = UUID()
    @State private var checking = false
    @State private var previewFailed = false
    @State private var previewAttempt = 0
    private var book: OPDSBook { details ?? item }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button(action:close) { Label("К каталогу",systemImage:"chevron.left").font(.subheadline.bold()) }
                Spacer()
                SaveEdition(item:book,paper:paper,accent:accent,discovery:discovery)
            }.padding(.horizontal,22).padding(.vertical,4)
            Hairline()
            ScrollView {
                VStack(alignment:.leading,spacing:23) {
                    ViewThatFits(in:.horizontal) {
                        HStack(alignment:.top,spacing:28) {
                            cover.frame(width:210)
                            information.frame(minWidth:310)
                        }
                        VStack(alignment:.leading,spacing:18) {
                            cover.frame(width:170).frame(maxWidth:.infinity)
                            information
                        }
                    }
                    if !book.blurb.isEmpty {
                        Hairline()
                        Text("О книге").font(.system(.title2,design:.serif).bold())
                        Text(book.blurb).font(.system(.body,design:.serif)).lineSpacing(5)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Hairline()
                    FlibustaReviews(bookID:item.id,paper:paper,accent:accent)
                }.frame(maxWidth:860,alignment:.leading).padding(24).frame(maxWidth:.infinity)
            }
        }
        .task(id:store.active == nil ? attempt : nil) {
            guard store.active == nil, book.needsDetails else { return }
            failure = nil
            do {
                let more = try await FlibustaClient.details(item)
                if !Task.isCancelled { details = more }
            } catch {
                if !Task.isCancelled { failure = FlibustaStore.message(error) }
            }
        }
        .task(id:PictureRequest(needsDetails:book.needsDetails, retry:previewAttempt, paused:store.active != nil)) {
            let edition = book
            guard !edition.needsDetails, store.active == nil else { checking = false; return }
            previewFailed = false
            checking = store.pictureStatus(edition) == .unknown &&
                (edition.links[.fb2] != nil || edition.links[.epub] != nil)
            do { try await store.inspectPictures(edition) }
            catch { if !Task.isCancelled { previewFailed = true } }
            if !Task.isCancelled { checking = false }
        }
    }

    private struct PictureRequest: Equatable {
        let needsDetails: Bool
        let retry: Int
        let paused: Bool
    }

    private var illustrationInfo: some View {
        let status = store.pictureStatus(book)
        return VStack(alignment:.leading,spacing:5) {
            if checking {
                HStack(spacing:9) {
                    ProgressView().controlSize(.small)
                    Text("Проверяю иллюстрации…")
                }
            } else {
                Label(status.title,systemImage:status.symbol)
                    .fontWeight(.semibold).foregroundStyle(status.hasArt ? accent : paper.print)
                if previewFailed {
                    Text("Не удалось проверить фрагмент книги.").foregroundStyle(.secondary)
                    Button("Проверить ещё раз") { previewAttempt += 1 }
                        .foregroundStyle(accent).frame(minHeight:44)
                } else {
                    Text(status.explanation).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
        }.font(.subheadline)
    }

    private var cover: some View { EditionCover(item:book,paper:paper,accent:accent,canLoad:store.active == nil) }

    private var information: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(book.title).font(.system(.largeTitle,design:.serif).bold()).fixedSize(horizontal:false,vertical:true)
            if !book.author.isEmpty { Text(book.author).font(.headline).foregroundStyle(accent) }
            if !book.series.isEmpty {
                if let link = book.seriesURL {
                    Button { series(book.series,link) } label: {
                        Label(book.series,systemImage:"books.vertical").multilineTextAlignment(.leading)
                    }.foregroundStyle(accent)
                } else { Text(book.series).font(.subheadline) }
            }
            let metadata = [book.genre,book.year,book.language.uppercased()].filter{!$0.isEmpty}.joined(separator:" · ")
            if !metadata.isEmpty { Text(metadata).font(.subheadline).foregroundStyle(.secondary) }
            if let day = book.addedDay ?? item.addedDay {
                Label("В каталоге · \(DatedEditions.label(for:day))",systemImage:"calendar").font(.subheadline)
            }
            if !book.needsDetails || failure != nil || store.pictureStatus(book) != .unknown {
                illustrationInfo
            }
            actions
            if book.needsDetails {
                if let failure {
                    Text(failure).font(.subheadline).foregroundStyle(.secondary)
                    Button("Повторить") { attempt = UUID() }.foregroundStyle(accent).frame(minHeight:44)
                } else {
                    ProgressView(book.formats.isEmpty ? "Получаю форматы" : "Загружаю описание")
                        .font(.subheadline)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private var actions: some View {
        if let local = library.books.first(where:{$0.catalogSource == item.sourceID}) {
            Button { read(local) } label: {
                Label("Читать · \(local.format)",systemImage:"book.fill")
                    .font(.headline).foregroundStyle(accent).frame(minHeight:44)
            }
        } else if store.active?.id == item.id {
            VStack(alignment:.leading,spacing:9) {
                Text(store.phase).font(.subheadline.bold())
                EditionDownloadProgress(state:store.transferState,accent:accent)
            }
            .padding(.horizontal,16).padding(.vertical,12)
            .frame(maxWidth:350,alignment:.leading)
            .background(accent.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
        } else if let first = book.formats.first {
            VStack(alignment:.leading,spacing:12) {
                Button { store.download(book,format:first,into:library) } label: {
                    Label(first.external ? "\(first.label) в «Файлы»" : "Скачать \(first.label)",
                          systemImage:"arrow.down.circle")
                        .font(.headline).padding(.horizontal,20).frame(minHeight:50)
                        .foregroundStyle(paper.color).background(paper.print,in:RoundedRectangle(cornerRadius:7))
                }
                if book.formats.count > 1 {
                    Menu {
                        ForEach(book.formats,id:\.self) { format in
                            Button(format.external ? "\(format.label) в «Файлы»" : "\(format.label) в библиотеку") {
                                store.download(book,format:format,into:library)
                            }
                        }
                    } label: {
                        Label("Другие форматы",systemImage:"chevron.down").font(.subheadline.bold())
                            .foregroundStyle(accent).frame(minHeight:44)
                    }
                }
            }.disabled(store.active != nil)
        } else if !book.needsDetails { Text("Нет доступного файла").font(.footnote).foregroundStyle(.secondary) }
    }
}
