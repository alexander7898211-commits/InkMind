import Foundation
import CryptoKit
import Network
import Security

// A saved token can only be sent over TLS to the previously trusted certificate.
final class FamilyLink: @unchecked Sendable {
    private let connection:NWConnection
    private let token:String
    private let queue=DispatchQueue(label:"InkMind.family.link")
    private let timeout:DispatchSourceTimer

    convenience init(_ host:FamilyHost) {
        self.init(address:host.address,pin:host.pin,token:host.token)
    }
    convenience init(_ found:NearbyLibrary){
        self.init(address:found.address,pin:found.pin,token:"")
    }
    private init(address:String,pin:Data,token:String) {
        let options=NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions,.TLSv12)
        sec_protocol_options_set_verify_block(options.securityProtocolOptions,{ _,trust,finish in
            let reference=sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain=SecTrustCopyCertificateChain(reference) as? [SecCertificate],
                  let leaf=chain.first else {finish(false);return}
            let certificate=SecCertificateCopyData(leaf) as Data
            finish(Data(SHA256.hash(data:certificate))==pin)
        },queue)
        let parameters=NWParameters(tls:options,tcp:NWProtocolTCP.Options())
        parameters.prohibitedInterfaceTypes=[.cellular]
        connection=NWConnection(host:NWEndpoint.Host(address),port:43821,using:parameters)
        self.token=token
        timeout=DispatchSource.makeTimerSource(queue:queue)
        timeout.setEventHandler { [weak self] in self?.connection.cancel() }
        timeout.schedule(deadline:.now()+20);timeout.resume()
        connection.start(queue:queue)
    }
    private func abort(){connection.cancel()}
    private func close(){timeout.cancel();connection.cancel()}
    private func send(_ bytes:Data,limit:Int=30) async throws {
        try Task.checkCancellation()
        timeout.schedule(deadline:.now()+Double(limit))
        try await withCheckedThrowingContinuation { (continuation:CheckedContinuation<Void,Error>) in
            connection.send(content:bytes,completion:.contentProcessed{ error in
                if error != nil {continuation.resume(throwing:FamilyError.offline)}
                else {continuation.resume()}
            })
        }
    }
    private func read(_ length:Int,limit:Int=30) async throws -> Data {
        var result=Data()
        while result.count<length {
            try Task.checkCancellation()
            timeout.schedule(deadline:.now()+Double(limit))
            let n=min(128*1024,length-result.count)
            let bytes:Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength:1,maximumLength:n){ data,_,_,_ in
                    if let data,!data.isEmpty {continuation.resume(returning:data)}
                    else {continuation.resume(throwing:FamilyError.offline)}
                }
            }
            result.append(bytes)
        }
        return result
    }

    private struct Header:Encodable {
        let key:String
        let action:String
        let book:FamilyEntry?
        var proof:String?
    }
    private struct Response:Decodable {
        let ok:Bool
        let books:[FamilyEntry]?
        let ready:Bool?
        let challenge:String?
        let access:String?
        let reason:String?
    }
    private func request(_ action:String,_ book:FamilyEntry?=nil,proof:String?=nil,limit:Int=30) async throws -> Response {
        let json=try JSONEncoder().encode(Header(key:token,action:action,book:book,proof:proof))
        var size=UInt32(json.count).bigEndian
        let header=withUnsafeBytes(of:&size){ Data($0) }
        try await send(header+json,limit:limit)
        return try await response(limit:limit,maximum:action=="list" ? 4_194_304:4096,pairing:proof != nil)
    }
    private func response(limit:Int=30,maximum:Int=4096,pairing:Bool=false) async throws->Response {
        let head=try await read(4,limit:limit)
        let length=head.reduce(0){$0*256+Int($1)}
        guard length>0,length <= maximum else{throw FamilyError.invalid}
        let reply=try JSONDecoder().decode(Response.self,from:try await read(length,limit:limit))
        guard reply.ok else{
            if reply.reason=="busy" {throw FamilyError.occupied}
            if pairing {throw FamilyError.rejected}
            throw FamilyError.denied
        }
        return reply
    }
    func pair(_ device:NearbyLibrary,show:@escaping @MainActor (String)->Void) async throws->FamilyHost {
        defer{close()}
        return try await withTaskCancellationHandler(operation:{
            let check=PairCheck(pin:device.pin)
            let first=try await request("pair",proof:check.commitment,limit:8)
            guard let challenge=first.challenge else{throw FamilyError.invalid}
            let digits=try check.digits(challenge)
            try Task.checkCancellation()
            await show(digits)
            let reply=try await request("confirm",proof:check.salt.base64EncodedString(),limit:68)
            try Task.checkCancellation()
            guard let access=reply.access else{throw FamilyError.invalid}
            return try FamilyHost(address:device.address,pin:device.pin,token:access)
        },onCancel:{self.abort()})
    }
    func list() async throws -> [FamilyEntry] {
        defer{close()}
        return try await withTaskCancellationHandler(operation:{
            let reply=try await request("list",limit:12)
            guard let books=reply.books,books.count<=10000,books.allSatisfy(\.valid) else{throw FamilyError.invalid}
            var seen=Set<String>()
            return books.filter{seen.insert($0.id).inserted}
        },onCancel:{self.abort()})
    }

    func download(_ book:FamilyEntry,to dir:URL) async throws -> URL {
        defer{close()}
        guard book.valid else {throw FamilyError.invalid}
        _ = try await request("get",book)
        let url=dir.appendingPathComponent(book.name)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try Data().write(to:url,options:[.withoutOverwriting,.completeFileProtection])
        let out=try FileHandle(forWritingTo:url)
        defer {try? out.close()}
        var left=book.size, hash=SHA256()
        while left>0 {
            let part=try await read(min(256*1024,left))
            try out.write(contentsOf:part)
            hash.update(data:part);left-=part.count
        }
        guard FamilySource.hex(hash.finalize())==book.hash else {throw FamilyError.changed}
        try out.synchronize()
        return url
    }
    func upload(_ book:FamilyEntry,from source:FamilySource) async throws {
        defer {close()}
        guard let file=source.file,book.valid,source.format.lowercased()==book.ext else{throw FamilyError.original}
        let input=try FileHandle(forReadingFrom:file)
        defer{try? input.close()}
        let reply=try await request("put",book)
        guard reply.ready==true else{return}
        var left=book.size
        while left>0 {
            guard let part=try input.read(upToCount:min(left,128*1024)),!part.isEmpty else{throw FamilyError.changed}
            try await send(part);left-=part.count
        }
        _ = try await response()
    }
}
