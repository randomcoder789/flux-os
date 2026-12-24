import Foundation
import SwiftUI

// Saved pairing and shared state for Flux Link on iPad and iPhone.
// Tokens stay in this app's UserDefaults on the device. The PC keeps the AI key.
struct TrustedDevice: Codable, Identifiable, Hashable {
    let name: String
    let type: String
    let jobs: Bool
    let control_in: Bool
    let control_out: Bool
    let ios: String
    let online: Bool
    var id: String { name }
}

struct OutboxItem: Codable, Identifiable {
    let id: String
    let kind: String
    let name: String?
    let size: Int?
    let text: String?
    let url: String?
}

struct InboxItem: Codable, Identifiable {
    let id: String
    let from: String?
    let kind: String
    let name: String?
    let path: String?
    let size: Int?
    let text: String?
    let time: Double?
}

struct MirrorNote: Codable, Identifiable {
    let device: String
    let app: String
    let summary: String
    let time: Double
    var id: String { "\(time)-\(app)-\(summary)" }
}

struct JobItem: Codable {
    let id: String
    let type: String
    let data: String
}

struct JobReply: Codable {
    let job: JobItem?
}

@MainActor
final class LinkState: ObservableObject {
    @Published var host: String = ""
    @Published var port: Int = 8765
    @Published var token: String = ""
    @Published var deviceName: String = ""
    @Published var status: String = "Not paired"
    @Published var workerOn: Bool = true
    @Published var devices: [TrustedDevice] = []
    @Published var outbox: [OutboxItem] = []
    @Published var inbox: [InboxItem] = []
    @Published var clipboard: String = ""
    @Published var notifications: [MirrorNote] = []
    @Published var lastError: String = ""

    private var workerTask: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        host = d.string(forKey: "fluxlink.host") ?? ""
        port = d.integer(forKey: "fluxlink.port") == 0 ? 8765 : d.integer(forKey: "fluxlink.port")
        token = d.string(forKey: "fluxlink.token") ?? ""
        deviceName = d.string(forKey: "fluxlink.name") ?? (UIDevice.current.userInterfaceIdiom == .pad ? "iPad1" : "iPhone1")
        workerOn = d.object(forKey: "fluxlink.worker") == nil ? true : d.bool(forKey: "fluxlink.worker")
        if !token.isEmpty && !host.isEmpty {
            status = "Paired as \(deviceName)"
            startWorker()
        }
    }

    var baseURL: URL? {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty, let u = URL(string: "http://\(h):\(port)") else { return nil }
        return u
    }

    var isPaired: Bool { !token.isEmpty && baseURL != nil }

    func save() {
        let d = UserDefaults.standard
        d.set(host, forKey: "fluxlink.host")
        d.set(port, forKey: "fluxlink.port")
        d.set(token, forKey: "fluxlink.token")
        d.set(deviceName, forKey: "fluxlink.name")
        d.set(workerOn, forKey: "fluxlink.worker")
    }

    func unpair() {
        token = ""
        save()
        workerTask?.cancel()
        status = "Not paired"
    }

    func setWorker(_ on: Bool) {
        workerOn = on
        save()
        if on { startWorker() } else { workerTask?.cancel() }
    }

    // Worker loop: every 3 seconds ask the PC for a job, run it here, send the result.
    func startWorker() {
        workerTask?.cancel()
        workerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.workerOn else { return }
                _ = try? await FluxLinkAPI.heartbeat(self)
                if let job = try? await FluxLinkAPI.nextJob(self) {
                    let result = self.runLocally(job)
                    try? await FluxLinkAPI.reportJob(self, id: job.id, result: result)
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    // Jobs run in this app's own memory. RAM is not shared with the PC.
    nonisolated func runLocally(_ job: JobItem) -> String {
        switch job.type {
        case "hash":
            return SHA256Hex.of(job.data)
        case "math":
            let allowed = CharacterSet(charactersIn: "0123456789+-*/(). %")
            if job.data.isEmpty || job.data.unicodeScalars.contains(where: { !allowed.contains($0) }) {
                return "error: only simple arithmetic is allowed"
            }
            return SimpleMath.evaluate(job.data) ?? "error: cannot evaluate"
        case "fetch", "ai", "ocr":
            return "error: \(job.type) jobs need the PC; this device does not download or run models for them"
        default:
            return "error: unknown job type \(job.type)"
        }
    }
}
