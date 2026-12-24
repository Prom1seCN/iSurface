// Read-only lab diagnostic: show every interface on which the real
// `_opensidecar._tcp` receiver service is currently advertised.
import Foundation
import Network

let params = NWParameters.tcp
params.includePeerToPeer = true
let browser = NWBrowser(
    for: .bonjourWithTXTRecord(type: "_opensidecar._tcp", domain: nil), using: params)

browser.stateUpdateHandler = { print("browser state=\($0)") }
browser.browseResultsChangedHandler = { results, _ in
    for result in results {
        let interfaces = result.interfaces
            .map { "\($0.name)[\($0.type)]" }
            .sorted().joined(separator: ",")
        var txt = ""
        if case let .bonjour(record) = result.metadata {
            let dictionary = record.dictionary
            txt = dictionary.keys.sorted().map { "\($0)=\(dictionary[$0] ?? "") " }.joined()
        }
        print("endpoint=\(result.endpoint) interfaces=[\(interfaces)] txt=[\(txt)]")
    }
}
browser.start(queue: .main)
DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
    browser.cancel()
    RunLoop.main.perform { exit(0) }
}
RunLoop.main.run()
