import SwiftUI

private final class NoForward:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void) {completionHandler(nil)}
}
struct TeamSend: View {
    let text:String
    @Environment(\.dismiss) private var dismiss
    @State private var miro=false
    @AppStorage("slackChannel") private var channel=""
    @AppStorage("miroBoard") private var board=""
    @State private var token=""
    @State private var stored=false
    @State private var status=""
    @State private var busy=false
    @State private var message=""
    private var service:String {miro ? "Miro":"Slack"}
    private var account:String {"team."+service}
    private var target:String {miro ? board:channel}
    private var limit:Int {miro ? 1000:3900}
    var body:some View {
        NavigationStack {
            Form {
                Picker("Сервис",selection:$miro){Text("Slack").tag(false);Text("Miro").tag(true)}.pickerStyle(.segmented)
                Section("Доступ к \(service)") {
                    TextField(miro ? "ID доски":"ID канала",text:miro ? $board:$channel)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField(stored ? "Ключ сохранён на устройстве":"Токен доступа",text:$token).textInputAutocapitalization(.never)
                    if stored {Button("Забыть ключ",role:.destructive){
                        do{try Vault.clearAccount(account);stored=false;token=""}catch{status=error.localizedDescription}
                    }}
                    Text(miro ? "Нужен токен с правом boards:write и доступом к доске. Будет создан стикер.":"Нужен токен с правом chat:write и доступом к каналу.").font(.footnote)
                    Text("После отправки ключ сохраняется в Связке ключей iPad.").font(.footnote)
                }
                Section("Текст для отправки"){
                    TextEditor(text:$message).frame(minHeight:155)
                    Text("\(message.count) / \(limit)").font(.caption)
                    Button("Отправить в \(service)"){submit()}.disabled((token.isEmpty && !stored) || target.isEmpty || message.isEmpty || message.count>limit)
                }
                if !status.isEmpty {Text(status)}
                if busy {ProgressView()}
            }.disabled(busy).navigationTitle("Обмен")
                .toolbar{Button("Готово"){dismiss()}}
                .onChange(of:miro,initial:true){_,_ in token="";stored=(try? Vault.readAccount(account)) != nil;status=""}
                .onAppear{message=text}
        }
    }
    private func submit(){
        guard target.range(of:"^[A-Za-z0-9_=+-]{1,140}$",options:.regularExpression) != nil else {status="Вставьте идентификатор, без ссылки.";return}
        busy=true
        Task {
            defer {busy=false}
            do {
                let key = token.isEmpty ? try Vault.readAccount(account) ?? "" : token.trimmingCharacters(in:.whitespacesAndNewlines)
                let address=miro ? "https://api.miro.com/v2/boards/"+target+"/sticky_notes":"https://slack.com/api/chat.postMessage"
                guard let url=URL(string:address),!key.isEmpty else{throw CloudError.secure}
                var request=URLRequest(url:url,timeoutInterval:25)
                request.httpMethod="POST"
                request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
                request.setValue("application/json; charset=utf-8",forHTTPHeaderField:"Content-Type")
                var params:[String:Any]=["channel":channel,"text":PagePrint.escaped(message),"mrkdwn":false,"unfurl_links":false,"unfurl_media":false]
                if miro {params=["data":["content":PagePrint.escaped(message).replacingOccurrences(of:"\n",with:"<br>")]]}
                request.httpBody=try JSONSerialization.data(withJSONObject:params)
                let session=URLSession(configuration:.ephemeral,delegate:NoForward(),delegateQueue:nil)
                defer{session.finishTasksAndInvalidate()}
                let (data,response)=try await session.data(for:request)
                guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),
                      let object=try JSONSerialization.jsonObject(with:data) as? [String:Any],
                      miro ? object["id"] != nil : object["ok"] as? Bool == true else {status="Проверьте доступ и идентификатор.";return}
                status="Отправлено"
                if !token.isEmpty {do{try Vault.saveAccount(key,for:account);stored=true;token=""}catch{status="Отправлено. Сохранить ключ не удалось."}}
            } catch {status=error.localizedDescription}
        }
    }
}
