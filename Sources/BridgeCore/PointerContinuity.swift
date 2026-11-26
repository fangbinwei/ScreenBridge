import Foundation

/// Tracks the corrected input origin without waiting for a positioning echo.
/// Record completion after synchronous positioning; older queued events still
/// describe the previous origin and must not undo it.
public struct PointerContinuity {
    public private(set) var previous: CGPoint?
    private var relocatedAt: UInt64 = 0
    public init(previous: CGPoint? = nil) { self.previous = previous }
    public mutating func observe(_ point: CGPoint) { previous = point }
    public mutating func relocated(to point: CGPoint, at completed: UInt64) {
        previous = point
        relocatedAt = completed
    }
    public func accepts(timestamp: UInt64) -> Bool {
        relocatedAt == 0 || timestamp == 0 || timestamp > relocatedAt
    }
}
