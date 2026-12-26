import Foundation
import CoreGraphics
import BridgeCore

/// Regression checks for corner protection, crossing behavior and calibration.
func runReviewChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    func node(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ScreenNode {
        ScreenNode(id: id, bounds: CGRect(x: x, y: y, width: w, height: h), size: PhysicalSize(width: w / 4, height: h / 4))
    }
    let main = CGRect(x: 0, y: 0, width: 2048, height: 1152)

    check("Shift is not an escape when no corner barrier is active") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        if barrier.shouldBypass(point: CGPoint(x: 1000, y: 500), delta: CGPoint(x: 5, y: 0), escape: true) {
            XCTFail("Shift bypassed routing without an active corner")
        }
    }
    check("Escaping onto a neighbor does not leave routing bypassed elsewhere") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        if !barrier.shouldBypass(point: CGPoint(x: 2047, y: 0), delta: .zero, escape: true) { XCTFail("Escape ignored") }
        // The clearing event itself still passes natively.
        if !barrier.shouldBypass(point: CGPoint(x: 2600, y: 600), delta: CGPoint(x: 5, y: 0), escape: false) {
            XCTFail("Clearing event on the neighbor was routed")
        }
        if barrier.shouldBypass(point: CGPoint(x: 2605, y: 600), delta: CGPoint(x: 5, y: 0), escape: false) {
            XCTFail("Release state stuck after leaving the corner on the neighbor")
        }
        if barrier.shouldBypass(point: CGPoint(x: 1990, y: 500), delta: CGPoint(x: -5, y: 0), escape: false) {
            XCTFail("Return crossing bypassed routing")
        }
    }
    check("Diagonal motion with an outward component keeps the barrier") {
        for delta in [CGPoint(x: 5, y: 6), CGPoint(x: 10, y: 10), CGPoint(x: -6, y: -5)] {
            var barrier = CornerBarrier(bounds: main, band: 48)
            barrier.arm(.topRight)
            if barrier.shouldBypass(point: CGPoint(x: 2024, y: 24), delta: delta, escape: false) || barrier.active == nil {
                XCTFail("Diagonal \(delta) released the barrier")
            }
        }
    }
    check("A diagonal sent as alternating single-axis events keeps the barrier") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        for delta in [CGPoint(x: 0, y: 1), CGPoint(x: 3, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 2, y: 0),
                      CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0)] {
            if barrier.shouldBypass(point: CGPoint(x: 2024, y: 24), delta: delta, escape: false) || barrier.active == nil {
                return XCTFail("Interleaved \(delta) released the barrier")
            }
        }
        // Steady inward motion releases after the release travel, not before:
        // tremor at the edge must not reopen the crossing.
        if barrier.shouldBypass(point: CGPoint(x: 2024, y: 24), delta: CGPoint(x: -23, y: 0), escape: false) {
            XCTFail("Less than the release travel released")
        }
        if !barrier.shouldBypass(point: CGPoint(x: 2023, y: 24), delta: CGPoint(x: -1, y: 0), escape: false) {
            XCTFail("The full release travel did not release")
        }
    }
    check("Clearing the release inside main still passes that event (stale predecessor)") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        if !barrier.shouldBypass(point: CGPoint(x: 2060, y: 10), delta: CGPoint(x: -24, y: 0), escape: false) {
            return XCTFail("Inward release not bypassed")
        }
        if !barrier.shouldBypass(point: CGPoint(x: 1979, y: 24), delta: CGPoint(x: -5, y: 0), escape: false) {
            XCTFail("Clearing event inside main was routed against a stale neighbor position")
        }
        if barrier.shouldBypass(point: CGPoint(x: 1974, y: 24), delta: CGPoint(x: -5, y: 0), escape: false) {
            XCTFail("Routing stayed bypassed after clearing")
        }
    }
    check("Split edge: a clamped event in the exposed gap still crosses nowhere") {
        var config = BridgeConfiguration()
        config.correctCursor = true
        let m = node("m", 0, 0, 2048, 1152)
        let upper = node("u", 2048, -300, 1080, 500)
        let lower = node("l", 2048, 500, 1080, 652)
        let router = ScreenRouter(screens: [m, upper, lower], configuration: config)
        // macOS keeps the pointer on main's exposed edge between the neighbors.
        if case .none = router.cross(previous: CGPoint(x: 2046, y: 300), proposed: CGPoint(x: 2047.5, y: 300),
                                     delta: CGPoint(x: 5, y: 0)) {} else { XCTFail("Gap between split neighbors was crossed") }
    }
    check("Split edge: a diagonal crossing at the covered corner is still protected") {
        let m = node("m", 0, 0, 2048, 1152)
        let upper = node("u", 2048, -300, 1080, 500)
        let lower = node("l", 2048, 500, 1080, 652)
        let router = ScreenRouter(screens: [m, upper, lower], configuration: BridgeConfiguration())
        let result = router.cross(previous: CGPoint(x: 2045, y: 5), proposed: CGPoint(x: 2055, y: -2),
                                  delta: CGPoint(x: 10, y: -7), protectedCorners: [.topRight])
        guard case .hold(let p) = result else { return XCTFail("Corner crossing was not held: \(result)") }
        if !main.contains(p) { XCTFail("Held outside main") }
    }
    check("L-shaped layout: the native destination wins a diagonal crossing") {
        var config = BridgeConfiguration()
        config.correctCursor = true
        let a = node("a", 0, 0, 1000, 1000)
        let b = node("b", 1000, 200, 1000, 800)
        let c = node("c", 0, -1000, 1500, 1000)
        let router = ScreenRouter(screens: [a, b, c], configuration: config)
        let result = router.cross(previous: CGPoint(x: 999, y: 10), proposed: CGPoint(x: 1002, y: -5), delta: CGPoint(x: 3, y: -15))
        switch result {
        case .none: break
        case .move(let p): if !c.bounds.contains(p) { XCTFail("Moved to \(p), not into C") }
        default: XCTFail("Crossing into C was \(result)")
        }
    }
    check("Fractional clamp on a left edge still crosses") {
        let left = Surface(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), heightMM: 270, topMM: 0)
        let right = Surface(bounds: CGRect(x: 1920, y: 160, width: 1080, height: 1920), heightMM: 480, topMM: -105)
        let result = Mapper.cross(previous: CGPoint(x: 1921, y: 1100), proposed: CGPoint(x: 1920.5, y: 1100),
                                  deltaX: -3, left: left, right: right, corner: 20)
        guard case .move(let p) = result else { return XCTFail("Clamped left crossing was \(result)") }
        XCTAssertEqual(p.y, 520, accuracy: 0.5)
    }
    check("Shift-modified corners still match; Shift escapes corners without it") {
        let plain = HotCornerTarget(corner: .topRight, modifiers: 0)
        let shifted = HotCornerTarget(corner: .topRight, modifiers: HotCornerTarget.shift)
        if plain.matches(flags: HotCornerTarget.shift) { XCTFail("Shift did not escape a plain corner") }
        if !plain.matches(flags: 0) { XCTFail("Plain corner did not match") }
        if !shifted.matches(flags: HotCornerTarget.shift) { XCTFail("Shift corner did not match with Shift") }
        if shifted.matches(flags: 0) { XCTFail("Shift corner matched without Shift") }
        var gate = HotCornerGate(bounds: main, targets: [shifted])
        if !gate.visit(previous: CGPoint(x: 2045, y: 2), point: CGPoint(x: 2047, y: 0), flags: HotCornerTarget.shift) {
            XCTFail("Shift-modified corner never activates")
        }
    }
    check("Odd protection band: the rounded hold point is stable") {
        for band in [25.0, 33.0, 47.0] {
            var barrier = CornerBarrier(bounds: main, band: band)
            barrier.arm(.topRight)
            guard let held = barrier.constrain(CGPoint(x: 2060, y: -3)),
                  let rounded = PointerDestination.rounded(held, in: main) else { XCTFail("No hold for band \(band)"); continue }
            if barrier.constrain(rounded) != nil { XCTFail("Rounded hold corrected again for band \(band)") }
        }
    }
    check("Typed sizes keep their orientation; rotation still swaps") {
        let typed = PhysicalSize(width: 300, height: 340, landscape: true)
        if typed.oriented(toLandscape: true) != typed { XCTFail("Intermediate typed width was swapped") }
        let rotated = typed.oriented(toLandscape: false)
        XCTAssertEqual(rotated.width, 340); XCTAssertEqual(rotated.height, 300)
        let legacy = PhysicalSize(width: 340, height: 600)
        XCTAssertEqual(legacy.oriented(toLandscape: true).width, 600)
        if legacy.oriented(toLandscape: nil) != legacy { XCTFail("Square display swapped") }
        let decoded = try? JSONDecoder().decode(PhysicalSize.self, from: Data(#"{"width":600,"height":340}"#.utf8))
        if decoded?.landscape != nil { XCTFail("Legacy JSON should decode without orientation") }
    }
    check("A released corner crossing is corrected, so the pointer can move straight back") {
        // A landscape main display with a taller portrait neighbor on the right.
        let m = ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 601.4, height: 330.6))
        let portrait = ScreenNode(id: "portrait", bounds: CGRect(x: 2048, y: -291, width: 1080, height: 1920),
                              size: PhysicalSize(width: 340.8, height: 598.4))
        var corrected = BridgeConfiguration(); corrected.correctCursor = true
        corrected.pairs[ScreenLink.key("main", "portrait", vertical: false)] = PairCalibration(alignment: "center")
        let router = ScreenRouter(screens: [m, portrait], configuration: corrected)
        // Beyond the main display's physical height (top and bottom of the taller
        // neighbor, including above its logical top) a return enters at the nearest
        // end of the main edge, clear of the corner's touch reach.
        for (y, expected) in [(100.0, 5.0), (-200.0, 5.0), (1400.0, 1146.0), (1628.0, 1146.0)] {
            guard case .beyond(let entered) = router.cross(previous: CGPoint(x: 2050, y: y), proposed: CGPoint(x: 2047, y: y),
                                                         delta: CGPoint(x: -3, y: 0)) else { return XCTFail("No return at \(y)") }
            XCTAssertEqual(entered.y, expected)
            if !main.contains(entered) { XCTFail("Entered at \(entered)") }
            // Creeping on from the entry point does not touch the covered corner.
            var gate = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)])
            if gate.visit(previous: entered, point: CGPoint(x: entered.x - 1, y: entered.y), flags: 0) {
                XCTFail("Entry at \(entered) triggered the corner")
            }
        }
        // The edge clamped by macOS above the main display (no event past the edge).
        guard case .beyond = router.cross(previous: CGPoint(x: 2049, y: -100), proposed: CGPoint(x: 2048, y: -100),
                                        delta: CGPoint(x: -4, y: 0)) else { return XCTFail("Clamped return above main") }
        // Released (no protected corners): the crossing at the corner height is corrected
        // below that region, and the return from there reaches the main display.
        guard case .move(let landed) = router.cross(previous: CGPoint(x: 2046, y: 24), proposed: CGPoint(x: 2050, y: 24),
                                                    delta: CGPoint(x: 4, y: 0)) else { return XCTFail("Released crossing not corrected") }
        if landed.y < 139 { XCTFail("Landed at \(landed) with no way straight back") }
        guard case .move(let back) = router.cross(previous: CGPoint(x: 2049, y: landed.y),
                                                  proposed: CGPoint(x: 2046, y: landed.y), delta: CGPoint(x: -3, y: 0)),
              abs(back.y - 24) < 1 else { return XCTFail("Return from the corrected landing failed") }
    }
    check("Alignment guides use the same mapping as a crossing; auto alignment follows the arrangement") {
        let m = ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 597, height: 336))
        let portrait = ScreenNode(id: "portrait", bounds: CGRect(x: 2048, y: -354, width: 1080, height: 1920),
                              size: PhysicalSize(width: 336, height: 597))
        var config = BridgeConfiguration(); config.correctCursor = true
        let router = ScreenRouter(screens: [m, portrait], configuration: config)
        guard let link = router.links.first else { return XCTFail("No link") }
        for y in [100.0, 576, 1000] {
            guard let guide = router.counterpart(of: y, on: link),
                  case .move(let landed) = router.cross(previous: CGPoint(x: 2046, y: y), proposed: CGPoint(x: 2050, y: y),
                                                        delta: CGPoint(x: 4, y: 0)) else { return XCTFail("No guide at \(y)") }
            XCTAssertEqual(guide, landed.y, accuracy: 0.001)
        }
        // Following the arrangement: the middle of the shared edge maps to itself,
        // and moving the neighbor in the arrangement moves the landing with it.
        config.pairs[link.id] = PairCalibration(alignment: "auto")
        let system = ScreenRouter(screens: [m, portrait], configuration: config)
        XCTAssertEqual(system.counterpart(of: 576, on: link) ?? .nan, 576, accuracy: 0.001)
        let lowered = ScreenNode(id: "portrait", bounds: CGRect(x: 2048, y: -300, width: 1080, height: 1920), size: portrait.size)
        let moved = ScreenRouter(screens: [m, lowered], configuration: config)
        guard let movedLink = moved.links.first else { return XCTFail("No link after move") }
        XCTAssertEqual(moved.counterpart(of: 576, on: movedLink) ?? .nan, 576, accuracy: 0.001)
        // Scale still follows physical size away from the anchor (not 1:1 pixel rows).
        if abs((system.counterpart(of: 100, on: link) ?? 100) - 100) < 10 { XCTFail("Arrangement mode ignored physical scale") }
    }
    check("Without position correction a return beyond the shared edge still enters the main display") {
        let m = ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 597, height: 336))
        let portrait = ScreenNode(id: "portrait", bounds: CGRect(x: 2048, y: -354, width: 1080, height: 1920),
                              size: PhysicalSize(width: 336, height: 597))
        let native = ScreenRouter(screens: [m, portrait], configuration: BridgeConfiguration())   // correction off
        // Above and below the main display's logical range macOS would stop at the edge.
        for (y, expected) in [(-100.0, 5.0), (-354.0, 5.0), (1300.0, 1146.0)] {
            guard case .beyond(let entered) = native.cross(previous: CGPoint(x: 2049, y: y), proposed: CGPoint(x: 2048, y: y),
                                                         delta: CGPoint(x: -4, y: 0)) else { return XCTFail("Stuck at \(y)") }
            XCTAssertEqual(entered.y, expected)
            if !main.contains(entered) { XCTFail("Entered at \(entered)") }
        }
        // Guides follow the native one-to-one rows when correction is off.
        guard let link = native.links.first else { return XCTFail("No link") }
        for y in [0.0, 300, 1151] { XCTAssertEqual(native.counterpart(of: y, on: link) ?? .nan, y) }
        // Where the displays share the edge, the crossing stays native.
        if case .none = native.cross(previous: CGPoint(x: 2050, y: 300), proposed: CGPoint(x: 2046, y: 300),
                                     delta: CGPoint(x: -4, y: 0)) {} else { XCTFail("Native crossing was changed") }
    }
    check("Returns beyond the shared edge work with the taller display on either side, and stacked") {
        let m = ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 597, height: 336))
        for correct in [false, true] {
            var config = BridgeConfiguration(); config.correctCursor = correct
            // Portrait display on the LEFT, sticking out above and below.
            let left = ScreenNode(id: "portrait", bounds: CGRect(x: -1080, y: -354, width: 1080, height: 1920),
                                  size: PhysicalSize(width: 336, height: 597))
            let router = ScreenRouter(screens: [left, m], configuration: config)
            for (y, expected) in [(-200.0, 5.0), (1400.0, 1146.0)] {
                // macOS clamps the pointer at the portrait display's right edge.
                guard case .beyond(let entered) = router.cross(previous: CGPoint(x: -2, y: y), proposed: CGPoint(x: -1, y: y),
                                                             delta: CGPoint(x: 4, y: 0)) else {
                    return XCTFail("Stuck on the left display at \(y), correction \(correct)")
                }
                XCTAssertEqual(entered.y, expected)
                if !main.contains(entered) { XCTFail("Entered at \(entered)") }
            }
            // A wider display stacked below the main display, sticking out left and right.
            let below = ScreenNode(id: "wide", bounds: CGRect(x: -500, y: 1152, width: 3000, height: 1000),
                                   size: PhysicalSize(width: 900, height: 300))
            let stack = ScreenRouter(screens: [m, below], configuration: config)
            guard case .beyond(let up) = stack.cross(previous: CGPoint(x: -300, y: 1154), proposed: CGPoint(x: -300, y: 1152),
                                                   delta: CGPoint(x: 0, y: -4)) else {
                return XCTFail("Stuck below at x = -300, correction \(correct)")
            }
            if !main.contains(up) || up.x > 10 { XCTFail("Entered from below at \(up)") }
        }
    }
    check("The trigger area is configurable and never exceeds the protection band") {
        let target = HotCornerTarget(corner: .topRight, modifiers: 0)
        // Corner point is (2047, 0); 9 pt away on each axis.
        let near = CGPoint(x: 2038, y: 9), from = CGPoint(x: 1900, y: 200)
        var native = HotCornerGate(bounds: main, targets: [target])
        if native.visit(previous: from, point: near, flags: 0) { XCTFail("Default 4 pt area activated 9 pt away") }
        var wide = HotCornerGate(bounds: main, targets: [target], radius: 48, reach: 12)
        if !wide.visit(previous: from, point: near, flags: 0) { XCTFail("12 pt area did not activate 9 pt away") }
        var capped = HotCornerGate(bounds: main, targets: [target], radius: 6, reach: 12)
        if capped.visit(previous: from, point: near, flags: 0) { XCTFail("Trigger area exceeded the 6 pt band") }
    }
    check("Saved settings without a trigger area keep the native size; returns stay clear of it") {
        let legacy = BridgeConfiguration.load(#"{"sizes":{},"pairs":{},"corner":48,"correctCursor":true}"#.data(using: .utf8))
        XCTAssertEqual(legacy.trigger, HotCornerGate.touchReach)
        var config = legacy; config.trigger = 12
        let round = BridgeConfiguration.load(try? JSONEncoder().encode(config))
        XCTAssertEqual(round.trigger, 12)
        let m = ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 597, height: 336))
        let portrait = ScreenNode(id: "portrait", bounds: CGRect(x: 2048, y: -354, width: 1080, height: 1920),
                              size: PhysicalSize(width: 336, height: 597))
        let router = ScreenRouter(screens: [m, portrait], configuration: config)
        guard case .beyond(let entered) = router.cross(previous: CGPoint(x: 2049, y: -100), proposed: CGPoint(x: 2048, y: -100),
                                                     delta: CGPoint(x: -4, y: 0)) else { return XCTFail("No return") }
        XCTAssertEqual(entered.y, 13)
        var bad = config; bad.trigger = 0
        if ScreenRouter(screens: [m, portrait], configuration: bad).validation == nil { XCTFail("0 pt trigger area accepted") }
    }
    check("Corner actions are this app's own settings, absent until imported") {
        let legacy = BridgeConfiguration.load(#"{"sizes":{},"pairs":{},"corner":48,"correctCursor":true}"#.data(using: .utf8))
        if legacy.corners != nil { XCTFail("Saved settings without corners must import from the system once") }
        var config = legacy
        config.corners = ["tl": CornerSetting(action: 11), "tr": CornerSetting(action: 2, modifiers: 1 << 20)]
        let round = BridgeConfiguration.load(try? JSONEncoder().encode(config))
        XCTAssertEqual(Double(round.corners?["tl"]?.action ?? 0), 11)
        XCTAssertEqual(Double(round.corners?["tr"]?.modifiers ?? 0), Double(1 << 20))
        if round.corners?["bl"] != nil { XCTFail("Unset corner invented") }
    }
    check("A crossing beyond the neighbor's extent needs a deliberate push; a configured corner never goes") {
        // Main display (1152 tall) beside a shorter laptop display on its left (982 tall):
        // the bottom of main's left edge has no neighbor.
        let m = ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 597, height: 336))
        let laptop = ScreenNode(id: "laptop", bounds: CGRect(x: -1512, y: 0, width: 1512, height: 982),
                                size: PhysicalSize(width: 301, height: 196))
        let router = ScreenRouter(screens: [laptop, m], configuration: BridgeConfiguration())
        guard case .beyond = router.cross(previous: CGPoint(x: 1, y: 1050), proposed: CGPoint(x: 0, y: 1050),
                                          delta: CGPoint(x: -4, y: 0)) else { return XCTFail("Not marked as beyond") }
        // The configured bottom-left corner stays (macOS keeps it at the edge) instead of
        // sending the pointer away.
        switch router.cross(previous: CGPoint(x: 1, y: 1140), proposed: CGPoint(x: 0, y: 1140),
                            delta: CGPoint(x: -4, y: 0), protectedCorners: [.bottomLeft]) {
        case .move, .beyond: return XCTFail("Configured corner sent away")
        case .none, .hold: break
        }
        // A brief touch stays; a sustained push (36 pt within the pause window) goes.
        var resistance = EdgeResistance()
        let ms: UInt64 = 1_000_000
        let out = CGPoint(x: -12, y: 0)
        if resistance.passes(edge: .left, delta: out, at: 0) || resistance.passes(edge: .left, delta: out, at: 20 * ms) {
            XCTFail("Light touch crossed")
        }
        if !resistance.passes(edge: .left, delta: out, at: 40 * ms) { XCTFail("Sustained push did not cross") }
        // A pause clears what was pushed.
        _ = resistance.passes(edge: .left, delta: CGPoint(x: -30, y: 0), at: 1000 * ms)
        if resistance.passes(edge: .left, delta: out, at: 2000 * ms) { XCTFail("Push survived a pause") }
    }
    check("Edge resistance counts only outward push on one edge") {
        let ms: UInt64 = 1_000_000
        // Sliding along the edge is not pushing through it.
        var slide = EdgeResistance()
        if slide.passes(edge: .right, delta: CGPoint(x: 1, y: 40), at: 0) { XCTFail("Sliding along the edge crossed") }
        // Backing off between two light pushes starts over.
        var twice = EdgeResistance()
        _ = twice.passes(edge: .right, delta: CGPoint(x: 20, y: 0), at: 0)
        twice.observe(delta: CGPoint(x: -5, y: 0))
        if twice.passes(edge: .right, delta: CGPoint(x: 16, y: 0), at: 100 * ms) { XCTFail("Two separate pushes crossed") }
        // A steady push crosses once it adds up to 36 pt.
        var steady = EdgeResistance()
        var crossedAt: Int?
        for step in 1...9 where crossedAt == nil {
            if steady.passes(edge: .right, delta: CGPoint(x: 4, y: 1), at: UInt64(step) * 10 * ms) { crossedAt = step }
        }
        if crossedAt != 9 { XCTFail("Steady push crossed at \(String(describing: crossedAt))") }
        // Another edge starts over.
        var corner = EdgeResistance()
        _ = corner.passes(edge: .right, delta: CGPoint(x: 20, y: 0), at: 0)
        if corner.passes(edge: .bottom, delta: CGPoint(x: 0, y: 20), at: 10 * ms) { XCTFail("Push carried to another edge") }
        // A mouse interleaves single-axis events into a diagonal: those do not reset.
        var diagonal = EdgeResistance()
        _ = diagonal.passes(edge: .right, delta: CGPoint(x: 20, y: 0), at: 0)
        diagonal.observe(delta: CGPoint(x: 0, y: 6))
        if !diagonal.passes(edge: .right, delta: CGPoint(x: 16, y: 0), at: 20 * ms) { XCTFail("Tangential event reset the push") }
        // Which edge, and how much of a movement points out through it.
        let bounds = CGRect(x: 0, y: 0, width: 2048, height: 1152)
        if ScreenEdge.leaving(bounds, toward: CGPoint(x: 2060, y: 500)) != .right
            || ScreenEdge.leaving(bounds, toward: CGPoint(x: -5, y: 500)) != .left
            || ScreenEdge.leaving(bounds, toward: CGPoint(x: 500, y: -5)) != .top
            || ScreenEdge.leaving(bounds, toward: CGPoint(x: 500, y: 1160)) != .bottom
            || ScreenEdge.leaving(bounds, toward: CGPoint(x: 500, y: 500)) != nil { XCTFail("Wrong edge") }
        XCTAssertEqual(ScreenEdge.left.outward(CGPoint(x: -3, y: 9)), 3)
        XCTAssertEqual(ScreenEdge.bottom.outward(CGPoint(x: 7, y: -2)), -2)
    }
    check("Crossing beyond a neighbor's extent is a setting, on by default and for saved settings") {
        if !BridgeConfiguration().crossBeyond { XCTFail("Off by default") }
        let legacy = BridgeConfiguration.load(#"{"sizes":{},"pairs":{},"corner":48,"correctCursor":true}"#.data(using: .utf8))
        if !legacy.crossBeyond { XCTFail("Saved settings lost the behavior") }
        var off = legacy; off.crossBeyond = false
        if BridgeConfiguration.load(try? JSONEncoder().encode(off)).crossBeyond { XCTFail("Setting not saved") }
    }
    check("One unreadable saved entry keeps every other setting") {
        let json = #"""
        {"sizes":{"A":{"width":597,"height":336,"landscape":true},"B":{"width":336,"height":597,"landscape":false}},
         "pairs":{"h:A:B":{"alignment":"auto","offset":3},"h:B:C":{"alignment":"auto","offset":"x"}},
         "corner":48,"trigger":"wide","correctCursor":true,
         "corners":{"tr":{"action":2,"modifiers":0},"tl":{"action":"none"}}}
        """#
        let config = BridgeConfiguration.load(json.data(using: .utf8))
        if config.sizes.count != 2 { XCTFail("Sizes lost: \(config.sizes)") }
        if config.pairs["h:A:B"]?.offset != 3 || config.pairs["h:B:C"] != nil { XCTFail("Pairs: \(config.pairs)") }
        if !config.correctCursor || config.corner != 48 { XCTFail("Scalars lost") }
        XCTAssertEqual(config.trigger, HotCornerGate.touchReach)
        if config.corners?["tr"] != CornerSetting(action: 2) || config.corners?["tl"] != nil { XCTFail("Corners: \(String(describing: config.corners))") }
        // Missing keys keep their meaning: no corners yet, correction off, crossing beyond on.
        let sparse = BridgeConfiguration.load(#"{"sizes":{},"pairs":{},"corner":30}"#.data(using: .utf8))
        if sparse.corners != nil || sparse.correctCursor || !sparse.crossBeyond || sparse.corner != 30 { XCTFail("Sparse defaults") }
        if BridgeConfiguration.readable(Data("garbage".utf8)) { XCTFail("Garbage reads as settings") }
        // Another format (a future one, or the oldest with a damaged field) is not ours to overwrite.
        if BridgeConfiguration.readable(Data(#"{"version":9,"screens":[]}"#.utf8)) { XCTFail("Unknown format reads as settings") }
        if BridgeConfiguration.readable(Data(#"{"leftID":"L","rightID":"R","leftHeight":"tall","rightHeight":597,"alignment":"top","offset":2,"corner":40}"#.utf8)) {
            XCTFail("Damaged oldest format reads as settings")
        }
        if !BridgeConfiguration.readable(Data(#"{"sizes":{},"pairs":{},"corner":48}"#.utf8)) { XCTFail("Current format not recognized") }
        if !BridgeConfiguration.readable(json.data(using: .utf8)!) { XCTFail("Damaged settings must still be readable") }
        // The oldest format still migrates.
        let legacy = #"{"leftID":"L","rightID":"R","leftHeight":336,"rightHeight":597,"alignment":"top","offset":2,"corner":40}"#
        let migrated = BridgeConfiguration.load(legacy.data(using: .utf8))
        if migrated.pairs["h:L:R"] != PairCalibration(alignment: "start", offset: 2) || migrated.corner != 40 {
            XCTFail("Legacy migration: \(migrated.pairs)")
        }
    }
    check("A saved alignment mode converts to an automatic offset with the same landing") {
        let m = ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 597, height: 336))
        let portrait = ScreenNode(id: "portrait", bounds: CGRect(x: 2048, y: -354, width: 1080, height: 1920),
                              size: PhysicalSize(width: 336, height: 597))
        let links = Topology.links([m, portrait])
        guard let link = links.first else { return XCTFail("No link") }
        for mode in ["center", "start", "end"] {
            var saved = BridgeConfiguration(); saved.correctCursor = true
            saved.pairs[link.id] = PairCalibration(alignment: mode, offset: 3)
            saved.pairs["h:gone:away"] = PairCalibration(alignment: "center", offset: 7)
            let converted = saved.convertingAlignments(for: links)
            if converted.pairs[link.id]?.alignment != "auto" { XCTFail("\(mode) not converted") }
            let before = ScreenRouter(screens: [m, portrait], configuration: saved)
            let after = ScreenRouter(screens: [m, portrait], configuration: converted)
            for y in [100.0, 576, 1000] {
                XCTAssertEqual(after.counterpart(of: y, on: link) ?? .nan, before.counterpart(of: y, on: link) ?? .nan, accuracy: 0.001)
            }
            // A pair whose displays are not connected waits for them, untouched.
            if converted.pairs["h:gone:away"] != PairCalibration(alignment: "center", offset: 7) { XCTFail("Disconnected pair changed") }
            if converted.convertingAlignments(for: links) != converted { XCTFail("Converting twice changed the result") }
        }
        // Already automatic: nothing to do.
        var auto = BridgeConfiguration(); auto.pairs[link.id] = PairCalibration(alignment: "auto", offset: 2)
        if auto.convertingAlignments(for: links) != auto { XCTFail("Automatic pair changed") }
        // The neighbor's movement in a picture drawn around the main display.
        XCTAssertEqual(link.neighborShift(offset: 5, main: "main"), 5)     // portrait is second: lower
        XCTAssertEqual(link.neighborShift(offset: 5, main: "portrait"), -5)    // main is first: higher
        XCTAssertEqual(link.neighborShift(offset: 5, main: "other"), 5)
    }
    check("The edge a crossing leaves by comes from where the two displays are") {
        let source = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        // Below, starting 998 pt in: an entry point there is right of the source's range.
        if ScreenEdge.between(source, CGRect(x: 998, y: 1000, width: 800, height: 600)) != .bottom { XCTFail("Below") }
        if ScreenEdge.between(source, CGRect(x: 1000, y: -300, width: 800, height: 1600)) != .right { XCTFail("Right") }
        if ScreenEdge.between(source, CGRect(x: -800, y: 200, width: 800, height: 600)) != .left { XCTFail("Left") }
        if ScreenEdge.between(source, CGRect(x: 100, y: -600, width: 800, height: 600)) != .top { XCTFail("Above") }
        if ScreenEdge.between(source, CGRect(x: 100, y: 100, width: 300, height: 300)) != nil { XCTFail("Overlapping") }
        // Pushing down against that edge adds up, though the entry point is to the right.
        var resistance = EdgeResistance()
        var crossed = false
        for step in 1...9 { crossed = resistance.passes(edge: .bottom, delta: CGPoint(x: 0, y: 4), at: UInt64(step) * 10_000_000) || crossed }
        if !crossed { XCTFail("Downward push never crossed") }
    }
    return count
}
