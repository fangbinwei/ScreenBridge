import Foundation
import BridgeCore

func runHotCornerChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    let main = CGRect(x: 0, y: 0, width: 2048, height: 1152)
    let right = CGRect(x: 2048, y: -318, width: 1080, height: 1920)
    let point = CGPoint(x: 2047, y: 0)
    let previous = CGPoint(x: 2045, y: 2)
    check("Current centered portrait layout covers main top-right corner") {
        if !ScreenCorner.topRight.isCovered(in: main, by: [right]) { XCTFail("Missed obstructed corner") }
        if ScreenCorner.topLeft.isCovered(in: main, by: [right]) { XCTFail("Misidentified exposed corner") }
    }
    check("Offset layout leaves the native top-right corner alone") {
        let offset = CGRect(x: 2048, y: 185, width: 1080, height: 1920)
        if ScreenCorner.topRight.isCovered(in: main, by: [offset]) { XCTFail("Native corner must not be taken over") }
    }
    var gate = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)])
    check("Touching corner activates once, holding does not toggle it repeatedly") {
        if !gate.visit(previous: previous, point: point, flags: 0) { XCTFail("Missing activation") }
        for _ in 0..<1000 {
            if gate.visit(previous: point, point: point, flags: 0) { XCTFail("Repeated activation") }
        }
    }
    check("Leaving and returning rearms the corner") {
        gate.rearmIfAway(point: CGPoint(x: 1900, y: 200))
        if !gate.visit(previous: previous, point: point, flags: 0) { XCTFail("Corner did not rearm") }
    }
    check("Required modifier is respected") {
        var modified = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 1 << 20)])
        if modified.visit(previous: previous, point: point, flags: 0) { XCTFail("Ignored modifier requirement") }
        if !modified.visit(previous: previous, point: point, flags: 1 << 20) { XCTFail("Modifier did not activate") }
    }
    check("Arriving from another display cannot activate the main corner") {
        var fresh = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)])
        if fresh.visit(previous: CGPoint(x: 2050, y: 0), point: point, flags: 0) { XCTFail("Landing activated corner") }
    }
    check("Free movement near, but not at, the corner does not activate") {
        // e.g. clicking a title-bar button 20-40 pt from the corner.
        var fresh = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)])
        for target in [CGPoint(x: 2020, y: 30), CGPoint(x: 2040, y: 10), CGPoint(x: 2047, y: 20), CGPoint(x: 2030, y: 0)] {
            if fresh.visit(previous: CGPoint(x: 2000, y: 60), point: target, flags: 0) {
                XCTFail("Free movement activated away from the corner at \(target)")
            }
        }
        if !fresh.visit(previous: CGPoint(x: 2040, y: 5), point: CGPoint(x: 2045, y: 2), flags: 0) {
            XCTFail("Reaching the corner itself did not activate")
        }
    }
    check("A push held at the edge triggers only at the corner itself, like a native corner") {
        // The band only blocks the crossing. Held at (2047, 30) the pointer is a wall,
        // as at an exposed native corner; sliding up the edge reaches the corner.
        var gate = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)])
        var y = 30.0
        while y > 3 {
            if gate.visit(previous: CGPoint(x: 2047, y: y + 1), point: CGPoint(x: 2047, y: y), flags: 0) {
                return XCTFail("Held at \(y) pt below the corner activated")
            }
            y -= 1
        }
        if !gate.visit(previous: CGPoint(x: 2047, y: 4), point: CGPoint(x: 2047, y: 3), flags: 0) {
            XCTFail("Sliding into the corner did not activate")
        }
    }
    check("Disabled fallback never performs an action") {
        var empty = HotCornerGate(bounds: main, targets: [])
        if empty.visit(previous: previous, point: point, flags: 0) { XCTFail("Unexpected action") }
    }
    check("Triggered corner continues to block right and upward motion") {
        var barrier = CornerBarrier(bounds: main, band: 20)
        barrier.arm(.topRight)
        for candidate in [CGPoint(x: 2050, y: 0), CGPoint(x: 2300, y: -100), CGPoint(x: 2046, y: -3)] {
            guard let held = barrier.constrain(candidate) else { return XCTFail("Escaped active corner") }
            if !main.contains(held) { XCTFail("Hold outside main display") }
        }
    }
    check("A system transition into the right screen does not release corner ownership") {
        var barrier = CornerBarrier(bounds: main, band: 20)
        barrier.arm(.topRight)
        for _ in 0..<1000 {
            guard let held = barrier.constrain(CGPoint(x: 2060, y: 3)) else { return XCTFail("Lost barrier") }
            XCTAssertEqual(held.x, 2047)
            XCTAssertEqual(held.y, 3)
        }
    }
    check("Moving down out of the protection band allows normal crossing") {
        var barrier = CornerBarrier(bounds: main, band: 20)
        barrier.arm(.topRight)
        if barrier.constrain(CGPoint(x: 2047, y: 20)) != nil { XCTFail("Did not release downward") }
        if barrier.constrain(CGPoint(x: 2055, y: 10)) != nil { XCTFail("Barrier stayed latched") }
    }
    check("Moving left into the screen releases protection") {
        var barrier = CornerBarrier(bounds: main, band: 20)
        barrier.arm(.topRight)
        _ = barrier.constrain(CGPoint(x: 2000, y: 1))
        if barrier.active != nil { XCTFail("Did not release inward") }
    }
    check("Standing or sliding at the edge requires no repeated repositioning") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        for y in 0..<40 {
            if barrier.constrain(CGPoint(x: 2047.5, y: Double(y))) != nil { XCTFail("Unnecessary corner correction") }
            if barrier.constrain(CGPoint(x: 2007.5 + Double(y), y: 0)) != nil { XCTFail("Top edge corrected") }
        }
        if barrier.active == nil { XCTFail("Legal point released barrier") }
    }
    check("Barrier behavior is symmetric for all four corners") {
        let negative = CGRect(x: -2048, y: -1152, width: 2048, height: 1152)
        for corner in ScreenCorner.allCases {
            var barrier = CornerBarrier(bounds: negative, band: 20)
            barrier.arm(corner)
            let origin = corner.point(in: negative)
            let right = corner == .topRight || corner == .bottomRight
            let bottom = corner == .bottomLeft || corner == .bottomRight
            guard let held = barrier.constrain(CGPoint(x: origin.x + (right ? 50 : -50),
                                                       y: origin.y + (bottom ? 50 : -50))) else {
                XCTFail("No barrier for \(corner)"); continue
            }
            if !negative.contains(held) { XCTFail("Held outside negative-coordinate screen") }
        }
    }
    check("Disabled corner protection and explicit release leave movement alone") {
        var disabled = CornerBarrier(bounds: main, band: 0)
        disabled.arm(.topRight)
        if disabled.constrain(CGPoint(x: 2050, y: 0)) != nil { XCTFail("Disabled barrier applied") }
        var cleared = CornerBarrier(bounds: main, band: 20)
        cleared.arm(.topRight); cleared.clear()
        if cleared.constrain(CGPoint(x: 2050, y: 0)) != nil { XCTFail("Drag still restricted") }
    }
    check("Zero or reversed device delta cannot bypass an observed corner crossing") {
        let a = Surface(bounds: main, heightMM: 330, topMM: 0)
        let b = Surface(bounds: right, heightMM: 600, topMM: -135)
        for delta in [0.0, -10.0] {
            let result = Mapper.cross(previous: previous, proposed: CGPoint(x: 2050, y: 0),
                                      deltaX: delta, left: a, right: b, corner: 20)
            guard case .hold(let p) = result else { return XCTFail("System delta bypassed corner protection") }
            XCTAssertEqual(p.x, 2047)
        }
    }
    check("Expanded region stays inactive outside its boundary and with zero radius") {
        var expanded = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)], radius: 48)
        if expanded.visit(previous: previous, point: CGPoint(x: 2047, y: 49), flags: 0) { XCTFail("Activated outside region") }
        var disabled = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)], radius: 0)
        if disabled.visit(previous: previous, point: point, flags: 0) { XCTFail("Zero radius activated") }
    }
    check("Outside cursor relocation cannot rearm Mission Control") {
        var protected = HotCornerGate(bounds: main, targets: [.init(corner: .topRight, modifiers: 0)])
        _ = protected.visit(previous: previous, point: point, flags: 0)
        protected.rearmIfAway(point: CGPoint(x: 2400, y: 200))
        if protected.visit(previous: previous, point: point, flags: 0) { XCTFail("Outward move rearmed action") }
    }
    check("Diagonal outward movement inside the band cannot unlock an active barrier") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        guard let held = barrier.constrain(CGPoint(x: 2200, y: 40)) else { return XCTFail("Diagonal escape unlocked barrier") }
        if !main.contains(held) { XCTFail("Did not return to main screen") }
        _ = barrier.constrain(CGPoint(x: 2040, y: 80))
        if barrier.active != nil { XCTFail("Moving inside below corner did not release") }
    }
    check("Sliding down the edge out of the band ends the barrier, as without a trigger") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        var y = 30.0
        while y < 47 {
            guard barrier.constrain(CGPoint(x: 2059, y: y)) != nil else { return XCTFail("Released inside the band at \(y)") }
            y += 1
        }
        if barrier.constrain(CGPoint(x: 2059, y: 48)) != nil || barrier.active != nil {
            XCTFail("Barrier held the edge below the band")
        }
    }
    check("Inward device movement releases even with stale outside coordinates") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        if !barrier.shouldBypass(point: CGPoint(x: 2100, y: 24), delta: CGPoint(x: -CornerBarrier.releaseTravel, y: 0), escape: false) {
            XCTFail("Stale absolute coordinates trapped inward movement")
        }
        if barrier.active != nil { XCTFail("Barrier still armed") }
        for _ in 0..<100 {
            if !barrier.shouldBypass(point: CGPoint(x: 2049, y: 24), delta: CGPoint(x: -1, y: 0), escape: false) {
                XCTFail("Router could recapture release")
            }
            barrier.arm(.topRight)
            if barrier.active != nil { XCTFail("Rearmed before recovery") }
        }
        _ = barrier.shouldBypass(point: CGPoint(x: 1900, y: 100), delta: CGPoint(x: -1, y: 0), escape: false)
        barrier.arm(.topRight)
        if barrier.active == nil { XCTFail("Did not recover after returning inside") }
    }
    check("Inward release works on both axes of every corner") {
        for corner in ScreenCorner.allCases {
            let right = corner == .topRight || corner == .bottomRight
            let bottom = corner == .bottomLeft || corner == .bottomRight
            let travel = CornerBarrier.releaseTravel
            for delta in [CGPoint(x: right ? -travel : travel, y: 0), CGPoint(x: 0, y: bottom ? -travel : travel)] {
                var barrier = CornerBarrier(bounds: main, band: 48)
                barrier.arm(corner)
                if !barrier.shouldBypass(point: corner.point(in: main), delta: delta, escape: false) {
                    XCTFail("Inward axis did not release")
                }
            }
        }
    }
    check("Outward motion and zero-delta notifications retain protection") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        for delta in [CGPoint.zero, CGPoint(x: 10, y: 1), CGPoint(x: 1, y: -10)] {
            if barrier.shouldBypass(point: point, delta: delta, escape: false) { XCTFail("Outward move released") }
        }
    }
    check("Explicit escape bypasses immediately and until clear of the corner") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        if !barrier.shouldBypass(point: point, delta: .zero, escape: true) { XCTFail("Escape ignored") }
        if !barrier.shouldBypass(point: point, delta: CGPoint(x: 10, y: 0), escape: false) { XCTFail("Escape recaptured") }
    }
    check("A push past the corner is held at the main display's own edge, not inset") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        barrier.arm(.topRight)
        guard let held = barrier.constrain(CGPoint(x: 2056, y: 30)) else { return XCTFail("Push escaped") }
        XCTAssertEqual(held.x, 2047)
        XCTAssertEqual(held.y, 30)
        guard let corner = barrier.constrain(CGPoint(x: 2052, y: -3)) else { return XCTFail("Diagonal escaped") }
        XCTAssertEqual(corner.x, 2047)
        XCTAssertEqual(corner.y, 0)
    }
    check("An exposed corner triggers but does not hold a crossing; a covered one holds") {
        let target = HotCornerTarget(corner: .topRight, modifiers: 0)
        func node(_ id: String, _ rect: CGRect) -> ScreenNode {
            ScreenNode(id: id, bounds: rect, size: PhysicalSize(width: rect.width / 3, height: rect.height / 3))
        }
        for (top, covered) in [(20.0, false), (-384.0, true)] {
            let neighbor = CGRect(x: 2048, y: top, width: 1080, height: 1920)
            let layout = HotCornerLayout(bounds: main, targets: [target], neighbors: [neighbor])
            if layout.covered.contains(.topRight) != covered { XCTFail("Coverage at top \(top)") }
            let protected = layout.protectedCorners(previous: CGPoint(x: 2045, y: 30), flags: 0)
            if protected.contains(.topRight) != covered { XCTFail("Protection at top \(top)") }
            let router = ScreenRouter(screens: [node("main", main), node("right", neighbor)], configuration: .init())
            let result = router.cross(previous: CGPoint(x: 2046, y: 30), proposed: CGPoint(x: 2050, y: 30),
                                      delta: CGPoint(x: 4, y: 0), protectedCorners: protected)
            if case .hold = result { if !covered { XCTFail("Exposed corner held a real crossing") } }
            else if covered { XCTFail("Covered corner did not hold") }
        }
        // Outside the main display nothing is protected.
        let layout = HotCornerLayout(bounds: main, targets: [target], neighbors: [right])
        if !layout.protectedCorners(previous: CGPoint(x: 2100, y: 30), flags: 0).isEmpty { XCTFail("Protected off the main display") }
    }
    check("An exposed corner still triggers when the pointer is pushed straight into it") {
        let neighbor = CGRect(x: 2048, y: 20, width: 1080, height: 1920)      // top 20 pt lower: the corner is exposed
        let layout = HotCornerLayout(bounds: main, targets: [HotCornerTarget(corner: .topRight, modifiers: 0)], neighbors: [neighbor])
        if layout.triggering(at: CGPoint(x: 2047, y: 0), flags: 0, reach: 4) != .topRight { XCTFail("Corner tip not recognized") }
        if layout.triggering(at: CGPoint(x: 2047, y: 30), flags: 0, reach: 4) != nil { XCTFail("Edge beside the corner taken for it") }
        if layout.triggering(at: CGPoint(x: 2100, y: 0), flags: 0, reach: 4) != nil { XCTFail("Off the main display") }
        let command = HotCornerLayout(bounds: main, targets: [HotCornerTarget(corner: .topRight, modifiers: 1 << 20)], neighbors: [neighbor])
        if command.triggering(at: CGPoint(x: 2047, y: 0), flags: 0, reach: 4) != nil { XCTFail("Modifier not held") }
        // The event there is one macOS has stopped at the corner; routing calls it "beyond"
        // the lower neighbor, and the gate must still fire for it.
        var gate = HotCornerGate(bounds: main, targets: layout.targets)
        if gate.activation(previous: CGPoint(x: 2040, y: 8), point: CGPoint(x: 2047, y: 0), flags: 0) != .topRight {
            XCTFail("Exposed corner did not activate")
        }
    }
    check("An exposed corner also set in System Settings is left to the system; a covered one is not") {
        let target = HotCornerTarget(corner: .topRight, modifiers: 0)
        // No neighbor (a single display): macOS fires the corner itself, so firing here too would toggle twice.
        let alone = HotCornerLayout(bounds: main, targets: [target], neighbors: [], system: [.topRight])
        if alone.yielded != [.topRight] { XCTFail("Exposed system corner not yielded") }
        if alone.triggering(at: CGPoint(x: 2047, y: 0), flags: 0, reach: 4) != nil { XCTFail("Yielded corner still triggers") }
        var gate = HotCornerGate(bounds: main, targets: alone.targets)
        if gate.activation(previous: CGPoint(x: 2040, y: 8), point: CGPoint(x: 2047, y: 0), flags: 0) != nil {
            XCTFail("Yielded corner still activates")
        }
        // Covered by a neighbor: the system ignores the corner, so this app keeps it.
        let neighbor = CGRect(x: 2048, y: -384, width: 1080, height: 1920)
        let covered = HotCornerLayout(bounds: main, targets: [target], neighbors: [neighbor], system: [.topRight])
        if !covered.yielded.isEmpty { XCTFail("Covered corner yielded") }
        if covered.triggering(at: CGPoint(x: 2047, y: 0), flags: 0, reach: 4) != .topRight { XCTFail("Covered corner lost") }
        // A corner the system does not use, and one this app does not use, are untouched.
        let other = HotCornerLayout(bounds: main, targets: [target], neighbors: [], system: [.topLeft])
        if !other.yielded.isEmpty || other.targets.count != 1 { XCTFail("Unrelated system corner changed the layout") }
    }
    check("A corner the system fires is recognized so a push into its tip is not sent to a neighbor") {
        // The neighbor starts 100 pt lower: the top-right corner is exposed, and the row
        // of its tip is beyond the neighbor's extent.
        let neighbor = CGRect(x: 2048, y: 100, width: 1080, height: 1052)
        let tip = CGPoint(x: 2047, y: 0)
        // Whether or not this app also uses the corner, the system fires it there.
        for targets in [[HotCornerTarget(corner: .topRight, modifiers: 0)], []] {
            let layout = HotCornerLayout(bounds: main, targets: targets, neighbors: [neighbor], system: [.topRight])
            if !layout.leftToSystem(at: tip, reach: 4) { XCTFail("System corner tip not recognized") }
            if layout.leftToSystem(at: CGPoint(x: 2047, y: 30), reach: 4) { XCTFail("Edge beside the corner taken for it") }
            if layout.leftToSystem(at: CGPoint(x: 2100, y: 0), reach: 4) { XCTFail("Off the main display") }
        }
        // Covered: the system ignores the corner, so nothing is left to it.
        let covering = CGRect(x: 2048, y: -384, width: 1080, height: 1920)
        let covered = HotCornerLayout(bounds: main, targets: [], neighbors: [covering], system: [.topRight])
        if covered.leftToSystem(at: tip, reach: 4) { XCTFail("Covered corner left to the system") }
        // Not a system corner at all.
        let plain = HotCornerLayout(bounds: main, targets: [], neighbors: [neighbor], system: [])
        if plain.leftToSystem(at: tip, reach: 4) { XCTFail("Corner the system does not use") }
    }
    check("One neighbor covering one corner: that corner stays here, the exposed one goes to the system") {
        // Covers the top-right corner only; the bottom-right one is exposed.
        let neighbor = CGRect(x: 2048, y: -384, width: 1080, height: 1000)
        let targets = [HotCornerTarget(corner: .topRight, modifiers: 0), HotCornerTarget(corner: .bottomRight, modifiers: 0)]
        let layout = HotCornerLayout(bounds: main, targets: targets, neighbors: [neighbor], system: [.topRight, .bottomRight])
        if layout.yielded != [.bottomRight] { XCTFail("Yielded \(layout.yielded)") }
        if layout.targets.map(\.corner) != [.topRight] { XCTFail("Targets \(layout.targets.map(\.corner))") }
        if layout.protectedCorners(previous: CGPoint(x: 2040, y: 30), flags: 0) != [.topRight] { XCTFail("Protection") }
        if !layout.leftToSystem(at: CGPoint(x: 2047, y: 1151), reach: 4) { XCTFail("Exposed system corner") }
        if layout.leftToSystem(at: CGPoint(x: 2047, y: 0), reach: 4) { XCTFail("Covered corner left to the system") }
    }
    check("Rebuilding the gate for another corner keeps a corner that already fired from firing again") {
        let left = HotCornerTarget(corner: .bottomLeft, modifiers: 0)
        let right = HotCornerTarget(corner: .topRight, modifiers: 0)
        var gate = HotCornerGate(bounds: main, targets: [left, right])
        let rest = CGPoint(x: 0, y: 1151)
        if gate.activation(previous: CGPoint(x: 8, y: 1140), point: rest, flags: 0) != .bottomLeft { XCTFail("Did not fire") }
        // The top-right corner goes to the system while the pointer rests bottom-left.
        var next = HotCornerGate(bounds: main, targets: [left])
        next.keepLatches(of: gate)
        if next.activation(previous: rest, point: CGPoint(x: 1, y: 1151), flags: 0) != nil { XCTFail("Fired again") }
        // Leaving and coming back fires as usual.
        _ = next.activation(previous: rest, point: CGPoint(x: 400, y: 700), flags: 0)
        if next.activation(previous: CGPoint(x: 8, y: 1140), point: rest, flags: 0) != .bottomLeft { XCTFail("Did not rearm") }
        // A different main display starts clean; so does a corner whose action changed.
        var moved = HotCornerGate(bounds: CGRect(x: 0, y: 0, width: 1512, height: 982), targets: [left])
        moved.keepLatches(of: gate)
        if moved.activation(previous: CGPoint(x: 8, y: 970), point: CGPoint(x: 0, y: 981), flags: 0) != .bottomLeft {
            XCTFail("Latch carried to another display")
        }
        var changed = HotCornerGate(bounds: main, targets: [HotCornerTarget(corner: .bottomLeft, modifiers: 0, action: 4)])
        changed.keepLatches(of: gate)
        if changed.activation(previous: rest, point: CGPoint(x: 1, y: 1151), flags: 0) != .bottomLeft {
            XCTFail("Latch carried to a changed corner")
        }
    }
    check("Correction can call a push into an exposed corner's tip an ordinary crossing; the corner still owns the tip") {
        // The neighbor starts 100 pt lower, so the corner is exposed and macOS stops the
        // pointer in its tip. Physically the tall neighbor reaches above the main
        // display, so with correction that row has a counterpart on it: a `.move`.
        let neighbor = CGRect(x: 2048, y: 100, width: 1080, height: 1052)
        var config = BridgeConfiguration()
        config.correctCursor = true
        let router = ScreenRouter(screens: [ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 595, height: 335)),
                                            ScreenNode(id: "tall", bounds: neighbor, size: PhysicalSize(width: 613, height: 597))],
                                  configuration: config)
        let tip = CGPoint(x: 2047, y: 0)
        // A firm push (macOS has already stopped the pointer there, the device keeps moving).
        guard case .move = router.cross(previous: tip, proposed: tip, delta: CGPoint(x: 60, y: 0),
                                        protectedCorners: []) else { return XCTFail("Not an ordinary crossing") }
        // So the engine must ask the layout before it moves the pointer, for both kinds of corner.
        let system = HotCornerLayout(bounds: main, targets: [], neighbors: [neighbor], system: [.topRight])
        if !system.leftToSystem(at: tip, reach: 4) { XCTFail("System corner tip") }
        let own = HotCornerLayout(bounds: main, targets: [HotCornerTarget(corner: .topRight, modifiers: 0)], neighbors: [neighbor])
        if own.triggering(at: tip, flags: 0, reach: 4) != .topRight { XCTFail("Own corner tip") }
    }
    check("A corner is pushed into only from its own display: a pointer coming back from the neighbor is a crossing") {
        // The neighbor covers the corner; it is smaller, so the row it is left at lands lower on the main display.
        let neighbor = CGRect(x: 2048, y: 0, width: 1512, height: 982)
        var config = BridgeConfiguration()
        config.correctCursor = true
        let router = ScreenRouter(screens: [ScreenNode(id: "main", bounds: main, size: PhysicalSize(width: 595, height: 335)),
                                            ScreenNode(id: "small", bounds: neighbor, size: PhysicalSize(width: 301, height: 196))],
                                  configuration: config)
        // macOS has already put the pointer on the main display, in the corner's trigger area.
        let from = CGPoint(x: 2050, y: 2), landed = CGPoint(x: 2047, y: 2)
        guard case .move(let corrected) = router.cross(previous: from, proposed: landed, delta: CGPoint(x: -3, y: 0),
                                                       protectedCorners: []) else { return XCTFail("Return is not a crossing") }
        if corrected.y < 50 { XCTFail("Corrected landing should be well below the corner: \(corrected)") }
        let own = HotCornerLayout(bounds: main, targets: [HotCornerTarget(corner: .topRight, modifiers: 0)], neighbors: [neighbor])
        if own.push(previous: from, point: landed, flags: 0, reach: 4) != nil { XCTFail("A return was taken for the corner") }
        // The same spot reached from the main display is the corner being used.
        if own.push(previous: CGPoint(x: 2040, y: 2), point: landed, flags: 0, reach: 4) != .fires(.topRight) { XCTFail("Own corner") }
        // A corner the system fires: its tip is left alone from the main display, not on the way back.
        let lower = CGRect(x: 2048, y: 2, width: 1512, height: 982)
        let system = HotCornerLayout(bounds: main, targets: [], neighbors: [lower], system: [.topRight])
        let tip = CGPoint(x: 2047, y: 3)
        if system.push(previous: CGPoint(x: 2050, y: 3), point: tip, flags: 0, reach: 4) != nil { XCTFail("A return was left to the system") }
        if system.push(previous: CGPoint(x: 2040, y: 3), point: tip, flags: 0, reach: 4) != .leftToSystem { XCTFail("System corner tip") }
        // Away from any corner there is nothing to decide.
        if own.push(previous: CGPoint(x: 2040, y: 600), point: CGPoint(x: 2047, y: 600), flags: 0, reach: 4) != nil { XCTFail("Mid-edge") }
    }
    check("A barrier names the corner it holds or is letting go of, until the pointer is clear of it") {
        var barrier = CornerBarrier(bounds: main, band: 48)
        if barrier.engaged != nil { XCTFail("Engaged before anything happened") }
        barrier.arm(.topRight)
        if barrier.engaged != .topRight { XCTFail("Not engaged while holding") }
        // Inward travel releases the hold; the corner stays engaged while the pointer is near.
        _ = barrier.shouldBypass(point: CGPoint(x: 2020, y: 20), delta: CGPoint(x: -30, y: 0), escape: false)
        if barrier.active != nil || barrier.engaged != .topRight { XCTFail("Released corner not engaged") }
        _ = barrier.shouldBypass(point: CGPoint(x: 1800, y: 300), delta: CGPoint(x: -200, y: 280), escape: false)
        if barrier.engaged != nil { XCTFail("Still engaged far from the corner") }
    }
    return count
}
