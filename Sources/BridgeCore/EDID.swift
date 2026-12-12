import Foundation

/// The parts of a display's EDID this app needs: who made it (to match it to a
/// CGDirectDisplayID) and the size of its picture in millimeters.
///
/// macOS's CGDisplayScreenSize is often off by a few percent, with the wrong aspect
/// ratio: it appears to come from the EDID's whole-centimeter size. The preferred
/// detailed timing descriptor carries the image size in whole millimeters, which is
/// within a millimeter of the published active area on the displays checked.
public struct EDIDInfo: Equatable {
    public let vendor: UInt32
    public let product: UInt32
    public let serial: UInt32
    /// Image size in millimeters in the panel's native orientation; nil when the
    /// EDID does not give one.
    public let size: PhysicalSize?

    public static func parse(_ bytes: [UInt8]) -> EDIDInfo? {
        let header: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        guard bytes.count >= 128, Array(bytes[0..<8]) == header else { return nil }
        let vendor = UInt32(bytes[8]) << 8 | UInt32(bytes[9])
        let product = UInt32(bytes[10]) | UInt32(bytes[11]) << 8
        let serial = UInt32(bytes[12]) | UInt32(bytes[13]) << 8 | UInt32(bytes[14]) << 16 | UInt32(bytes[15]) << 24
        var size: PhysicalSize?
        // Four 18-byte descriptors; a detailed timing has a nonzero pixel clock. The
        // first one is the preferred (native) timing.
        for offset in stride(from: 54, through: 108, by: 18) {
            let d = Array(bytes[offset..<offset + 18])
            guard d[0] != 0 || d[1] != 0 else { continue }
            let width = Double(Int(d[12]) | Int(d[14] & 0xF0) << 4)
            let height = Double(Int(d[13]) | Int(d[14] & 0x0F) << 8)
            if width > 0 && height > 0 { size = PhysicalSize(width: width, height: height) }
            break
        }
        return EDIDInfo(vendor: vendor, product: product, serial: serial, size: size)
    }

    /// The EDID of the display macOS reports with these numbers. An equal serial wins.
    /// When a serial is not reported on either side, the model alone decides, and only
    /// if it is connected once; two different serials are two different displays.
    public static func match(vendor: UInt32, product: UInt32, serial: UInt32, in all: [EDIDInfo]) -> EDIDInfo? {
        let models = all.filter { $0.vendor == vendor && $0.product == product }
        if serial != 0, let exact = models.first(where: { $0.serial == serial }) { return exact }
        guard models.count == 1, let only = models.first, serial == 0 || only.serial == 0 else { return nil }
        return only
    }

    /// The size for a display shown `pixelWidth` × `pixelHeight` (any orientation):
    /// turned to match, and only when its shape agrees with the pixels (pixels are
    /// square), so a bogus or placeholder value is never used.
    public func size(forPixelWidth pixelWidth: Double, height pixelHeight: Double) -> PhysicalSize? {
        guard let size, size.valid, pixelWidth > 0, pixelHeight > 0 else { return nil }
        let turned = (size.width > size.height) != (pixelWidth > pixelHeight) && pixelWidth != pixelHeight
        let oriented = turned ? PhysicalSize(width: size.height, height: size.width) : size
        let shape = (oriented.width / oriented.height) / (pixelWidth / pixelHeight)
        guard abs(shape - 1) <= 0.02 else { return nil }
        return oriented
    }
}
