import SwiftUI
import AVFoundation

// Camera QR scanner for fluxlink://host:port/pair?code=NNNNNN&name=NAME
struct QRScannerView: UIViewControllerRepresentable {
    var onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> ScannerController {
        let vc = ScannerController()
        vc.coordinator = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let parent: QRScannerView
        var done = false
        init(_ parent: QRScannerView) { self.parent = parent }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard !done else { return }
            for obj in objects {
                if let m = obj as? AVMetadataMachineReadableCodeObject,
                   m.type == .qr, let value = m.stringValue, value.lowercased().hasPrefix("fluxlink://") {
                    done = true
                    DispatchQueue.main.async {
                        self.parent.onCode(value)
                        self.parent.dismiss()
                    }
                    return
                }
            }
        }
    }

    final class ScannerController: UIViewController {
        weak var coordinator: QRScannerView.Coordinator?
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else {
                showHint("No camera, or camera access is off. Allow Camera in Settings, or type the code by hand.")
                return
            }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(coordinator, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) {
                    output.metadataObjectTypes = [.qr]
                }
            }
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.frame = view.bounds
            layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer)
            preview = layer
            DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if session.isRunning { session.stopRunning() }
        }

        private func showHint(_ text: String) {
            let label = UILabel()
            label.text = text
            label.textColor = .white
            label.numberOfLines = 0
            label.textAlignment = .center
            label.frame = view.bounds.insetBy(dx: 24, dy: 0)
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(label)
        }
    }
}

// Parse a fluxlink:// QR text into host, port, code and name.
struct FluxLinkQR {
    let host: String
    let port: Int
    let code: String
    let deviceName: String?

    init?(url: String) {
        guard let comps = URLComponents(string: url), comps.scheme?.lowercased() == "fluxlink",
              let h = comps.host, !h.isEmpty else { return nil }
        host = h
        port = comps.port ?? 8765
        let items = Dictionary(comps.queryItems?.map { ($0.name, $0.value ?? "") } ?? [], uniquingKeysWith: { a, _ in a })
        guard let c = items["code"], !c.isEmpty else { return nil }
        code = c
        deviceName = items["name"]
    }
}
