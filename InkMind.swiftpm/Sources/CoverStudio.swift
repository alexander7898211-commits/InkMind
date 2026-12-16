import SwiftUI
import PhotosUI
import PencilKit
import ImageIO

struct LocalPicture: View {
    let title:String
    var use:(UIImage)->Void
    @State private var item: PhotosPickerItem?
    @State private var error = false
    var body: some View {
        PhotosPicker(selection:$item,matching:.images) { Label(title,systemImage:"photo") }
            .task(id:item) {
                guard let selected = item else { return }
                let data = try? await selected.loadTransferable(type:Data.self)
                if Task.isCancelled { return }
                let image = await Task.detached(priority:.userInitiated) { () -> UIImage? in
                    let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                        kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1600]
                    guard let data, let source = CGImageSourceCreateWithData(data as CFData,nil),
                          let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
                    return UIImage(cgImage:cg)
                }.value
                if !Task.isCancelled {
                    if let image { use(image) } else { error = true }
                    item = nil
                }
            }
            .alert("Не удалось открыть фото",isPresented:$error) { Button("Закрыть"){} }
    }
}

struct CoverStudio:View {
    let book:Book
    let changed:()->Void
    @AppStorage("paper") private var paper = Paper.paper
    @Environment(\.dismiss) private var dismiss
    @State private var photo:UIImage?
    @State private var sticker:UIImage?
    @State private var cx = 0.5
    @State private var cy = 0.52
    @State private var scale = 0.5
    @State private var drawing = false
    @State private var reset = false
    @State private var problem = ""
    private var cover: some View {
        ZStack {
            if let photo {
                Image(uiImage:photo).resizable().scaledToFill().frame(width:280,height:400)
            } else {
                Cover(book:book,original:reset,editing:true).frame(width:280,height:400)
            }
            if let sticker {
                Image(uiImage:sticker).resizable().scaledToFit().frame(width:280*scale,height:370*scale)
                    .position(x:280*cx,y:400*cy)
            }
        }.frame(width:280,height:400).background(paper.color).clipped()
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:18) {
                    cover.shadow(color:.black.opacity(0.18),radius:12,y:6)
                        .gesture(DragGesture(minimumDistance:0).onChanged {
                            cx = min(0.98,max(0.02,$0.location.x / 280))
                            cy = min(0.98,max(0.02,$0.location.y / 400))
                        })
                    if sticker != nil {
                        Text("Перетащите рисунок по обложке").font(.caption)
                        HStack { Text("Размер"); Slider(value:$scale,in:0.1...1); Button("Убрать"){ sticker=nil } }
                    }
                    HStack {
                        LocalPicture(title:"Фото"){ photo=$0 }
                        Button("Стикер или скетч"){ drawing=true }
                    }.buttonStyle(.bordered)
                    Button("Вернуть исходную обложку"){ reset=true; photo=nil; sticker=nil }
                    if !problem.isEmpty { Text(problem) }
                }.padding(24)
            }.navigationTitle("Обложка").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction){ Button("Отмена"){dismiss()} }
                    ToolbarItem(placement:.confirmationAction){ Button("Готово"){save()} }
                }
        }.printed(on:paper)
            .sheet(isPresented:$drawing) {
                StickerEditor(mark:nil,title:"На обложку",save:{ data in
                    if let sketch = try? PKDrawing(data:data) {
                        sticker = SketchRenderer.image(sketch,limit:1150,paper:false)
                    } else { sticker = UIImage(data:data) }
                },remove:{})
            }
    }
    private func save() {
        do {
            if photo != nil || sticker != nil {
                let renderer = ImageRenderer(content:cover)
                renderer.scale = 3
                guard let data = renderer.uiImage?.jpegData(compressionQuality:0.89) else { problem="Не удалось создать обложку";return }
                try data.write(to:book.customCover,options:.atomic)
            } else if reset && FileManager.default.fileExists(atPath:book.customCover.path) {
                try FileManager.default.removeItem(at:book.customCover)
            }
            changed();dismiss()
        } catch { problem=error.localizedDescription }
    }
}
