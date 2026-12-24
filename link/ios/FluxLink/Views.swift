import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: Pair

struct PairView: View {
    @EnvironmentObject var link: LinkState
    @StateObject private var discovery = FluxDiscovery()
    @State private var code = ""
    @State private var scan = false
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        NavigationView {
            Form {
                if link.isPaired {
                    Section("Paired") {
                        LabeledContent("PC", value: "\(link.host):\(link.port)")
                        LabeledContent("This device", value: link.deviceName)
                        Text(link.status).font(.footnote).foregroundColor(.secondary)
                    }
                }
                Section("Find your PC") {
                    TextField("PC address (e.g. 192.168.1.20)", text: $link.host)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.numbersAndPunctuation)
                    TextField("Port", value: $link.port, format: .number).keyboardType(.numberPad)
                    TextField("This device name", text: $link.deviceName)
                    Button {
                        discovery.search()
                    } label: {
                        Label(discovery.searching ? "Searching..." : "Find Flux Link on this Wi-Fi", systemImage: "wifi")
                    }.disabled(discovery.searching)
                    if !discovery.message.isEmpty {
                        Text(discovery.message).font(.footnote).foregroundColor(.secondary)
                    }
                    ForEach(discovery.found, id: \.self) { entry in
                        Button(entry) {
                            let parts = entry.split(separator: ":")
                            if parts.count == 2 {
                                link.host = String(parts[0])
                                link.port = Int(parts[1]) ?? 8765
                            }
                        }
                    }
                }
                Section("Pairing code") {
                    TextField("6 digits from 'flux link pair'", text: $code).keyboardType(.numberPad)
                    Button {
                        scan = true
                    } label: {
                        Label("Scan QR code with the camera", systemImage: "qrcode.viewfinder")
                    }
                    Button {
                        pair()
                    } label: {
                        Label(busy ? "Pairing..." : "Pair", systemImage: "link")
                    }.disabled(busy || code.count < 4 || link.host.isEmpty)
                    if !message.isEmpty {
                        Text(message).font(.footnote).foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("Flux Link")
            .sheet(isPresented: $scan) {
                QRScannerView { value in
                    if let qr = FluxLinkQR(url: value) {
                        link.host = qr.host
                        link.port = qr.port
                        code = qr.code
                        pair()
                    } else {
                        message = "That QR code is not a Flux Link code."
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func pair() {
        busy = true
        message = ""
        let h = link.host.trimmingCharacters(in: .whitespaces)
        let p = link.port
        let n = link.deviceName.trimmingCharacters(in: .whitespaces)
        let c = code.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                let paired = try await FluxLinkAPI.pair(host: h, port: p, name: n, code: c)
                await MainActor.run {
                    link.token = paired.token
                    link.deviceName = paired.device
                    link.status = "Paired as \(paired.device)"
                    link.save()
                    link.startWorker()
                    busy = false
                    code = ""
                }
            } catch {
                await MainActor.run {
                    message = error.localizedDescription
                    busy = false
                }
            }
        }
    }
}

// MARK: Share (device -> PC) and PC -> device outbox

struct ShareView: View {
    @EnvironmentObject var link: LinkState
    @State private var text = ""
    @State private var kind = "text"
    @State private var progress = ""
    @State private var message = ""
    @State private var showFile = false
    @State private var photo: PhotosPickerItem?
    @State private var showClipboard = false

    var body: some View {
        NavigationView {
            Form {
                if !link.isPaired {
                    Section { Text("Pair with your PC on the Pair tab first.") }
                }
                Section("Send to PC") {
                    Picker("Kind", selection: $kind) {
                        Text("Text").tag("text")
                        Text("Link").tag("link")
                    }.pickerStyle(.segmented)
                    TextField(kind == "link" ? "https://..." : "Text to send", text: $text, axis: .vertical)
                        .lineLimit(2...5)
                    Button {
                        sendText()
                    } label: {
                        Label("Send \(kind)", systemImage: "paperplane")
                    }.disabled(!link.isPaired || text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section("Send a photo or file") {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Choose a photo", systemImage: "photo")
                    }
                    .onChange(of: photo) { item in
                        guard let item = item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                await upload(name: "photo-\(Int(Date().timeIntervalSince1970)).jpg", data: data)
                            }
                        }
                    }
                    Button {
                        showFile = true
                    } label: {
                        Label("Choose a file", systemImage: "doc")
                    }
                    if !progress.isEmpty { Text(progress).font(.footnote) }
                }
                Section("Clipboard") {
                    Button {
                        Task { await pullClipboard() }
                    } label: {
                        Label("Get clipboard from PC", systemImage: "doc.on.clipboard")
                    }.disabled(!link.isPaired)
                    TextField("Text to put on the PC clipboard", text: $text, axis: .vertical)
                        .lineLimit(1...4)
                    Button {
                        Task { await pushClipboard() }
                    } label: {
                        Label("Put on PC clipboard", systemImage: "arrow.up.doc.on.clipboard")
                    }.disabled(!link.isPaired || text.isEmpty)
                }
                if !message.isEmpty || !link.clipboard.isEmpty {
                    Section("Last result") {
                        if !message.isEmpty { Text(message).font(.footnote) }
                        if !link.clipboard.isEmpty {
                            Text(link.clipboard).font(.footnote).textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("Share")
            .fileImporter(isPresented: $showFile, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result {
                    let got = url.startAccessingSecurityScopedResource()
                    defer { if got { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        Task { await upload(name: url.lastPathComponent, data: data) }
                    } else {
                        message = "Could not read that file."
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func sendText() {
        let t = text
        let k = kind
        Task {
            do {
                try await FluxLinkAPI.sendText(link, kind: k, text: t)
                await MainActor.run {
                    message = k == "link" ? "Link sent to the PC inbox." : "Text sent to the PC inbox."
                    text = ""
                }
            } catch { await MainActor.run { message = error.localizedDescription } }
        }
    }

    private func upload(name: String, data: Data) async {
        await MainActor.run { progress = "Sending \(name) (0%)" }
        do {
            try await FluxLinkAPI.uploadFile(link, name: name, data: data) { p in
                Task { @MainActor in progress = "Sending \(name) (\(Int(p * 100))%)" }
            }
            await MainActor.run {
                progress = "Sent \(name) to the PC inbox (\(data.count / 1024) KB)."
            }
        } catch {
            await MainActor.run {
                progress = "Send stopped: \(error.localizedDescription). Tap the file again to resume."
            }
        }
    }

    private func pullClipboard() async {
        do {
            let c = try await FluxLinkAPI.getClipboard(link)
            await MainActor.run {
                link.clipboard = c.text
                UIPasteboard.general.string = c.text
                message = c.text.isEmpty ? "The PC clipboard is empty." : "PC clipboard copied to this device."
            }
        } catch { await MainActor.run { message = error.localizedDescription } }
    }

    private func pushClipboard() async {
        let t = text
        do {
            try await FluxLinkAPI.setClipboard(link, text: t)
            await MainActor.run { message = "Text put on the PC clipboard." }
        } catch { await MainActor.run { message = error.localizedDescription } }
    }
}

// MARK: Devices, outbox and mirrored notifications

struct DevicesView: View {
    @EnvironmentObject var link: LinkState
    @State private var renameTo = ""
    @State private var message = ""
    @State private var newName = ""

    var body: some View {
        NavigationView {
            List {
                Section("Trusted devices") {
                    ForEach(link.devices) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(d.name).font(.headline)
                                Spacer()
                                Text(d.online ? "online" : "away")
                                    .font(.caption)
                                    .foregroundColor(d.online ? .green : .secondary)
                            }
                            Text("\(d.type) - jobs \(d.jobs ? "on" : "off") - control-in \(d.control_in ? "on" : "off") - control-out \(d.control_out ? "on" : "off") - iOS \(d.ios)")
                                .font(.caption).foregroundColor(.secondary)
                            if d.name != link.deviceName {
                                Button("Revoke access", role: .destructive) {
                                    Task {
                                        do {
                                            try await FluxLinkAPI.revoke(link, target: d.name)
                                            await refresh()
                                        } catch { await MainActor.run { message = error.localizedDescription } }
                                    }
                                }
                            }
                        }
                    }
                    if link.devices.isEmpty {
                        Text("No devices listed yet. Tap Refresh.").foregroundColor(.secondary)
                    }
                }
                if let me = link.devices.first(where: { $0.name == link.deviceName }) {
                    Section("This device") {
                        TextField("New device name", text: newName)
                        Button("Rename this device") {
                            Task {
                                do {
                                    try await FluxLinkAPI.rename(link, newName: newName)
                                    await MainActor.run {
                                        link.deviceName = newName
                                        link.save()
                                        newName = ""
                                    }
                                    await refresh()
                                } catch { await MainActor.run { message = error.localizedDescription } }
                            }
                        }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || me.name == newName)
                    }
                }
                Section("From the PC") {
                    if link.outbox.isEmpty { Text("Nothing waiting.").foregroundColor(.secondary) }
                    ForEach(link.outbox) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.name ?? item.kind).font(.headline)
                                if let t = item.text { Text(t).font(.footnote).lineLimit(2) }
                                if let u = item.url { Text(u).font(.footnote).lineLimit(1) }
                                if let s = item.size { Text("\(s) bytes").font(.caption).foregroundColor(.secondary) }
                            }
                            Spacer()
                            Button("Save") { Task { await take(item) } }
                        }
                    }
                    Button {
                        Task { await refresh() }
                    } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                }
                Section("Notifications from the PC") {
                    if link.notifications.isEmpty { Text("None yet.").foregroundColor(.secondary) }
                    ForEach(link.notifications) { n in
                        VStack(alignment: .leading) {
                            Text(n.app).font(.caption).foregroundColor(.secondary)
                            Text(n.summary).font(.footnote)
                        }
                    }
                }
                if !message.isEmpty {
                    Section { Text(message).font(.footnote).foregroundColor(.red) }
                }
            }
            .navigationTitle("Devices")
            .onAppear { Task { await refresh() } }
            .refreshable { await refresh() }
        }
        .navigationViewStyle(.stack)
    }

    private func refresh() async {
        guard link.isPaired else { return }
        do {
            let d = try await FluxLinkAPI.devices(link)
            let o = try await FluxLinkAPI.outbox(link)
            let n = try? await FluxLinkAPI.notifications(link)
            await MainActor.run {
                link.devices = d
                link.outbox = o
                if let n = n { link.notifications = n }
            }
        } catch { await MainActor.run { message = error.localizedDescription } }
    }

    private func take(_ item: OutboxItem) async {
        do {
            if item.kind == "file" {
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let dest = docs.appendingPathComponent(item.name ?? item.id)
                try await FluxLinkAPI.fetchOutboxFile(link, item: item, to: dest)
                await MainActor.run { message = "Saved \(dest.lastPathComponent) to this app's Documents." }
            } else if let text = item.text ?? item.url {
                await MainActor.run {
                    UIPasteboard.general.string = text
                    message = "Copied to the clipboard."
                }
            }
            try await FluxLinkAPI.ackOutbox(link, id: item.id)
            await refresh()
        } catch { await MainActor.run { message = error.localizedDescription } }
    }
}

// MARK: Settings

struct SettingsView: View {
    @EnvironmentObject var link: LinkState

    var body: some View {
        NavigationView {
            Form {
                Section("This device") {
                    LabeledContent("Name", value: link.deviceName)
                    LabeledContent("Paired", value: link.isPaired ? "yes" : "no")
                    LabeledContent("Token", value: link.token.isEmpty ? "none" : "saved")
                    Button("Forget this PC", role: .destructive) { link.unpair() }.disabled(!link.isPaired)
                }
                Section("Worker mode") {
                    Toggle("Run jobs from the PC", isOn: Binding(
                        get: { link.workerOn },
                        set: { link.setWorker($0) }))
                    Text("Jobs run in this app's memory: hash and math on this device. The PC keeps the AI key. RAM is not shared between devices.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section("Limits") {
                    Text("Flux Link does not pool memory across devices. Each app runs inside the memory iOS gives it, and iOS pauses apps in the background.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Settings")
        }
        .navigationViewStyle(.stack)
    }
}
