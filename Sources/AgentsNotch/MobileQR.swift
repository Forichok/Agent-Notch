import CoreImage.CIFilterBuiltins
import Foundation

enum MobileQR {
    static func image(_ payload: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let source = filter.outputImage else { return nil }
        let quietZone = source.extent.insetBy(dx: -4, dy: -4)
        let background = CIImage(color: .white).cropped(to: quietZone)
        let scaled = source.composited(over: background).transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        // The small one-time image also needs to render on a Mac without an active GPU session.
        return CIContext(options: [.useSoftwareRenderer: true]).createCGImage(scaled, from: scaled.extent)
    }
}
