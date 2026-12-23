import SwiftUI

// Pair with the PC using `flux link pair` on the desktop.
struct PairView: View {
    @EnvironmentObject var link: LinkState
    @State private var code = ""
    var body: some View {
        Form {
            Section("PC address") {
                TextField("Host", text: $link.host)
                TextField("Port", value: $link.port, format: .number)
                TextField("Device name", text: $link.deviceName)
            }
            Section("Pairing code") {
                TextField("6 digits", text: $code).keyboardType(.numberPad)
                Button("Pair") { FluxLinkAPI.pair(link, code: code) }
                Text(link.status)
            }
        }
    }
}

// Worker mode: ask for a job, run it in this app's memory, send the result.
// The PC still holds the AI key; jobs never share the device's RAM.
struct WorkerView: View {
    @EnvironmentObject var link: LinkState
    var body: some View {
        VStack(spacing: 16) {
            Toggle("Run jobs from the PC", isOn: $link.workerOn)
            Text(link.deviceName.hasPrefix("iPad") ? "Light jobs: hash, OCR, crawl, small AI" : "Heavy jobs: Core ML AI, video encode")
                .font(.footnote)
            Text("iOS limits each app's memory. Jobs run on this device; RAM is not shared.")
                .font(.caption)
            Spacer()
        }.padding()
    }
}

// Control mode placeholder: desktop stream and virtual input drive come next.
struct ControlView: View {
    @EnvironmentObject var link: LinkState
    var body: some View {
        VStack(spacing: 16) {
            Toggle("Let this device control the PC", isOn: $link.controlOn)
            Text("Desktop stream and touch input are planned. PC to device touch needs WebDriverAgent.")
                .font(.footnote)
            Spacer()
        }.padding()
    }
}

struct SettingsView: View {
    @EnvironmentObject var link: LinkState
    var body: some View {
        Form {
            Section("Device") {
                LabeledContent("Name", value: link.deviceName)
                LabeledContent("Token", value: link.token.isEmpty ? "none" : "set")
                LabeledContent("Status", value: link.status)
            }
            Section("Limit") {
                Text("Flux Link does not pool memory across devices. Each app runs inside the memory iOS gives it.")
            }
        }
    }
}

enum FluxLinkAPI {
    static func pair(_ link: LinkState, code: String) {
        guard let url = URL(string: "http://\(link.host):\(link.port)/pair") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: String] = ["code": code, "name": link.deviceName,
                                      "ios": UIDevice.current.systemVersion]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req) { data, _, _ in
            DispatchQueue.main.async {
                if let data = data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                   let token = obj["token"] {
                    link.token = token
                    link.status = "Paired as \(link.deviceName)"
                } else {
                    link.status = "Pairing failed. Check the code and the PC address."
                }
            }
        }.resume()
    }
}
