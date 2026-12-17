import SwiftUI
import LocalAuthentication
import ReplayKit

private struct CastButton:UIViewRepresentable {
    func makeUIView(context:Context)->RPSystemBroadcastPickerView { RPSystemBroadcastPickerView(frame:CGRect(x:0,y:0,width:46,height:46)) }
    func updateUIView(_ view:RPSystemBroadcastPickerView,context:Context){}
}
struct PreferencesPage:View {
    @ObservedObject var library:Library
    @AppStorage("paper") private var paper=Paper.paper
    @AppStorage("lockInk") private var protect=false
    @AppStorage("lockTime") private var timeout=5
    @AppStorage("showColor") private var covers=true
    @AppStorage("readingStop") private var readingStop = true
    @State private var ai=false
    @State private var issue=""
    var body:some View {
        NavigationStack {
            Form {
                DisplayControls()
                Section {
                    NavigationLink { ExchangePage(library:library) } label: {
                        Label("Обмен",systemImage:"arrow.triangle.2.circlepath")
                    }
                } footer: { Text("Семейная полка, синхронизация по Wi-Fi, импорт и резервные копии.") }
                Section("Текст и свет"){
                    ReadingAppearance().padding(.vertical,8)
                        .listRowBackground(paper.color)
                }
                if !InkMode.active {Section("Библиотека"){Toggle("Цветные обложки",isOn:$covers)}}
                PenSettings()
                Section("Чтение"){
                    Toggle("Подсветка места остановки",isOn:$readingStop)
                    Text("При возвращении на несколько секунд подсвечиваются три строки. Положение оценивается по темпу чтения, времени и касаниям текста.").font(.footnote)
                    Button{ai=true}label:{HStack{QuillIcon();Text("Искусственный интеллект")}}
                    Text("В книге коснитесь пунктирного прямоугольника, чтобы оставить только страницу и темп. Касание центра вернёт меню.").font(.footnote)
                }
                Section("Защита приложения"){
                    if Bundle.main.object(forInfoDictionaryKey:"NSFaceIDUsageDescription") != nil {
                        Button(protect ? "Отключить блокировку":"Включить код iPad или биометрию"){
                            Task {
                                do {
                                    if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Изменить защиту InkMind"){
                                        protect.toggle();issue="";InkLock.shared.touch()
                                    }
                                } catch {issue=error.localizedDescription}
                            }
                        }
                        if protect {
                            Picker("Без касаний",selection:$timeout){ForEach([1,3,5,10,20],id:\.self){Text("\($0) мин").tag($0)}}
                            Text("При сворачивании приложение блокируется сразу.").font(.footnote)
                        }
                        if !issue.isEmpty {Text(issue)}
                    }else{Text("Блокировка доступна в сборке IPA.")}
                }
                Section("Трансляция"){
                    HStack {
                        CastButton().frame(width:46,height:46)
                        Text("Выберите установленный сервис в системном меню. Зрители увидят весь экран, включая уведомления.").font(.footnote)
                    }
                }
            }.scrollContentBackground(.hidden).background(PaperStock(paper:paper).ignoresSafeArea())
                .navigationTitle("Параметры").sheet(isPresented:$ai){AISettings()}
        }.printed(on:paper)
    }
}

struct LockInstaller:UIViewRepresentable {
    func makeUIView(context:Context)->UIView {LockMount()}
    func updateUIView(_ view:UIView,context:Context){}
}
private final class LockMount:UIView {
    override func didMoveToWindow(){
        super.didMoveToWindow()
        if let window {InkLock.shared.attach(window)}
    }
}
private final class TouchClock:UIGestureRecognizer {
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent){InkLock.shared.touch();state = .failed}
    override func canPrevent(_ preventedGestureRecognizer:UIGestureRecognizer)->Bool{false}
}
@MainActor private final class InkLock:NSObject {
    static let shared=InkLock()
    private var active=false
    private var enabled:Bool{UserDefaults.standard.bool(forKey:"lockInk")}
    private var last=Date()
    private var timer:Timer?
    private weak var base:UIWindow?
    private var cover:UIWindow?
    private var verifying=false
    func touch(){last=Date()}
    func attach(_ root:UIWindow){
        guard root !== base else{return}
        base=root
        root.addGestureRecognizer(TouchClock(target:nil,action:nil))
        let nc=NotificationCenter.default
        nc.removeObserver(self)
        nc.addObserver(self,selector:#selector(background),name:UIApplication.didEnterBackgroundNotification,object:nil)
        nc.addObserver(self,selector:#selector(check),name:UIApplication.didBecomeActiveNotification,object:nil)
        timer?.invalidate()
        timer=Timer.scheduledTimer(timeInterval:12,target:self,selector:#selector(check),userInfo:nil,repeats:true)
        if enabled {lock()}
    }
    @objc private func background(){if enabled {lock()}}
    @objc private func check(){
        guard enabled,cover==nil else {return}
        let minutes=UserDefaults.standard.object(forKey:"lockTime") as? Int ?? 5
        if Date().timeIntervalSince(last) >= Double(minutes*60){lock()}
    }
    private func lock(){
        guard cover==nil,let scene=base?.windowScene else{return}
        let window=UIWindow(windowScene:scene)
        window.windowLevel = .alert+1
        let controller=UIViewController()
        controller.view.backgroundColor = .systemBackground
        let button=UIButton(type:.system)
        button.setTitle("Разблокировать InkMind",for:.normal)
        button.titleLabel?.font = .preferredFont(forTextStyle:.title2)
        button.addTarget(self,action:#selector(unlock),for:.touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints=false
        controller.view.addSubview(button)
        NSLayoutConstraint.activate([button.centerXAnchor.constraint(equalTo:controller.view.centerXAnchor),button.centerYAnchor.constraint(equalTo:controller.view.centerYAnchor)])
        window.rootViewController=controller
        base?.endEditing(true)
        cover=window
        window.makeKeyAndVisible()
    }
    @objc private func unlock(){
        guard !verifying else{return}
        verifying=true
        Task {
            defer {verifying=false}
            if (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Открыть InkMind")) == true {
                cover?.isHidden=true;cover=nil;base?.makeKey();touch()
            }
        }
    }
}
