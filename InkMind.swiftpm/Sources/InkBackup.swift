import Foundation
import CryptoKit

enum InkBackup {
    enum Failure:Error,LocalizedError {
        case invalid, key, path, length, end, block, header
        var errorDescription:String? {"Код не подходит или копия повреждена."}
    }
    static func generate()->String {
        SymmetricKey(size:.bits256).withUnsafeBytes{Data($0).base64EncodedString()}
    }
    private static let piece=1024*1024
    private static func key(_ code:String)throws->SymmetricKey{
        guard let data=Data(base64Encoded:code.trimmingCharacters(in:.whitespacesAndNewlines)),data.count==32 else{throw Failure.key}
        return SymmetricKey(data:data)
    }
    private static func aad(_ order:Int)->Data { Data("InkMind.v1.\(order)".utf8) }
    // Each header and block is authenticated with its ordinal. The empty
    // header terminates a complete backup. A new random key is used per copy.
    static func seal(root:URL,into url:URL,code:String)throws {
        let k=try key(code),fm=FileManager.default
        try Data().write(to:url,options:.withoutOverwriting)
        let stream=try FileHandle(forWritingTo:url)
        defer {try? stream.close()}
        var order=0
        func put(_ data:Data)throws{
            let payload=data.isEmpty ? Data([0]):Data([1])+data
            guard let box=try AES.GCM.seal(payload,using:k,authenticating:aad(order)).combined else{throw Failure.block}
            order+=1
            var length=UInt32(box.count).bigEndian
            try stream.write(contentsOf:withUnsafeBytes(of:&length){Data($0)})
            try stream.write(contentsOf:box)
        }
        // Use relative names throughout. On macOS, the temporary directory
        // can be returned with either the /var or the /private/var prefix.
        for name in try fm.subpathsOfDirectory(atPath:root.path) {
            let parts=name.components(separatedBy:"/")
            if parts.contains(where:{$0.hasPrefix(".")}) {continue}
            let file=root.appendingPathComponent(name)
            let resource=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard resource.isRegularFile==true,resource.isSymbolicLink != true else {continue}
            try put(Data(name.utf8))
            let input=try FileHandle(forReadingFrom:file)
            defer {try? input.close()}
            while let data=try input.read(upToCount:piece),!data.isEmpty {try put(data)}
            try put(Data())
        }
        try put(Data());try stream.synchronize()
    }
    static func unpack(_ url:URL,into root:URL,code:String)throws{
        let granted=url.startAccessingSecurityScopedResource()
        defer{if granted{url.stopAccessingSecurityScopedResource()}}
        let k=try key(code)
        let input=try FileHandle(forReadingFrom:url)
        defer {try? input.close()}
        var order=0
        func next()throws->Data{
            guard let bytes=try input.read(upToCount:4),bytes.count==4 else {throw Failure.length}
            let size=bytes.reduce(0){$0*256+Int($1)}
            guard size>=29,size<=piece+29,let data=try input.read(upToCount:size),data.count==size else{throw Failure.length}
            let box=try AES.GCM.SealedBox(combined:data)
            guard let block=try? AES.GCM.open(box,using:k,authenticating:aad(order)) else {throw Failure.block}
            order+=1
            if block==Data([0]) {return Data()}
            guard block.first==1,block.count>1 else{throw Failure.block}
            return Data(block.dropFirst())
        }
        let fm=FileManager.default
        var count=0
        while true {
            let header=try next()
            if header.isEmpty {break}
            count+=1
            guard count<100000,header.count<1024,let name=String(data:header,encoding:.utf8),
                  !name.contains("\\"),!name.contains("\0"),name.components(separatedBy:"/").allSatisfy({!$0.isEmpty && !$0.hasPrefix(".")}) else {throw Failure.header}
            let destination=name.components(separatedBy:"/").reduce(root){$0.appendingPathComponent($1)}
            guard destination.pathComponents.starts(with:root.pathComponents) else{throw Failure.path}
            try fm.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data().write(to:destination,options:[.withoutOverwriting,.completeFileProtection])
            let stream=try FileHandle(forWritingTo:destination)
            defer {try? stream.close()}
            while true {let data=try next();if data.isEmpty{break};try stream.write(contentsOf:data)}
        }
        guard (try input.read(upToCount:1))?.isEmpty != false else{throw Failure.end}
    }
}

enum PadSync {
    static func fingerprint(_ pad:PadFile)throws->String{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return Data(SHA256.hash(data:try encoder.encode(pad))).base64EncodedString()
    }
    static func valid(_ pad:PadFile)->Bool {
        !pad.pages.isEmpty && pad.pages.count<=3000 && pad.pages.allSatisfy{!$0.layers.isEmpty && $0.layers.count<200 && ($0.layout?.valid ?? true)} &&
        (1...12).contains(pad.thickness) && (0.1...1).contains(pad.opacity)
    }
    enum Choice {case upload,download,conflict,same}
    static func choose(_ a:String?,_ b:String?,_ base:String?)->Choice {
        if a==b {return .same}
        if b==nil || b==base {return .upload}
        if a==nil || a==base {return .download}
        return .conflict
    }
    static func run(_ parent:URL,local:URL)throws->String {
        let access=parent.startAccessingSecurityScopedResource()
        defer {if access{parent.stopAccessingSecurityScopedResource()}}
        let fm=FileManager.default
        let folder=parent.appendingPathComponent("InkMind-Notebooks",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        try fm.createDirectory(at:local,withIntermediateDirectories:true)
        var problem:NSError?,failure:Error?,summary=""
        NSFileCoordinator().coordinate(writingItemAt:folder,options:.forMerging,error:&problem){ remote in
            do {
                func ids(_ dir:URL)throws->Set<UUID> {
                    try Set(fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).filter{$0.pathExtension=="json"}.compactMap{UUID(uuidString:$0.deletingPathExtension().lastPathComponent)})
                }
                var synced=0,conflicts=0
                let base="sync."+Data(SHA256.hash(data:Data(folder.path.utf8))).base64EncodedString()
                var prior=UserDefaults.standard.dictionary(forKey:base) as? [String:String] ?? [:]
                for id in try ids(local).union(ids(remote)) {
                    let name=id.uuidString
                    func path(_ dir:URL)->URL {dir.appendingPathComponent(name+".json")}
                    func get(_ url:URL)throws->PadFile? {
                        guard fm.fileExists(atPath:url.path) else{return nil}
                        let resource=try url.resourceValues(forKeys:[.fileSizeKey,.isSymbolicLinkKey])
                        guard resource.isSymbolicLink != true,(resource.fileSize ?? 0)<96_000_000 else{throw InkBackup.Failure.invalid}
                        let pad=try JSONDecoder().decode(PadFile.self,from:Data(contentsOf:url))
                        guard pad.id==id,valid(pad) else{throw InkBackup.Failure.invalid}
                        return pad
                    }
                    let src=path(local),dest=path(remote)
                    let a=try get(src),b=try get(dest)
                    let x=try a.map(fingerprint),y=try b.map(fingerprint)
                    switch choose(x,y,prior[name]){
                    case .conflict:
                        if var copy=b {
                            copy.id=UUID();copy.source=nil;copy.title+=" · вторая версия"
                            let data=try JSONEncoder().encode(copy)
                            let file=copy.id.uuidString+".json"
                            try data.write(to:local.appendingPathComponent(file),options:[.atomic,.completeFileProtection])
                            try data.write(to:remote.appendingPathComponent(file),options:.atomic)
                            conflicts+=1
                        }
                        fallthrough
                    case .upload:
                        if let a {try JSONEncoder().encode(a).write(to:dest,options:.atomic)}
                        prior[name]=x;synced+=1
                    case .download:
                        if let b {try JSONEncoder().encode(b).write(to:src,options:[.atomic,.completeFileProtection])}
                        prior[name]=y;synced+=1
                    case .same:prior[name]=x
                    }
                }
                UserDefaults.standard.set(prior,forKey:base)
                summary="Изменено блокнотов — \(synced). Отдельно сохранено версий — \(conflicts)."
            }catch{failure=error}
        }
        if let problem {throw problem}
        if let failure {throw failure}
        return summary
    }
}
