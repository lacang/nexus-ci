#if os(iOS)
import SwiftUI
import AVFoundation
import UIKit

/// In-app QR scanner for the desktop-generated DSH pairing QR code.
/// The scanned value is never displayed, logged or persisted here; it goes straight
/// to the pairing parser in the caller.
struct DSHQRScannerSheet: View {
    let onCode: (String) -> Void
    let onManualEntry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            DSHQRScannerView(onCode: { code in
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onCode(code)
                dismiss()
            }, onError: { message in
                errorMessage = message
            })
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }
                    Spacer()
                    Text(CoreL10n.string("扫描配对二维码")).font(.headline).foregroundStyle(.white)
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(errorMessage == nil ? 0.9 : 0.2), lineWidth: 3)
                    .frame(width: 260, height: 260)

                Spacer()

                VStack(spacing: 10) {
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button(CoreL10n.string("改用粘贴链接或手动输入")) {
                            dismiss()
                            onManualEntry()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                    } else {
                        Text(CoreL10n.string("在电脑端 DSH「移动访问」中生成配对二维码"))
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Text(CoreL10n.string("配对链接含一次性配对码，请勿截图或分享"))
                            .font(NexusFont.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .padding(.bottom, 36)
                .padding(.top, 16)
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct DSHQRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> DSHQRScannerController {
        let controller = DSHQRScannerController()
        controller.onCode = onCode
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: DSHQRScannerController, context: Context) {
        uiViewController.onCode = onCode
        uiViewController.onError = onError
    }
}

@MainActor
final class DSHQRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let sessionQueue = DispatchQueue(label: "com.tianshu.nexus.dsh.qr")
    private var configured = false
    private var handled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startSession()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopSession()
    }

    private func configure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            setupSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    if granted {
                        self?.setupSession()
                    } else {
                        self?.onError?(CoreL10n.string("未授予相机权限。请在 iPhone「设置 → 隐私与安全性 → 相机」中允许天枢使用相机，或改用粘贴配对链接/手动输入。"))
                    }
                }
            }
        default:
            onError?(CoreL10n.string("相机权限被拒绝。请在 iPhone「设置 → 隐私与安全性 → 相机」中允许天枢使用相机，或改用粘贴配对链接/手动输入。"))
        }
    }

    private func setupSession() {
        guard !configured else { return }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            onError?(CoreL10n.string("此设备没有可用相机（模拟器不支持扫码）。请改用粘贴配对链接或手动输入。"))
            return
        }
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            }
        }
        session.commitConfiguration()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        configured = true
        startSession()
    }

    private func startSession() {
        guard configured, !session.isRunning else { return }
        let session = self.session
        sessionQueue.async {
            if !session.isRunning { session.startRunning() }
        }
    }

    private func stopSession() {
        guard session.isRunning else { return }
        let session = self.session
        sessionQueue.async {
            if session.isRunning { session.stopRunning() }
        }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject })
            .first(where: { $0.type == .qr })?.stringValue, !code.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.handled else { return }
            self.handled = true
            self.onCode?(code)
        }
    }
}
#endif
