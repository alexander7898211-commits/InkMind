import SwiftUI
import PencilKit
#if canImport(MLKitDigitalInkRecognition) && canImport(MLKitCommon)
import MLKitDigitalInkRecognition
import MLKitCommon
#elseif !SWIFT_PACKAGE
#error("Build the InkMind workspace after installing the Digital Ink pods.")
#endif

@MainActor final class PenModels:ObservableObject {
    static let shared=PenModels()
    @Published private(set) var ready=Set<String>()
    @Published private(set) var pending:String?
    @Published private(set) var message=""
    @Published private(set) var reading=false
    static func name(_ code:String)->String {code=="en" ? "Английский":"Русский"}

    #if canImport(MLKitDigitalInkRecognition)
    static let supported=true
    private var models=[String:DigitalInkRecognitionModel]()
    private var engine:Any?
    private var language=""
    private var observers=[NSObjectProtocol]()
    private var transfer:Progress?
    private var timeout:Task<Void,Never>?
    private init(){
        let defaults=UserDefaults.standard
        if defaults.bool(forKey:"digitalInkInFlight"){
            defaults.removeObject(forKey:"digitalInkInFlight")
            defaults.set(false,forKey:"useDigitalInk")
            defaults.set(true,forKey:"inkInterrupted")
        }
        for code in ["ru","en"] {
            if let id=try? DigitalInkRecognitionModelIdentifier.from(languageTag:code) {
                models[code]=DigitalInkRecognitionModel(modelIdentifier:id)
            }
        }
        for name in [Notification.Name.mlkitModelDownloadDidSucceed,.mlkitModelDownloadDidFail] {
            let success=name == .mlkitModelDownloadDidSucceed
            let token=NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main){ [weak self] notification in
                guard let info=notification.userInfo,
                      let model=info.values.compactMap({$0 as? DigitalInkRecognitionModel}).first else{return}
                let code=model.modelIdentifier.languageSubtag
                Task{@MainActor in self?.complete(code,success:success)}
            }
            observers.append(token)
        }
        refresh()
    }
    func refresh(){
        var available=Set<String>()
        for (code,model) in models where ModelManager.modelManager().isModelDownloaded(model) {
            available.insert(code)
        }
        if ready != available {ready=available}
    }
    func download(_ code:String) {
        guard pending==nil,let model=models[code] else{return}
        refresh()
        guard !ready.contains(code) else{return}
        pending=code;message=""
        let conditions=ModelDownloadConditions(allowsCellularAccess:false,allowsBackgroundDownloading:true)
        transfer=ModelManager.modelManager().download(model,conditions:conditions)
        timeout=Task{@MainActor [weak self] in
            for _ in 0..<45 {
                do {try await Task.sleep(for:.seconds(2))}catch{return}
                guard let self,self.pending==code else{return}
                if ModelManager.modelManager().isModelDownloaded(model) {self.complete(code,success:true);return}
            }
            self?.transfer?.cancel()
            self?.complete(code,success:false)
        }
    }
    private func complete(_ code:String,success:Bool){
        refresh()
        guard pending==code else{return}
        timeout?.cancel();timeout=nil;transfer=nil;pending=nil
        message=(success || ready.contains(code)) ? "":"Не удалось загрузить модель. Проверьте Wi-Fi и повторите. Можно выбрать Apple."
    }
    func remove(_ code:String) {
        guard !reading,pending==nil,let model=models[code] else{return}
        if language==code {engine=nil;language=""}
        pending=code;message=""
        ModelManager.modelManager().deleteDownloadedModel(model){ [weak self] error in
            Task{@MainActor in
                self?.pending=nil;self?.refresh()
                self?.message=error==nil ? "":"Не удалось удалить модель."
            }
        }
    }

    private func recognize(_ lines:[PKStroke],code:String,context:PenContext,
                           dictionary:PenDictionary) async -> [String] {
        guard let model=models[code],ready.contains(code) else{return []}
        if language != code || engine==nil {
            engine=IMCreateReader(model)
            language=code
        }
        guard let engine else{return []}
        let groups=PenLines.groups(lines.map(\.renderBounds))
        guard groups.count<=120 else{return []}
        var variants=[[String]]()
        var prefix=context.prefix
        for group in groups {
            guard !Task.isCancelled else{return []}
            let strokes=group.map{lines[$0]}
            let rect=strokes.reduce(CGRect.null){$0.union($1.renderBounds)}
            guard let start=strokes.first?.path.creationDate,rect.width.isFinite,rect.height.isFinite else{return []}
            guard rect.width<100000,rect.height<100000,rect.minX.isFinite,rect.minY.isFinite else{return []}
            let pad=max(3,rect.height*0.15)
            var clock=0,ink=[MLKitDigitalInkRecognition.Stroke]()
            for stroke in strokes {
                let elapsed=stroke.path.creationDate.timeIntervalSince(start)
                var points=[StrokePoint]()
                for point in stroke.path {
                    let p=point.location.applying(stroke.transform)
                    let time=(elapsed+point.timeOffset)*1000
                    guard p.x.isFinite,p.y.isFinite,time.isFinite else{continue}
                    let x=p.x-rect.minX+pad,y=p.y-rect.minY+pad
                    guard x>=0,x<=rect.width+2*pad,y>=0,y<=rect.height+2*pad else{continue}
                    clock=max(clock+1,Int(max(0,min(time,3_600_000))))
                    points.append(StrokePoint(x:Float(x),y:Float(y),t:clock))
                }
                if !points.isEmpty {ink.append(MLKitDigitalInkRecognition.Stroke(points:points))}
            }
            guard !ink.isEmpty else{return []}
            let input=MLKitDigitalInkRecognition.Ink(strokes:ink)
            let raw:[String]=await withCheckedContinuation{continuation in
                IMTranscribe(engine,input,PenContext.sdkPrefix(prefix),Float(rect.width+2*pad),Float(rect.height+2*pad)){words in
                    continuation.resume(returning:words)
                }
            }
            guard !raw.isEmpty else {self.engine=nil;return []}
            let ranked=context.ranked(raw,dictionary:dictionary)
            // Do not return incomplete transcriptions if a line was missed.
            guard let best=ranked.first else{return []}
            variants.append(ranked)
            prefix=context.continuing(prefix,with:best)
        }
        return PenTranscripts.combine(variants)
    }
    func read(_ drawing:PKDrawing,code:String,context:PenContext,dictionary:PenDictionary) async -> [String] {
        refresh()
        guard !reading,ready.contains(code) else{return []}
        let strokes=drawing.strokes.filter{!$0.path.isEmpty && !$0.renderBounds.isNull}
            .sorted{$0.path.creationDate<$1.path.creationDate}
        guard !strokes.isEmpty,strokes.count<=3000,strokes.reduce(0,{$0+$1.path.count})<=120000 else{return []}
        reading=true
        let defaults=UserDefaults.standard
        defaults.set(true,forKey:"digitalInkInFlight")
        defer{reading=false;defaults.removeObject(forKey:"digitalInkInFlight")}
        return await recognize(strokes,code:code,context:context,dictionary:dictionary)
    }
    #else
    // Swift Playgrounds cannot install CocoaPods. The signed iPad build requires ML Kit.
    static let supported=false
    func refresh(){}
    func download(_ code:String){}
    func remove(_ code:String){}
    func read(_ drawing:PKDrawing,code:String,context:PenContext,dictionary:PenDictionary) async -> [String] {[]}
    #endif
}
