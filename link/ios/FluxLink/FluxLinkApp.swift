import SwiftUI

// Flux Link companion skeleton for iPad (5th gen, iPadOS 16) and iPhone SE 3.
// Pair with the PC with a 6-digit code, then choose worker mode or control.
@main
struct FluxLinkApp: App {
    @StateObject var link = LinkState()
    var body: some Scene {
        WindowGroup {
            TabView {
                PairView().environmentObject(link).tabItem { Label("Pair", systemImage: "qrcode") }
                WorkerView().environmentObject(link).tabItem { Label("Worker", systemImage: "cpu") }
                ControlView().environmentObject(link).tabItem { Label("Control", systemImage: "gamecontroller") }
                SettingsView().environmentObject(link).tabItem { Label("Settings", systemImage: "gearshape") }
            }
        }
    }
}

struct LinkState: ObservableObject {
    @Published var host: String = "flux.local"
    @Published var port: Int = 8765
    @Published var token: String = ""
    @Published var deviceName: String = "iPad1"
    @Published var status: String = "Not paired"
    @Published var workerOn: Bool = true
    @Published var controlOn: Bool = false
}
