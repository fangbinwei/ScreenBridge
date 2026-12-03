import Foundation

/// Leave enough room for the rendered pointer, whose hotspot alone can be
/// inside a display while most of its image lies on the neighboring display.
public enum CornerStop {
    public static func point(_ point: CGPoint, in bounds: CGRect, clearance: Double = 24) -> CGPoint {
        // Whole points: the pointer is placed at integer coordinates, so a fractional
        // inset would round outside this box and be corrected again on every move.
        let inset = floor(min(max(1, clearance), min(bounds.width, bounds.height) / 4))
        return CGPoint(x: min(max(point.x, bounds.minX + inset), bounds.maxX - inset),
                       y: min(max(point.y, bounds.minY + inset), bounds.maxY - inset))
    }
}

public enum ScreenCorner: String, CaseIterable {
    case topLeft = "tl", topRight = "tr", bottomLeft = "bl", bottomRight = "br"
    public func point(in bounds: CGRect) -> CGPoint {
        CGPoint(x: self == .topRight || self == .bottomRight ? bounds.maxX - 1 : bounds.minX,
                y: self == .bottomLeft || self == .bottomRight ? bounds.maxY - 1 : bounds.minY)
    }
    public func isCovered(in bounds: CGRect, by neighbors: [CGRect]) -> Bool {
        let p = point(in: bounds)
        let right = self == .topRight || self == .bottomRight
        let bottom = self == .bottomLeft || self == .bottomRight
        let outsideX = CGPoint(x: right ? bounds.maxX + 0.5 : bounds.minX - 0.5, y: p.y)
        let outsideY = CGPoint(x: p.x, y: bottom ? bounds.maxY + 0.5 : bounds.minY - 0.5)
        return neighbors.contains { $0.contains(outsideX) || $0.contains(outsideY) }
    }
}

public struct HotCornerTarget {
    public let corner: ScreenCorner
    public let modifiers: UInt64
    public init(corner: ScreenCorner, modifiers: UInt64) { self.corner = corner; self.modifiers = modifiers }
    /// Shift is the user's "cross anyway" key, matching CGEventFlags.maskShift and
    /// the Dock's hot-corner modifier value.
    public static let shift: UInt64 = 0x20000
    public var requiresShift: Bool { modifiers & Self.shift != 0 }
    /// The corner's own modifiers are held, and Shift is not being used to escape it.
    public func matches(flags: UInt64) -> Bool {
        flags & modifiers == modifiers && (flags & Self.shift == 0 || requiresShift)
    }
}

/// One activation per visit. Free movement must reach the corner itself, like the
/// native hot corner, so controls near the corner stay usable. A crossing that the
/// router holds at a covered corner counts across the whole protection band,
/// because the covered corner point itself cannot be reached.
public struct HotCornerGate {
    public static let touchReach = 4.0
    private let bounds: CGRect
    private let targets: [HotCornerTarget]
    private let radius: Double
    private var latched: Set<ScreenCorner> = []
    public init(bounds: CGRect, targets: [HotCornerTarget], radius: Double = 48) {
        self.bounds = bounds; self.targets = targets
        self.radius = max(0, min(radius, min(bounds.width, bounds.height) / 2))
    }
    public mutating func rearmIfAway(point: CGPoint) {
        // Moving farther outside the main screen must not toggle Mission Control again.
        guard bounds.contains(point) else { return }
        for corner in Array(latched) {
            let p = corner.point(in: bounds)
            if abs(point.x - p.x) > radius + 16 || abs(point.y - p.y) > radius + 16 { latched.remove(corner) }
        }
    }
    public mutating func visit(previous: CGPoint, point: CGPoint, flags: UInt64, pushed: Bool = false) -> Bool {
        activation(previous: previous, point: point, flags: flags, pushed: pushed) != nil
    }
    /// `pushed` is true only when the router held an outward crossing at the corner.
    public mutating func activation(previous: CGPoint, point: CGPoint, flags: UInt64, pushed: Bool = false) -> ScreenCorner? {
        rearmIfAway(point: point)
        guard radius > 0, bounds.contains(previous), bounds.contains(point) else { return nil }
        let reach = pushed ? radius : min(radius, Self.touchReach)
        for target in targets where !latched.contains(target.corner) {
            let p = target.corner.point(in: bounds)
            if abs(point.x - p.x) < reach && abs(point.y - p.y) < reach && target.matches(flags: flags) {
                latched.insert(target.corner)
                return target.corner
            }
        }
        return nil
    }
}

/// Once a protected corner is entered, an outward event cannot transfer ownership
/// to its neighbor. Release by moving inward past the band, never by pushing farther
/// outward. This state is independent of Mission Control's foreground window.
public struct CornerBarrier {
    private let bounds: CGRect
    private let band: Double
    public private(set) var active: ScreenCorner?
    private var releasing: ScreenCorner?
    /// Inward device travel since the last event that had an outward component.
    private var inwardTravel = 0.0
    /// Enough for one ordinary inward event, but not for a lone single-axis event
    /// that a mouse interleaves into a diagonal toward the neighbor.
    public static let releaseTravel = 2.0
    public init(bounds: CGRect, band: Double) {
        self.bounds = bounds
        self.band = max(0, min(band, min(bounds.width, bounds.height) / 2))
    }
    public mutating func arm(_ corner: ScreenCorner) {
        if band > 0 && releasing == nil { active = corner; inwardTravel = 0 }
    }
    public mutating func clear() { active = nil; releasing = nil; inwardTravel = 0 }

    /// Device motion is the escape signal even if the absolute coordinate still
    /// belongs to the neighboring screen after a warp. Skip the router as well,
    /// so its ordinary corner hold cannot immediately capture the pointer again.
    /// `escape` means the user holds Shift for a corner that does not require it;
    /// it has no effect unless a barrier is active.
    public mutating func shouldBypass(point: CGPoint, delta: CGPoint, escape: Bool) -> Bool {
        if let corner = active {
            let right = corner == .topRight || corner == .bottomRight
            let bottom = corner == .bottomLeft || corner == .bottomRight
            let x = right ? -delta.x : delta.x, y = bottom ? -delta.y : delta.y   // > 0 is inward
            // A diagonal toward the neighbor is not a release (README 0.2.4), also when
            // the device reports it as alternating single-axis events. Motion with
            // an outward component stays in constrain(), which lets it slide inside
            // the main display and releases once it leaves the band.
            if x < 0 || y < 0 { inwardTravel = 0 } else { inwardTravel += x + y }
            guard escape || inwardTravel >= Self.releaseTravel else { return false }
            releasing = corner; active = nil; inwardTravel = 0
            return true
        } else if let corner = releasing {
            let p = corner.point(in: bounds)
            if abs(point.x - p.x) > band + 16 || abs(point.y - p.y) > band + 16 {
                // Clear anywhere, including on the neighbor. Still pass this event:
                // its predecessor can be a stale coordinate on the neighbor, which the
                // router would misread as a crossing back into the main display.
                releasing = nil
            }
            return true
        }
        return false
    }
    public mutating func constrain(_ point: CGPoint) -> CGPoint? {
        guard let corner = active, point.x.isFinite, point.y.isFinite else { return nil }
        let right = corner == .topRight || corner == .bottomRight
        let bottom = corner == .bottomLeft || corner == .bottomRight
        let leftBand = right ? point.x < bounds.maxX - band : point.x >= bounds.minX + band
        let verticalBand = bottom ? point.y < bounds.maxY - band : point.y >= bounds.minY + band
        if bounds.contains(point) && (leftBand || verticalBand) { active = nil; return nil }
        let held = CornerStop.point(point, in: bounds, clearance: min(24, band / 2))
        return held == point ? nil : held
    }
}
