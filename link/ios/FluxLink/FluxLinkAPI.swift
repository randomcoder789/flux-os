import Foundation
import CryptoKit

// HTTP client for the Flux Link service on the PC (flux-link serve).
enum FluxLinkAPI {
    static func request(_ link: LinkState, _ method: String, _ path: String,
                        query: [String: String] = [:], body: [String: Any]? = nil,
                        raw: Data? = nil, contentType: String = "application/json",
                        timeout: TimeInterval = 15) async throws -> Data {
        guard let base = link.baseURL else { throw FluxLinkError.notPaired }
        var comps = URLComponents(url: base.appendingPathComponent(String(path.dropFirst())),
                                  resolvingAgainstBaseURL: false)
        if !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { throw FluxLinkError.badAddress }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        if let raw = raw {
            req.httpBody = raw
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        } else if let body = body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw FluxLinkError.server(msg ?? "PC answered \(http.statusCode)")
        }
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }

    // MARK: pairing

    struct Paired: Codable { let device: String; let token: String }

    static func pair(host: String, port: Int, name: String, code: String) async throws -> Paired {
        let tmp = LinkState()
        tmp.host = host
        tmp.port = port
        let data = try await request(tmp, "POST", "/pair",
                                     body: ["code": code, "name": name,
                                            "ios": UIDevice.current.systemVersion])
        return try decode(Paired.self, data)
    }

    static func heartbeat(_ link: LinkState) async throws -> Bool {
        _ = try await request(link, "POST", "/devices/heartbeat",
                              body: ["device": link.deviceName, "token": link.token])
        return true
    }

    // MARK: trusted devices

    struct DeviceList: Codable { let devices: [TrustedDevice] }

    static func devices(_ link: LinkState) async throws -> [TrustedDevice] {
        let data = try await request(link, "GET", "/devices",
                                     query: ["device": link.deviceName, "token": link.token])
        return try decode(DeviceList.self, data).devices
    }

    static func rename(_ link: LinkState, newName: String) async throws {
        _ = try await request(link, "POST", "/devices/rename",
                              body: ["device": link.deviceName, "token": link.token, "new_name": newName])
    }

    static func revoke(_ link: LinkState, target: String) async throws {
        _ = try await request(link, "POST", "/devices/revoke",
                              body: ["device": link.deviceName, "token": link.token, "target": target])
    }

    // MARK: clipboard, notifications, inbox text

    struct Clip: Codable { let text: String; let updated: Double }
    struct Ok: Codable { let ok: Bool }

    static func getClipboard(_ link: LinkState) async throws -> Clip {
        let data = try await request(link, "GET", "/clipboard",
                                     query: ["device": link.deviceName, "token": link.token])
        return try decode(Clip.self, data)
    }

    static func setClipboard(_ link: LinkState, text: String) async throws {
        _ = try await request(link, "POST", "/clipboard",
                              body: ["device": link.deviceName, "token": link.token, "text": text])
    }

    static func sendText(_ link: LinkState, kind: String, text: String) async throws {
        _ = try await request(link, "POST", "/inbox",
                              body: ["device": link.deviceName, "token": link.token,
                                     "kind": kind, "text": text])
    }

    static func mirrorNotification(_ link: LinkState, app: String, summary: String) async throws {
        _ = try await request(link, "POST", "/notify",
                              body: ["device": link.deviceName, "token": link.token,
                                     "app": app, "summary": summary])
    }

    struct Notes: Codable { let items: [MirrorNote] }

    static func notifications(_ link: LinkState) async throws -> [MirrorNote] {
        let data = try await request(link, "GET", "/notifications",
                                     query: ["device": link.deviceName, "token": link.token])
        return try decode(Notes.self, data).items
    }

    // MARK: PC to device outbox

    struct OutboxList: Codable { let items: [OutboxItem] }

    static func outbox(_ link: LinkState) async throws -> [OutboxItem] {
        let data = try await request(link, "GET", "/outbox",
                                     query: ["device": link.deviceName, "token": link.token])
        return try decode(OutboxList.self, data).items
    }

    // Download a file with resume: ask for the bytes after what we already saved.
    static func fetchOutboxFile(_ link: LinkState, item: OutboxItem, to dest: URL) async throws {
        let existing = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int) ?? 0
        var req = URLRequest(url: try fileURL(link, id: item.id))
        if existing > 0 { req.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range") }
        let (data, _) = try await URLSession.shared.data(for: req)
        if existing > 0, let fh = try? FileHandle(forWritingTo: dest) {
            try fh.seekToEnd()
            try fh.write(contentsOf: data)
            try fh.close()
        } else {
            try data.write(to: dest, options: .atomic)
        }
    }

    static func fileURL(_ link: LinkState, id: String) throws -> URL {
        guard let base = link.baseURL else { throw FluxLinkError.notPaired }
        var comps = URLComponents(url: base.appendingPathComponent("outbox/file"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "id", value: id),
                             URLQueryItem(name: "device", value: link.deviceName),
                             URLQueryItem(name: "token", value: link.token)]
        guard let url = comps?.url else { throw FluxLinkError.badAddress }
        return url
    }

    static func ackOutbox(_ link: LinkState, id: String) async throws {
        _ = try await request(link, "POST", "/outbox/ack",
                              body: ["device": link.deviceName, "token": link.token, "id": id])
    }

    // MARK: device to PC file send (resumable chunks)

    struct TransferStart: Codable { let id: String }
    struct ChunkReply: Codable { let received: Int; let done: Bool; let offset: Int? }

    static func uploadFile(_ link: LinkState, name: String, data: Data,
                           progress: @escaping (Double) -> Void) async throws {
        let begin = try await request(link, "POST", "/transfers/begin",
                                      body: ["device": link.deviceName, "token": link.token,
                                             "name": name, "size": data.count])
        let tid = try decode(TransferStart.self, begin).id
        var offset = 0
        let chunk = 256 * 1024
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            let part = data.subdata(in: offset..<end)
            let reply = try await request(link, "POST", "/transfers/chunk",
                                          query: ["id": tid, "offset": "\(offset)",
                                                  "device": link.deviceName, "token": link.token],
                                          raw: part, contentType: "application/octet-stream", timeout: 60)
            let r = try decode(ChunkReply.self, reply)
            if let serverOffset = r.offset, serverOffset != offset {
                // PC already has more data: continue from its offset (resume).
                offset = serverOffset
            } else {
                offset = end
            }
            progress(Double(offset) / Double(max(1, data.count)))
            if r.done { break }
        }
    }

    // MARK: jobs

    static func nextJob(_ link: LinkState) async throws -> JobItem? {
        let data = try await request(link, "POST", "/jobs/next",
                                     body: ["device": link.deviceName, "token": link.token])
        return try decode(JobReply.self, data).job
    }

    static func reportJob(_ link: LinkState, id: String, result: String) async throws {
        _ = try await request(link, "POST", "/jobs/result",
                              body: ["device": link.deviceName, "token": link.token,
                                     "id": id, "result": result])
    }
}

enum FluxLinkError: LocalizedError {
    case notPaired, badAddress, server(String)
    var errorDescription: String? {
        switch self {
        case .notPaired: return "Pair with the PC first."
        case .badAddress: return "The PC address is not valid. Check the host and port."
        case .server(let msg): return msg
        }
    }
}

enum SHA256Hex {
    static func of(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// Small recursive-descent arithmetic evaluator for the "math" job.
enum SimpleMath {
    static func evaluate(_ text: String) -> String? {
        var chars = Array(text.filter { !$0.isWhitespace })
        guard !chars.isEmpty else { return nil }
        var value = parseExpr(&chars)
        guard let v = value, chars.isEmpty else { return nil }
        if v == v.rounded() && abs(v) < 1e15 { return String(Int64(v)) }
        return String(v)
    }
    private static func parseExpr(_ c: inout [Character]) -> Double? {
        guard var v = parseTerm(&c) else { return nil }
        while let op = c.first, op == "+" || op == "-" {
            c.removeFirst()
            guard let r = parseTerm(&c) else { return nil }
            v = op == "+" ? v + r : v - r
        }
        return v
    }
    private static func parseTerm(_ c: inout [Character]) -> Double? {
        guard var v = parseFactor(&c) else { return nil }
        while let op = c.first, op == "*" || op == "/" || op == "%" {
            c.removeFirst()
            guard let r = parseFactor(&c) else { return nil }
            if op == "*" { v *= r } else if r == 0 { return nil } else if op == "/" { v /= r } else { v = v.truncatingRemainder(dividingBy: r) }
        }
        return v
    }
    private static func parseFactor(_ c: inout [Character]) -> Double? {
        guard let ch = c.first else { return nil }
        if ch == "-" { c.removeFirst(); return parseFactor(&c).map { -$0 } }
        if ch == "(" {
            c.removeFirst()
            let v = parseExpr(&c)
            if c.first == ")" { c.removeFirst() }
            return v
        }
        var num = ""
        while let d = c.first, d.isNumber || d == "." { num.append(d); c.removeFirst() }
        return Double(num)
    }
}
