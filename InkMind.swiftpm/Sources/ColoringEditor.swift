import SwiftUI
import Photos
import UniformTypeIdentifiers

// Keep one committed stroke snapshot while the user is drawing the next one.
// The mutable raster never crosses into the writer.
private struct ColoringSnapshot: Sendable {
    let revision:Int
    let width:Int
    let height:Int
    let paint:[UInt32]
}

private actor ColoringWriter {
    private var written = 0
    func store(_ snapshot:ColoringSnapshot, sheet:ColoringSheet) throws {
        guard snapshot.revision > written else { return }
        try ColoringFiles.store(sheet,paint:snapshot.paint,width:snapshot.width,height:snapshot.height)
        written = snapshot.revision
    }
}

struct ColoringEditor: View {
    let sheet:ColoringSheet
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("coloring.clip") private var clipped = true
    @AppStorage("coloring.pencilOnly") private var pencilOnly = false
    @State private var raster:ColoringRaster?
    @State private var openError:String?
    @State private var writer = ColoringWriter()
    @State private var revision = 0
    @State private var pending:ColoringSnapshot?
    @State private var closing = false
    @State private var saveError:String?
    @State private var confirmingClear = false
    @State private var command = ColoringCommand.fit
    @State private var commandID = 0
    @State private var zoom = 1.0
    @State private var tool = ColoringTool.fill
    @State private var radius = 16.0
    @State private var opacity = 0.9
    @State private var color:UInt32 = 0
    @State private var controls = false
    @State private var completed = 0
    @State private var hint:Int?
    @State private var message = ""
    @State private var messageID = 0
    @State private var exporting = false
    @State private var pickingFile = false
    @State private var png:PNGFile?
    @State private var exportError:String?

    private var palette:[UInt32] { ColoringPalette.colors(sheet.palette,mono:InkMode.active) }
    private var numbered:Bool { sheet.numbered && !(raster?.numberRegions.isEmpty ?? true) }
    private var drawing:Bool { !numbered && [ColoringTool.pencil,.brush,.eraser].contains(tool) }
    private var progress:String {
        guard let raster else { return "" }
        let percent = Int(raster.coloredFraction*100)
        return numbered ? "\(completed) из \(raster.numberRegions.count)" : "Закрашено \(percent)%"
    }

    var body:some View {
        VStack(spacing:0) {
            header
            Hairline()
            if let raster {
                canvas(raster)
                Hairline()
                tools
                swatches.padding(.bottom,8)
            } else if let openError {
                ContentUnavailableView("Лист не открылся",systemImage:"doc.badge.ellipsis",description:Text(openError))
            } else {
                ProgressView(sheet.numbered ? "Расставляю номера…" : "Готовлю лист…")
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .buttonStyle(.plain)
        .printed(on:paper)
        .disabled(closing || exporting)
        .interactiveDismissDisabled()
        .task { await load() }
        .task(id:revision) {
            guard pending != nil else { return }
            do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
            await flush()
        }
        .task(id:messageID) {
            do { try await Task.sleep(for:.seconds(4)) } catch { return }
            message = ""
            hint = nil
        }
        .onChange(of:phase) { _,state in
            if state != .active, pending != nil { Task { await flush() } }
        }
        .onDisappear {
            if let pending { Task { try? await writer.store(pending,sheet:sheet) } }
        }
        .confirmationDialog("Убрать все краски с листа?",isPresented:$confirmingClear,titleVisibility:.visible) {
            Button("Очистить лист",role:.destructive) { issue(.clear) }
            Button("Отмена",role:.cancel) {}
        }
        .alert("Не удалось сохранить раскраску",isPresented:Binding(get:{saveError != nil},set:{if !$0 { saveError=nil }})) {
            Button("Повторить") { Task { await flush() } }
            Button("Выйти без сохранения",role:.destructive) { pending = nil; dismiss() }
            Button("Остаться",role:.cancel) {}
        } message:{ Text(saveError ?? "") }
        .alert("Не удалось экспортировать рисунок",isPresented:Binding(get:{exportError != nil},set:{if !$0 { exportError=nil }})) {
            Button("Закрыть") {}
        } message:{ Text(exportError ?? "") }
        .fileExporter(isPresented:$pickingFile,document:png,contentType:.png,
                      defaultFilename:sheet.title.replacingOccurrences(of:"/",with:"-")) { result in
            png = nil
            switch result {
            case .success: inform("PNG сохранён в «Файлы»")
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { exportError = error.localizedDescription }
            }
        }
    }

    private var header:some View {
        HStack(spacing:2) {
            Button(action:close) { icon("chevron.left") }.accessibilityLabel("Сохранить и закрыть")
            VStack(alignment:.leading,spacing:3) {
                Text(sheet.title).font(.system(.title3,design:.serif).bold()).lineLimit(1)
                if raster != nil {
                    Text("\(progress) · \(pending == nil ? "Сохранено" : "Сохранение…")")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if raster != nil {
                Button { issue(.undo) } label: { icon("arrow.uturn.backward") }
                    .disabled(raster?.canUndo != true).accessibilityLabel("Отменить")
                Button { issue(.redo) } label: { icon("arrow.uturn.forward") }
                    .disabled(raster?.canRedo != true).accessibilityLabel("Вернуть")
                if closing || exporting { ProgressView().frame(width:44) }
                else {
                    Menu {
                        Button("PNG в «Файлы»",systemImage:"folder") { export(photo:false) }
                        if Bundle.main.object(forInfoDictionaryKey:"NSPhotoLibraryAddUsageDescription") != nil {
                            Button("Сохранить в «Фото»",systemImage:"photo") { export(photo:true) }
                        }
                        Divider()
                        Button("Очистить лист",systemImage:"trash",role:.destructive) { confirmingClear = true }
                            .disabled(raster?.isEmpty != false)
                    } label: { icon("ellipsis.circle") }
                    .accessibilityLabel("Экспорт и очистка")
                }
            }
        }.padding(.horizontal,10).padding(.vertical,7)
    }

    private func canvas(_ model:ColoringRaster) -> some View {
        ColoringCanvas(raster:model,tool:tool,color:color,radius:radius,opacity:opacity,
                       clipped:clipped,pencilOnly:pencilOnly,command:command,commandID:commandID,
                       numbers:numbered ? palette : [],hint:wrongNumber,changed:changed,sampled:sample,
                       zoomed:{ zoom = $0 })
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .overlay(alignment:.bottom) {
                if !message.isEmpty {
                    Text(message).multilineTextAlignment(.center).font(.callout.weight(.medium))
                        .padding(.horizontal,17).padding(.vertical,10)
                        .foregroundStyle(paper.color).background(paper.print,in:Capsule())
                        .padding(12).allowsHitTesting(false)
                }
            }
    }

    private func icon(_ name:String) -> some View {
        Image(systemName:name).font(.system(size:19,weight:.medium))
            .frame(width:44,height:44).contentShape(Rectangle())
    }

    private func instrument(_ item:ColoringTool,_ name:String,_ symbol:String) -> some View {
        Button {
            tool = item
            inform(name)
        } label: {
            icon(symbol)
                .foregroundStyle(item == tool ? paper.color:paper.print)
                .background(item == tool ? paper.print:.clear,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:11))
        }.accessibilityLabel(name).accessibilityAddTraits(item == tool ? .isSelected:[])
    }

    private var tools:some View {
        ViewThatFits(in:.horizontal) {
            toolbar
            ScrollView(.horizontal,showsIndicators:false) { toolbar }
        }.padding(.vertical,7)
    }

    private var toolbar:some View {
        HStack(spacing:4) {
            instrument(.fill,"Заливка","drop.fill")
            if !numbered {
                instrument(.pencil,"Карандаш","pencil")
                instrument(.brush,"Кисть","paintbrush.pointed")
                instrument(.eyedropper,"Пипетка","eyedropper")
            }
            instrument(.eraser,"Ластик","eraser")
            if !numbered && !InkMode.active {
                ColorPicker("Свой цвет",selection:customColor,supportsOpacity:false)
                    .labelsHidden().frame(width:44,height:44)
            }
            Divider().frame(height:24).padding(.horizontal,5)
            Button { controls = true } label: {
                icon(pencilOnly ? "applepencil" : "slider.horizontal.3")
            }.accessibilityLabel("Настроить инструмент")
                .popover(isPresented:$controls) { settings.presentationCompactAdaptation(.popover) }
            Button { issue(.fit) } label: {
                HStack(spacing:6) {
                    Image(systemName:"arrow.down.right.and.arrow.up.left")
                    Text("\(Int((zoom*100).rounded()))%").monospacedDigit()
                }.font(.subheadline.weight(.medium)).fixedSize().padding(.horizontal,10).frame(height:44)
                    .background(paper.print.opacity(0.06),in:Capsule())
            }.accessibilityLabel("Вписать лист в экран")
        }.padding(.horizontal,8)
    }

    private var settings:some View {
        VStack(alignment:.leading,spacing:17) {
            Text("Инструменты").font(.system(.title2,design:.serif).bold())
            if drawing {
                Text("Толщина · \(Int(radius*2)) пикс.")
                Slider(value:$radius,in:1...95,step:1).accessibilityLabel("Толщина")
                if tool != .eraser {
                    Text("Плотность · \(Int((opacity*100).rounded()))%")
                    Slider(value:$opacity,in:0.1...1,step:0.05).accessibilityLabel("Плотность")
                }
                Toggle("Внутри контура",isOn:$clipped)
            }
            Toggle("Только Apple Pencil",isOn:$pencilOnly)
            Text("Двумя пальцами можно двигать и приближать лист.")
                .font(.footnote).foregroundStyle(.secondary)
            if numbered {
                Text("Выберите номер и коснитесь области с такой же цифрой. Приблизьте рисунок, чтобы увидеть мелкие номера.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(20).frame(width:290).printed(on:paper)
    }

    private var swatches:some View {
        ViewThatFits(in:.horizontal) {
            row(0..<palette.count)
            VStack(spacing:1) { row(0..<(palette.count/2)); row((palette.count/2)..<palette.count) }
            ScrollView(.horizontal,showsIndicators:false) { row(0..<palette.count) }
        }
    }

    private func row(_ range:Range<Int>) -> some View {
        let values = palette
        return HStack(spacing:2) {
            ForEach(range,id:\.self) { i in
                swatch(values[i],i+1)
            }
        }.fixedSize()
    }

    private func swatch(_ value:UInt32,_ number:Int) -> some View {
        let bright = luminance(value) > 149
        let selected = value == color && tool != .eraser
        return Button {
            pick(value)
        } label: {
            ZStack {
                Circle().fill(ColoringPalette.tint(value)).frame(width:36,height:36)
                    .overlay(Circle().stroke(.black.opacity(0.12)))
                if numbered {
                    Text("\(number)").font(.system(size:16,weight:.semibold,design:.rounded))
                        .foregroundStyle(bright ? Color.black:Color.white)
                }
                if selected { Circle().stroke(paper.print,lineWidth:2).padding(1) }
                if hint == number { Circle().stroke(paper.print,style:StrokeStyle(lineWidth:2.5,dash:[3,3])).padding(1) }
            }.frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel("Цвет \(number)").accessibilityAddTraits(selected ? .isSelected:[])
    }

    private var customColor:Binding<Color> {
        Binding(get:{ ColoringPalette.tint(color) },set:{ value in
            var r:CGFloat = 0, g:CGFloat = 0, b:CGFloat = 0, a:CGFloat = 0
            guard UIColor(value).getRed(&r,green:&g,blue:&b,alpha:&a) else { return }
            func byte(_ c:CGFloat) -> UInt32 { UInt32((max(0,min(1,c))*255).rounded()) }
            pick(0xff000000 | byte(r) | (byte(g)<<8) | (byte(b)<<16))
        })
    }

    private func pick(_ value:UInt32) {
        color = value
        if tool == .eraser || tool == .eyedropper { tool = .fill }
        message = ""
        hint = nil
    }

    private func luminance(_ value:UInt32) -> UInt32 {
        let red = value & 255
        let green = (value >> 8) & 255
        let blue = (value >> 16) & 255
        return (red*30 + green*59 + blue*11)/100
    }

    private func sample(_ value:UInt32) {
        if InkMode.active {
            pick(0xff000000 | luminance(value)*0x010101)
        } else { pick(value) }
        inform("Цвет выбран")
    }

    private func issue(_ next:ColoringCommand) {
        command = next
        commandID += 1
    }

    private func inform(_ text:String) {
        hint = nil
        message = text
        messageID += 1
    }

    private func wrongNumber(_ n:Int) {
        inform(n > 0 ? "Для этой области нужен цвет № \(n)" : "Коснитесь внутри контура")
        hint = n
    }

    private func count(_ model:ColoringRaster) {
        if sheet.numbered {
            completed = model.numberRegions.reduce(0) { $0 + (model.isColored($1) ? 1:0) }
        }
    }

    private func load() async {
        guard raster == nil else { return }
        let item = sheet
        let worker = Task.detached(priority:.userInitiated) { try ColoringFiles.open(item) }
        do {
            let model = try await withTaskCancellationHandler(operation:{ try await worker.value },onCancel:{ worker.cancel() })
            try Task.checkCancellation()
            color = palette[0]
            count(model)
            raster = model
            if pencilOnly { inform("Рисование только Apple Pencil") }
            else if sheet.numbered && model.numberRegions.isEmpty { inform("Нет областей для номеров. Доступно свободное рисование.") }
            else { inform(numbered ? "Выберите цвет и коснитесь его номера" : "Двумя пальцами можно приблизить лист") }
        } catch { if !Task.isCancelled { openError = error.localizedDescription } }
    }

    private func changed() {
        guard let raster else { return }
        revision += 1
        pending = ColoringSnapshot(revision:revision,width:raster.width,height:raster.height,paint:raster.paint)
        let before = completed
        count(raster)
        message = ""
        hint = nil
        if numbered && completed > before && completed == raster.numberRegions.count {
            inform("Все номера закрашены!")
        }
    }

    private func flush() async {
        guard let snapshot = pending else { return }
        do {
            try await writer.store(snapshot,sheet:sheet)
            if revision == snapshot.revision { pending = nil; saveError = nil }
        } catch {
            if revision == snapshot.revision { saveError = error.localizedDescription }
        }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        Task {
            await Task.yield()
            await flush()
            if pending == nil { dismiss() }
            else { closing = false }
        }
    }

    private func export(photo:Bool) {
        guard let raster, !exporting else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let pixels = raster.rendered(), w = raster.width, h = raster.height
                let data = try await Task.detached(priority:.userInitiated) {
                    try ColoringFiles.png(ColoringFiles.image(pixels,width:w,height:h))
                }.value
                if photo {
                    let access = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
                    guard access == .authorized || access == .limited else {
                        exportError = "Разрешите InkMind добавлять снимки в настройках iPad или сохраните PNG в «Файлы»."
                        return
                    }
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetCreationRequest.forAsset().addResource(with:.photo,data:data,options:nil)
                    }
                    inform("Рисунок добавлен в «Фото»")
                } else {
                    png = PNGFile(data)
                    pickingFile = true
                }
            } catch { exportError = error.localizedDescription }
        }
    }
}
