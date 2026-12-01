import SwiftUI
import AVFoundation
import SurveyCore

/// 艦の鍵の QR をカメラで読む。読めたら震えて閉じる。艦の QR でなければ閉じずに読み続ける。
struct ShipQRSheet: View {
    /// 読んだ文字を渡す。受け取ったら true（閉じる）、違う QR なら false（読み続ける）。
    var accept: (String) -> Bool
    var close: () -> Void
    @State private var note = "枠の中に QR を入れてください。"

    var body: some View {
        ZStack {
            ShipQRCamera { text in
                if accept(text) { return true }
                note = "艦の QR ではありません。艦の画面に出た QR を読んでください。"
                return false
            } denied: { message in
                note = message
            }
            .ignoresSafeArea()
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white, lineWidth: 4)
                .frame(width: 260, height: 260)
                .accessibilityHidden(true)
            VStack {
                Text(note)
                    .font(SurveyType(18, .heavy))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .padding(14)
                    .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.top, 60)
                    .accessibilityIdentifier("ship-qr-note")
                Spacer()
                Button(action: close) {
                    Text("やめる")
                        .font(SurveyType(20, .heavy))
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .foregroundStyle(Color.black)
                }
                .buttonStyle(.plain)
                .padding(24)
                .accessibilityIdentifier("ship-qr-cancel")
            }
        }
        .background(Color.black)
    }
}

struct ShipQRCamera: UIViewControllerRepresentable {
    var found: (String) -> Bool
    var denied: (String) -> Void

    func makeUIViewController(context: Context) -> ShipQRCameraController {
        let controller = ShipQRCameraController()
        controller.found = found
        controller.denied = denied
        return controller
    }

    func updateUIViewController(_ controller: ShipQRCameraController, context: Context) {
        controller.found = found
        controller.denied = denied
    }
}

final class ShipQRCameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var found: ((String) -> Bool)?
    var denied: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "arts.survey.ship.qr")
    private var preview: AVCaptureVideoPreviewLayer?
    private var holding = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.configure() : self.refuse() }
            }
        default:
            refuse()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    private func refuse() {
        denied?("カメラが許可されていません。設定アプリ →「測量」→ カメラ をオンにしてください。")
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            denied?("カメラが使えません。")
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            denied?("カメラが使えません。")
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.insertSublayer(layer, at: 0)
        preview = layer
        let session = self.session
        queue.async { session.startRunning() }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        guard let text = texts.first else { return }
        // 受け手は main キューに置いた（setMetadataObjectsDelegate の queue: .main）。
        MainActor.assumeIsolated { self.handle(text) }
    }

    private func handle(_ text: String) {
        guard !holding else { return }
        holding = true
        if found?(text) == true {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let session = self.session
            queue.async { session.stopRunning() }
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.holding = false }
        }
    }
}
