// macOS-lab probe for the Network.framework primitives used by iSurface P2P.
// It creates a peer-to-peer-enabled listener and browser, prints every
// resolved interface, and proves the selected endpoint accepts a byte stream.
// This is a diagnostic, not part of the desktop application.

import Foundation
import Network

func describe(_ interface: NWInterface) -> String {
    "\(interface.name)[type=\(interface.type),index=\(interface.index)]"
}

func describe(_ path: NWPath?) -> String {
    guard let path else { return "<no path>" }
    let names = path.availableInterfaces.map { describe($0) }.joined(separator: ",")
    return "status=\(path.status) wifi=\(path.usesInterfaceType(.wifi)) "
        + "wired=\(path.usesInterfaceType(.wiredEthernet)) "
        + "other=\(path.usesInterfaceType(.other)) interfaces=[\(names)]"
}

let listenerParams = NWParameters.tcp
listenerParams.includePeerToPeer = true
listenerParams.allowLocalEndpointReuse = true
listenerParams.serviceClass = .interactiveVideo

let listener: NWListener
do {
    listener = try NWListener(using: listenerParams)
} catch {
    fputs("listener creation failed: \(error)\n", stderr)
    exit(1)
}

let serviceName = "iSurface-P2P-Probe-\(ProcessInfo.processInfo.processIdentifier)"
listener.service = NWListener.Service(name: serviceName, type: "_isurface-p2p-probe._tcp")
listener.stateUpdateHandler = { state in
    print("listener state=\(state) port=\(String(describing: listener.port))")
}
listener.newConnectionHandler = { connection in
    connection.stateUpdateHandler = { state in
        if case .ready = state {
            print("listener accepted peer path: \(describe(connection.currentPath))")
            connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { data, _, _, error in
                if let data { print("listener received \(data.count) bytes: \(String(decoding: data, as: UTF8.self))") }
                if let error { print("listener receive error: \(error)") }
                connection.cancel()
            }
        }
    }
    connection.start(queue: .main)
}
listener.start(queue: .main)

let browserParams = NWParameters.tcp
browserParams.includePeerToPeer = true
let browser = NWBrowser(
    for: .bonjourWithTXTRecord(type: "_isurface-p2p-probe._tcp", domain: nil),
    using: browserParams)
var connected = false
browser.stateUpdateHandler = { state in print("browser state=\(state)") }
browser.browseResultsChangedHandler = { results, changes in
    for result in results {
        let interfaces = result.interfaces.map(describe).sorted().joined(separator: ",")
        print("result endpoint=\(result.endpoint) interfaces=[\(interfaces)] changes=\(changes.count)")
        guard !connected else { continue }
        connected = true
        let connectParams = NWParameters.tcp
        connectParams.includePeerToPeer = true
        connectParams.serviceClass = .interactiveVideo
        connectParams.preferNoProxies = true
        let connection = NWConnection(to: result.endpoint, using: connectParams)
        connection.stateUpdateHandler = { state in
            print("client state=\(state)")
            if case .ready = state {
                print("client path: \(describe(connection.currentPath))")
                connection.send(content: Data("ping".utf8), completion: .contentProcessed { error in
                    print("client send completion: \(String(describing: error))")
                })
            }
        }
        connection.start(queue: .main)
    }
}
browser.start(queue: .main)

DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
    browser.cancel()
    listener.cancel()
    RunLoop.main.perform { exit(0) }
}
RunLoop.main.run()
