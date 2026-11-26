import Foundation

/// Some input providers deliver raw Mach ticks although CGEventTimestamp is
/// documented as roughly nanoseconds since startup. Normalize both observed
/// representations before comparing against DispatchTime.uptimeNanoseconds.
public struct PointerEventClock {
    private let nanosecondsPerTick: Double
    public init(numerator: UInt32, denominator: UInt32) {
        nanosecondsPerTick = Double(numerator) / Double(max(1, denominator))
    }

    public func normalize(_ timestamp: UInt64, now: UInt64) -> UInt64? {
        guard timestamp > 0 else { return nil }
        let raw = Double(timestamp), reference = Double(now)
        let converted = raw * nanosecondsPerTick
        let best = abs(raw - reference) <= abs(converted - reference) ? raw : converted
        // Unknown clocks must not become a permanent input-drop condition.
        // Only use a timestamp as ordering evidence when its clock is plausible.
        guard best.isFinite, best >= 0, best < Double(UInt64.max),
              abs(best - reference) <= 250_000_000 else { return nil }
        return UInt64(best.rounded())
    }
}
