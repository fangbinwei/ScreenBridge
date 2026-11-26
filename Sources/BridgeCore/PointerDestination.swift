import Foundation

/// The HID transport accepts integer logical coordinates. Keep quantization
/// inside the chosen display, including negative and fractional bounds.
public enum PointerDestination {
    public static func rounded(_ point: CGPoint, in bounds: CGRect) -> CGPoint? {
        guard point.x.isFinite, point.y.isFinite, bounds.contains(point) else { return nil }
        let minX = ceil(bounds.minX), minY = ceil(bounds.minY)
        let maxX = ceil(bounds.maxX) - 1, maxY = ceil(bounds.maxY) - 1
        guard minX <= maxX, minY <= maxY else { return nil }
        return CGPoint(x: min(max(point.x.rounded(), minX), maxX),
                       y: min(max(point.y.rounded(), minY), maxY))
    }
}
