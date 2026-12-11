import Foundation
import CoreGraphics

public struct Surface {
    public var bounds: CGRect
    public var heightMM: Double
    public var topMM: Double
    public init(bounds: CGRect, heightMM: Double, topMM: Double) {
        self.bounds = bounds; self.heightMM = heightMM; self.topMM = topMM
    }
}

public enum Crossing {
    case none
    case move(CGPoint)
    /// Keep the pointer at the edge of a protected hot corner (may trigger Mission Control).
    case hold(CGPoint)
    /// Enter at this point only after a deliberate push (EdgeResistance): the pointer is
    /// beyond the neighbor's extent, where macOS would stop it at the edge.
    case beyond(CGPoint)
}

/// Coordinates are Quartz global display points (origin at the main display's top left).
/// Physical heights and offsets are independent of the macOS display arrangement.
public enum Mapper {
    public static func cross(previous: CGPoint, proposed: CGPoint, deltaX: Double,
                             left: Surface, right: Surface, corner: Double, correctPosition: Bool = true,
                             clearance: Double = HotCornerGate.touchReach + 1,
                             protectStart: Bool = true, protectEnd: Bool = true) -> Crossing {
        guard [left, right].allSatisfy({
            $0.bounds.width > 2 && $0.bounds.height > 2 &&
            (!correctPosition || ($0.heightMM.isFinite && $0.heightMM > 0 && $0.topMM.isFinite))
        }), proposed.x.isFinite, proposed.y.isFinite, deltaX.isFinite, corner.isFinite else { return .none }

        let source: Surface, target: Surface, toRight: Bool
        let movementX = proposed.x - previous.x
        // Overlay/system events can carry zero or synthetic device deltas. An
        // observed boundary crossing takes precedence; raw delta is only needed
        // when macOS has kept the absolute position fixed at an exposed edge.
        let direction = movementX == 0 ? deltaX : movementX
        if left.bounds.contains(previous), direction > 0 {
            source = left; target = right; toRight = true
        } else if right.bounds.contains(previous), direction < 0 {
            source = right; target = left; toRight = false
        } else { return .none }

        let edge = toRight ? source.bounds.maxX : source.bounds.minX
        // The event can already be on the other display, or clamped by macOS at an
        // exposed edge. Raw delta is used only to recognize that latter case.
        let passed = toRight ? proposed.x >= edge : proposed.x < edge
        let clamped = toRight
            ? (proposed.x >= edge - 1 && previous.x + deltaX >= edge)
            : (proposed.x < edge + 1 && previous.x + deltaX < edge)
        guard passed || clamped else { return .none }

        let sourceY = min(max(proposed.y, source.bounds.minY), source.bounds.maxY - 0.001)
        let localY = sourceY - source.bounds.minY
        let held = CGPoint(x: toRight ? edge - 1 : edge, y: sourceY)
        let protection = max(0, min(corner, source.bounds.height / 2))
        if protection > 0 && ((protectStart && localY < protection) || (protectEnd && localY >= source.bounds.height - protection)) {
            // Preserve the original event at exposed native corners. Repositioning
            // a cursor that macOS has already stopped can interrupt hot corners.
            if source.bounds.contains(proposed) { return .none }
            return .hold(held)
        }
        // Without correction macOS maps rows one to one and owns every crossing along
        // the shared edge; only beyond it (a taller display's extra top or bottom, where
        // macOS would stop the pointer) is the crossing taken over below.
        var targetY = correctPosition
            ? (source.topMM + localY / source.bounds.height * source.heightMM - target.topMM)
                / target.heightMM * target.bounds.height
            : sourceY - target.bounds.minY
        let beyond = !(targetY >= 0 && targetY < target.bounds.height)
        if beyond {
            // Beyond the target's height (physical, or logical without correction):
            // enter at the nearest end of the target edge instead of stopping, so the
            // pointer can always come back. Stay clear of a hot corner's touch reach there.
            let margin = min(max(0, clearance), (target.bounds.height - 1) / 2)
            targetY = targetY < 0 ? margin : target.bounds.height - 1 - margin
        } else if !correctPosition {
            return .none
        }
        // Preserve real overshoot in physical distance. A clamped event enters 1pt in.
        let overshoot = max(1, toRight ? proposed.x - edge : edge - proposed.x)
        let ratio = correctPosition ? (source.heightMM / source.bounds.height) / (target.heightMM / target.bounds.height) : 1
        let inset = min(max(1, overshoot * ratio), target.bounds.width - 1)
        let entry = CGPoint(x: toRight ? target.bounds.minX + inset : target.bounds.maxX - inset, y: target.bounds.minY + targetY)
        return beyond ? .beyond(entry) : .move(entry)
    }
}

/// A crossing out of the main display beyond the neighbor's extent (where macOS would
/// stop the pointer) goes only after a deliberate push, so a pointer flung at that
/// edge, or into an unconfigured corner there, stays put; a configured hot corner holds
/// before this. Returning to the main display needs no push.
public struct EdgeResistance {
    /// Outward travel needed against the edge, in points.
    public static let distance = 36.0
    /// A pause longer than this starts over.
    public static let window: UInt64 = 400_000_000
    private var pushed = 0.0
    private var last: UInt64?
    public init() {}
    public mutating func passes(push: Double, at time: UInt64) -> Bool {
        if let last, time < last || time - last > Self.window { pushed = 0 }
        last = time
        pushed += abs(push)
        guard pushed >= Self.distance else { return false }
        pushed = 0
        return true
    }
    public mutating func reset() { pushed = 0; last = nil }
}
