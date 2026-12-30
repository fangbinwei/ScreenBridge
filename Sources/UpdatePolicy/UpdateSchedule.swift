/// Timing only. The caller decides whether a check is permitted and how to schedule it.
public struct UpdateSchedule: Sendable {
    public let regularInterval: Double
    public let retryInterval: Double

    public init() {
        regularInterval = 86_400
        retryInterval = 3_600
    }

    public init?(regularInterval: Double, retryInterval: Double) {
        guard regularInterval.isFinite, regularInterval > 0,
              retryInterval.isFinite, retryInterval > 0 else { return nil }
        self.regularInterval = regularInterval
        self.retryInterval = retryInterval
    }

    /// Zero means due, including absent history, a clock rollback or an invalid timestamp.
    public func remainingDelay(elapsedSeconds: Double?, retry: Bool) -> Double {
        let interval = retry ? retryInterval : regularInterval
        guard let elapsedSeconds, elapsedSeconds >= 0, elapsedSeconds < interval else { return 0 }
        return interval - elapsedSeconds
    }
}
