import AVFoundation
import SwiftUI
import UIKit
import VisionKit

@MainActor
struct InvitationScanner: View {
    let onRead: (MobileInvitation) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var state: ScannerState = .checking
    @State private var showedInvalidCode = false

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .checking:
                    ProgressView(tr("Checking camera access…", "Проверка доступа к камере…"))
                case .ready:
                    camera
                case .problem(let problem):
                    problemView(problem)
                case .finished:
                    Color(.systemBackground)
                }
            }
            .navigationTitle(tr("Scan QR Code", "Сканирование QR-кода"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel", "Отмена")) {
                        state = .finished
                        dismiss()
                    }
                }
            }
        }
        .task {
            guard !Task.isCancelled, state != .finished else { return }
            if DataScannerViewController.isSupported,
               AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard !Task.isCancelled else { return }
            refreshCamera()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshCamera()
            }
        }
    }

    private var camera: some View {
        ZStack {
            Color.black
            if scenePhase == .active {
                CameraPreview(
                    onRead: finish,
                    onInvalidCode: showInvalidCode,
                    onUnavailable: { refreshCamera(afterFailure: true) }
                )
                .accessibilityHidden(true)

                GeometryReader { geometry in
                    let size = min(320, min(geometry.size.width, geometry.size.height) * 0.7)
                    ScannerCorners()
                        .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        .shadow(color: .black.opacity(0.7), radius: 2)
                        .frame(width: size, height: size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                Text(tr("Aim at the QR code in Agent Notch on your Mac.",
                        "Наведите камеру на QR-код в Agent Notch на Mac."))
                    .font(.body)
                if showedInvalidCode {
                    Text(invalidCodeMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity)
            .background(.regularMaterial)
        }
    }

    private func problemView(_ problem: CameraProblem) -> some View {
        ScrollView {
            ContentUnavailableView {
                Label(problem.title, systemImage: "camera.fill")
            } description: {
                Text(problem.message)
            } actions: {
                if problem == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button(tr("Open Settings", "Открыть настройки")) {
                        openURL(settings)
                    }
                    .buttonStyle(.borderedProminent)
                } else if problem == .unavailable {
                    Button(tr("Try Again", "Повторить")) {
                        refreshCamera()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .defaultScrollAnchor(.center)
    }

    private func refreshCamera(afterFailure: Bool = false) {
        guard state != .finished else { return }
        guard DataScannerViewController.isSupported else {
            state = .problem(.unsupported)
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            state = .checking
        case .authorized:
            state = !afterFailure && DataScannerViewController.isAvailable ? .ready : .problem(.unavailable)
        case .denied:
            state = .problem(.denied)
        case .restricted:
            state = .problem(.restricted)
        @unknown default:
            state = .problem(.unavailable)
        }
    }

    private func finish(_ invitation: MobileInvitation) {
        guard state == .ready, scenePhase == .active else { return }
        state = .finished
        dismiss()
        onRead(invitation)
    }

    private var invalidCodeMessage: String {
        tr("This QR code is invalid or has expired. Get a new code on your Mac.",
           "Этот QR-код недействителен или устарел. Откройте новый код на Mac.")
    }

    private func showInvalidCode() {
        guard state == .ready, scenePhase == .active, !showedInvalidCode else { return }
        showedInvalidCode = true
        UIAccessibility.post(notification: .announcement, argument: invalidCodeMessage)
    }

    private enum ScannerState: Equatable {
        case checking
        case ready
        case problem(CameraProblem)
        case finished
    }

    private enum CameraProblem: Equatable {
        case unsupported, denied, restricted, unavailable

        var title: String {
            switch self {
            case .unsupported, .unavailable:
                tr("Scanner Unavailable", "Сканер недоступен")
            case .denied, .restricted:
                tr("Camera Access", "Доступ к камере")
            }
        }

        var message: String {
            switch self {
            case .unsupported:
                tr("This device can’t scan QR codes with Agent Notch.",
                   "Agent Notch не может сканировать QR-коды на этом устройстве.")
            case .denied:
                tr("Allow camera access for Agent Notch in Settings.",
                   "Разрешите Agent Notch доступ к камере в настройках.")
            case .restricted:
                tr("Camera access is restricted on this device.",
                   "Доступ к камере на этом устройстве ограничен.")
            case .unavailable:
                tr("The camera is unavailable. Try again.",
                   "Камера недоступна. Попробуйте ещё раз.")
            }
        }
    }
}

private struct CameraPreview: UIViewControllerRepresentable {
    let onRead: (MobileInvitation) -> Void
    let onInvalidCode: () -> Void
    let onUnavailable: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(preview: self)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                               isGuidanceEnabled: false)
        let coordinator = context.coordinator
        scanner.delegate = coordinator
        scanner.view.accessibilityElementsHidden = true
        Task { @MainActor [weak scanner, weak coordinator] in
            guard let scanner, let coordinator, scanner.delegate === coordinator else { return }
            do {
                try scanner.startScanning()
            } catch {
                coordinator.reportUnavailable(scanner)
            }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.preview = self
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.delegate = nil
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var preview: CameraPreview
        private var finished = false

        init(preview: CameraPreview) {
            self.preview = preview
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !finished, scanner.delegate === self else { return }
            for item in items {
                guard case .barcode(let barcode) = item else { continue }
                if let payload = barcode.payloadStringValue, let invitation = try? MobileInvitation.parse(payload) {
                    finished = true
                    scanner.stopScanning()
                    preview.onRead(invitation)
                    return
                }
                preview.onInvalidCode()
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            reportUnavailable(scanner)
        }

        func reportUnavailable(_ scanner: DataScannerViewController) {
            guard !finished, scanner.delegate === self else { return }
            finished = true
            scanner.stopScanning()
            preview.onUnavailable()
        }
    }
}

private struct ScannerCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let length = min(rect.width, rect.height) * 0.15
        let corners: [(x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat)] = [
            (rect.minX, rect.minY, 1, 1),
            (rect.maxX, rect.minY, -1, 1),
            (rect.minX, rect.maxY, 1, -1),
            (rect.maxX, rect.maxY, -1, -1)
        ]
        return Path { path in
            for corner in corners {
                path.move(to: CGPoint(x: corner.x, y: corner.y + corner.dy * length))
                path.addLine(to: CGPoint(x: corner.x, y: corner.y))
                path.addLine(to: CGPoint(x: corner.x + corner.dx * length, y: corner.y))
            }
        }
    }
}
