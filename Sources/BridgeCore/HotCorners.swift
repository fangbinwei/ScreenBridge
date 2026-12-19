import Foundation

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
    /// The Dock's hot-corner action code (com.apple.dock wvous-*-corner), e.g. 2 = Mission Control.
    public let action: Int
    public init(corner: ScreenCorner, modifiers: UInt64, action: Int = 2) {
        self.corner = corner; self.modifiers = modifiers; self.action = action
    }
    /// Shift is the user's "cross anyway" key, matching CGEventFlags.maskShift and
    /// the Dock's hot-corner modifier value.
    public static let shift: UInt64 = 0x20000
    public var requiresShift: Bool { modifiers & Self.shift != 0 }
    /// The modifier keys in `flags` (CGEventFlags bits) as macOS writes them: ⌃⌥⇧⌘.
    public static func modifierLabel(_ flags: UInt64) -> String {
        let keys: [(UInt64, String)] = [(1 << 18, "⌃"), (1 << 19, "⌥"), (1 << 17, "⇧"), (1 << 20, "⌘")]
        let held = keys.filter { flags & $0.0 != 0 }.map(\.1).joined()
        return held.isEmpty ? "无修饰键" : held
    }
    /// The corner's own modifiers are held, and Shift is not being used to escape it.
    public func matches(flags: UInt64) -> Bool {
        flags & modifiers == modifiers && (flags & Self.shift == 0 || requiresShift)
    }
}

/// The main display's configured corners and which of them a neighbor covers. Every
/// configured corner triggers; only a covered one guards its edge, because an exposed
/// corner stops the pointer by itself and the edge beside it is an ordinary crossing.
///
/// macOS fires an exposed corner that System Settings also uses, so firing it here as
/// well would act twice (Mission Control opens and closes at once). Such a corner is
/// `yielded`: left to the system and absent from `targets`. A covered corner is dead
/// for the system, so this app keeps it whatever System Settings says.
/// A push that is a corner being used, not a crossing.
public enum CornerPush: Equatable {
    /// A corner configured here: it fires and the pointer stays, as at a native hot corner.
    case fires(ScreenCorner)
    /// The tip of a corner the system fires: the pointer stays so the system sees it arrive.
    case leftToSystem
}

public struct HotCornerLayout {
    public let bounds: CGRect
    public let targets: [HotCornerTarget]
    public let covered: Set<ScreenCorner>
    public let yielded: Set<ScreenCorner>
    /// Every exposed corner System Settings uses, configured here or not: macOS stops
    /// the pointer there and fires it.
    public let systemFired: Set<ScreenCorner>
    public init(bounds: CGRect, targets: [HotCornerTarget], neighbors: [CGRect], system: Set<ScreenCorner> = []) {
        self.bounds = bounds
        let covered = Set(ScreenCorner.allCases.filter { $0.isCovered(in: bounds, by: neighbors) })
        let systemFired = system.subtracting(covered)
        let yielded = Set(targets.map(\.corner)).intersection(systemFired)
        self.covered = covered; self.yielded = yielded; self.systemFired = systemFired
        self.targets = targets.filter { !yielded.contains($0.corner) }
    }
    /// The pointer is in the tip (`reach` points) of a corner the system fires. It must
    /// stay there: whatever the routing says lies beyond that edge, moving it to a
    /// neighbor would take the corner away from the system.
    public func leftToSystem(at point: CGPoint, reach: Double) -> Bool {
        guard bounds.contains(point) else { return false }
        return systemFired.contains { corner in
            let tip = corner.point(in: bounds)
            return abs(point.x - tip.x) < reach && abs(point.y - tip.y) < reach
        }
    }
    /// The configured corner whose trigger area (`reach` points from the corner itself)
    /// holds `point`, with its modifiers held. A pointer macOS has stopped there must
    /// trigger the corner, whatever the routing says lies beyond that edge.
    public func triggering(at point: CGPoint, flags: UInt64, reach: Double) -> ScreenCorner? {
        guard bounds.contains(point) else { return nil }
        return targets.first { target in
            let corner = target.corner.point(in: bounds)
            return abs(point.x - corner.x) < reach && abs(point.y - corner.y) < reach && target.matches(flags: flags)
        }?.corner
    }
    /// What a push at the edge means for the corner the pointer is in, when the routing
    /// calls it a crossing. Only a pointer that was already on this display is pushing
    /// into its corner; one that macOS has just put there from a neighbor is arriving,
    /// and its crossing goes on (corrected, or kept clear of the corner).
    public func push(previous: CGPoint, point: CGPoint, flags: UInt64, reach: Double) -> CornerPush? {
        guard bounds.contains(previous) else { return nil }
        if let corner = triggering(at: point, flags: flags, reach: reach) { return .fires(corner) }
        return leftToSystem(at: point, reach: HotCornerGate.touchReach) ? .leftToSystem : nil
    }
    /// Corners that hold a crossing now: configured, their modifiers held, and covered.
    public func protectedCorners(previous: CGPoint, flags: UInt64) -> Set<ScreenCorner> {
        guard bounds.contains(previous) else { return [] }
        return Set(targets.filter { $0.matches(flags: flags) && covered.contains($0.corner) }.map(\.corner))
    }
}

/// One activation per visit. By default the pointer must reach the corner itself, like
/// the native hot corner, so controls near the corner stay usable; `reach` widens
/// that trigger area, never beyond the protection band (`radius`).
public struct HotCornerGate {
    /// The native size, and the default trigger area.
    public static let touchReach = 4.0
    private let bounds: CGRect
    private let targets: [HotCornerTarget]
    private let radius: Double
    private let reach: Double
    private var latched: Set<ScreenCorner> = []
    public init(bounds: CGRect, targets: [HotCornerTarget], radius: Double = 48, reach: Double = touchReach) {
        self.bounds = bounds; self.targets = targets
        self.radius = max(0, min(radius, min(bounds.width, bounds.height) / 2))
        self.reach = reach.isFinite ? min(max(1, reach), self.radius) : min(Self.touchReach, self.radius)
    }
    /// A gate rebuilt because another corner changed (a display plugged in, a corner
    /// handed to the system) must not let a corner the pointer still rests in fire
    /// again. Latches carry over for the same display and an unchanged corner.
    public mutating func keepLatches(of old: HotCornerGate) {
        guard old.bounds == bounds else { return }
        latched = old.latched.filter { corner in
            guard let now = targets.first(where: { $0.corner == corner }),
                  let before = old.targets.first(where: { $0.corner == corner }) else { return false }
            return now.modifiers == before.modifiers && now.action == before.action
        }
    }
    public mutating func rearmIfAway(point: CGPoint) {
        // Moving farther outside the main screen must not toggle Mission Control again.
        guard bounds.contains(point) else { return }
        for corner in Array(latched) {
            let p = corner.point(in: bounds)
            if abs(point.x - p.x) > radius + 16 || abs(point.y - p.y) > radius + 16 { latched.remove(corner) }
        }
    }
    public mutating func visit(previous: CGPoint, point: CGPoint, flags: UInt64) -> Bool {
        activation(previous: previous, point: point, flags: flags) != nil
    }
    /// Only the corner itself triggers, whether the pointer moved there freely or was
    /// held at the edge while pushing: the protection band blocks crossings, it is not
    /// a larger trigger area. Held at the edge, the pointer slides into the corner.
    public mutating func activation(previous: CGPoint, point: CGPoint, flags: UInt64) -> ScreenCorner? {
        rearmIfAway(point: point)
        guard radius > 0, bounds.contains(previous), bounds.contains(point) else { return nil }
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
/// to its neighbor while the pointer stays in the band. Release by moving inward or
/// by sliding out of the band along the edge, never by pushing farther
/// outward. This state is independent of Mission Control's foreground window.
public struct CornerBarrier {
    private let bounds: CGRect
    private let band: Double
    public private(set) var active: ScreenCorner?
    private var releasing: ScreenCorner?
    /// Inward device travel since the last event that had an outward component.
    private var inwardTravel = 0.0
    /// The pointer is held at the edge itself, so release needs real inward travel:
    /// hand tremor at the edge must not reopen the crossing (the same 24 pt margin the
    /// old inset hold left before a crossing), and neither can a lone single-axis
    /// event that a mouse interleaves into a diagonal toward the neighbor.
    public static let releaseTravel = 24.0
    public init(bounds: CGRect, band: Double) {
        self.bounds = bounds
        self.band = max(0, min(band, min(bounds.width, bounds.height) / 2))
    }
    /// The corner this barrier is holding, or letting go of while the pointer is still
    /// near it. A barrier kept across a settings change must have this corner unchanged.
    public var engaged: ScreenCorner? { active ?? releasing }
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
        // Stop at the main display's own edge, as at an exposed corner. An inset stop
        // made every further push travel back to the edge and snap in again (a jittering
        // wall); inside the main display nothing is corrected.
        let held = bounds.contains(point) ? point
            : CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX - 1),
                      y: min(max(point.y, bounds.minY), bounds.maxY - 1))
        // Judge the band where the pointer is kept, not where the event points: sliding
        // along the edge out of the band ends the barrier even while pushing outward,
        // exactly as an untriggered corner protects only the band.
        let leftBand = right ? held.x < bounds.maxX - band : held.x >= bounds.minX + band
        let verticalBand = bottom ? held.y < bounds.maxY - band : held.y >= bounds.minY + band
        if leftBand || verticalBand { active = nil; return nil }
        return held == point ? nil : held
    }
}
