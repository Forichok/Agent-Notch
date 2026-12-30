import CoreImage
import Foundation
import NotchCore

@main
struct QRChecks {
    static func main() throws {
        let endpoint = MobileEndpoint(host: "192.168.10.100", port: 47836, pin: String(repeating: "a1b2", count: 16))
        let invitation = MobileInvitation(endpoint: endpoint, code: String(repeating: "A", count: 43),
                                          expiresAt: Date().timeIntervalSince1970 + 60)
        func fail(_ step: String) -> Never { print("FAIL QR \(step)"); exit(1) }
        guard try MobileInvitation.parse(invitation.payload) == invitation else { fail("round trip") }
        guard let image = MobileQR.image(invitation.payload) else { fail("rendering") }
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(options: [.useSoftwareRenderer: true]),
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { fail("detector") }
        guard let feature = detector.features(in: CIImage(cgImage: image)).first as? CIQRCodeFeature,
              let value = feature.messageString else { fail("decoding \(image.width)x\(image.height)") }
        guard try MobileInvitation.parse(value) == invitation else { fail("payload mismatch") }
        print("OK Mac QR image decodes to the exact invitation")
    }
}
