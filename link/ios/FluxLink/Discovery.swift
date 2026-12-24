import Foundation
import Network

// LAN auto-discovery: send the Flux Link UDP beacon and collect PC replies.
// Works with plain UDP broadcast. iOS asks for local network permission once.
final class FluxDiscovery: ObservableObject {
    @Published var found: [String] = []
    @Published var searching = false
    @Published var message = ""

    private var connections: [NWConnection] = []
    private let magic = Data("FLUXLINK_DISCOVER".utf8)
    private let port: UInt16 = 8766

    func search(seconds: Int = 3) {
        DispatchQueue.main.async {
            self.found = []
            self.searching = true
            self.message = "Looking for your PC on this Wi-Fi network..."
            self.connections.forEach { $0.cancel() }
            self.connections = []
        }
        for target in ["255.255.255.255", "127.0.0.1"] {
            if let host = NWEndpoint.Host(target) as NWEndpoint.Host?,
               let endpointPort = NWEndpoint.Port(rawValue: port) {
                let conn = NWConnection(host: host, port: endpointPort, using: .udp)
                conn.stateUpdateHandler = { [weak self, weak conn] state in
                    if case .ready = state {
                        conn?.send(content: self?.magic, completion: .contentProcessed { _ in })
                    }
                }
                conn.start(queue: DispatchQueue(label: "fluxlink.discover"))
                listen(conn)
                connections.append(conn)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.searching = false
                self.connections.forEach { $0.cancel() }
                self.connections = []
                if self.found.isEmpty {
                    self.message = "No Flux Link found. Run 'flux link serve' on the PC and check both are on the same Wi-Fi."
                } else {
                    self.message = "Found \(self.found.count) PC(s). Pick one below."
                }
            }
        }
    }

    private func listen(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if error == nil, let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["name"] as? String) == "flux-link",
               let h = obj["host"] as? String, let p = obj["port"] as? Int {
                let entry = "\(h):\(p)"
                DispatchQueue.main.async {
                    if !self.found.contains(entry) { self.found.append(entry) }
                }
            }
            self.listen(conn)
        }
    }
}
