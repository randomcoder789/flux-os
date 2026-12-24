import SwiftUI

// Flux Link companion for iPad (5th gen, iPadOS 16) and iPhone SE 3.
// Pair with the PC by QR code or 6-digit code, then send files, photos, links
// and clipboard text, and (if you turn it on) run small jobs from the PC.
@main
struct FluxLinkApp: App {
    @StateObject var link = LinkState()
    var body: some Scene {
        WindowGroup {
            TabView {
                PairView().environmentObject(link).tabItem { Label("Pair", systemImage: "qrcode") }
                ShareView().environmentObject(link).tabItem { Label("Share", systemImage: "square.and.arrow.up") }
                DevicesView().environmentObject(link).tabItem { Label("Devices", systemImage: "ipad.and.iphone") }
                SettingsView().environmentObject(link).tabItem { Label("Settings", systemImage: "gearshape") }
            }
        }
    }
}
