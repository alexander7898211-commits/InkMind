import Foundation
import Network

/// Browse one declared Bonjour service only while the user is synchronizing.
@MainActor
final class NearbyLibraries {
    private var devices=[NearbyLibrary]()
    private var problem:FamilyError?
    private var changed=0.0

    func find(pin:Data?) async throws -> [NearbyLibrary] {
        let parameters=NWParameters.tcp
        parameters.prohibitedInterfaceTypes=[.cellular]
        let browser=NWBrowser(for:.bonjourWithTXTRecord(type:"_inkmind._tcp",domain:"local."),using:parameters)
        // This browser is local to the search. Keep the receiver alive until
        // cancellation, including when a temporary NearbyLibraries starts it.
        browser.stateUpdateHandler={ [self] state in
            let failure:NWError
            switch state {
            case .failed(let error),.waiting(let error):failure=error
            default:return
            }
            Task { @MainActor in
                switch failure {
                case .dns(-65570),.posix(.EACCES),.posix(.EPERM):self.problem = .permission
                default:break
                }
            }
        }
        browser.browseResultsChangedHandler={ [self] results,_ in
            var unique=[String:NearbyLibrary]()
            for result in results {
                guard case .service(let name,_,_,_)=result.endpoint,
                      case .bonjour(let txt)=result.metadata,
                      let device=NearbyLibrary(name:name,fields:txt.dictionary),
                      pin==nil || pin==device.pin else{continue}
                unique[device.id]=device
            }
            let found=unique.values.sorted { $0.name==$1.name ? $0.address<$1.address : $0.name<$1.name }
            Task { @MainActor in
                if self.devices != found {
                    self.devices=found
                    self.changed=ProcessInfo.processInfo.systemUptime
                }
            }
        }
        browser.start(queue:.main)
        defer {browser.cancel()}
        let start=ProcessInfo.processInfo.systemUptime
        let limit=pin==nil ? 8.0 : 2.2
        while ProcessInfo.processInfo.systemUptime-start<limit {
            try Task.checkCancellation()
            if let problem {throw problem}
            if !devices.isEmpty && ProcessInfo.processInfo.systemUptime-changed>(pin==nil ? 0.85:0.35){break}
            try await Task.sleep(for:.milliseconds(90))
        }
        return devices
    }
}
