// Finds command stations on the network. EX-CommandStation advertises "_withrottle._tcp"
// over mDNS (WifiESP32.cpp / WifiInterface.cpp), on the same port as the native protocol.

import Foundation
import Network

struct FoundStation: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
}

@MainActor
final class Discovery: ObservableObject {
    @Published private(set) var found: [FoundStation] = []
    @Published private(set) var status = ""
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: "_withrottle._tcp", domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let items: [FoundStation] = results.compactMap { r in
                if case let .service(name, type, domain, _) = r.endpoint {
                    return FoundStation(id: "\(name).\(type)\(domain)", name: name, endpoint: r.endpoint)
                }
                return nil
            }.sorted { $0.name < $1.name }
            Task { @MainActor in self?.found = items }
        }
        b.stateUpdateHandler = { [weak self] st in
            Task { @MainActor in
                switch st {
                case .failed(let e): self?.status = "Network search failed: \(e.localizedDescription)"
                case .waiting(let e): self?.status = "Network search waiting: \(e.localizedDescription)"
                case .ready: self?.status = "Searching the network…"
                default: break
                }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}
