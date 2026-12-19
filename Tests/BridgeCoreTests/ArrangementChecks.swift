import Foundation
import CoreGraphics
import BridgeCore

/// Arranging displays by dragging them in the picture: who can be dragged and how far,
/// the whole-point solve, and how a write to the system is judged.
func runArrangementChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    func expect(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        if !condition { XCTFail(message, file: file, line: line) }
    }
    func node(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ mmW: Double, _ mmH: Double) -> ScreenNode {
        ScreenNode(id: id, bounds: CGRect(x: x, y: y, width: w, height: h), size: PhysicalSize(width: mmW, height: mmH))
    }
    // The owner's desk with all three centers level; a chain; a 2×2 loop with a tail on
    // `b`; two neighbors on one edge; two displays stacked.
    let main = node("main", 0, 0, 2048, 1152, 595, 335)
    let desk = [node("mac", -1512, 85, 1512, 982, 301, 196), main, node("dell", 2048, -384, 1080, 1920, 336, 597)]
    let chain = [node("m", 0, 0, 2000, 1000, 500, 250), node("b", 2000, 100, 1600, 900, 400, 225),
                 node("c", 3600, 300, 1200, 800, 300, 200)]
    let grid = [node("a", 0, 0, 1000, 800, 300, 240), node("b", 1000, 0, 1000, 800, 300, 240),
                node("c", 0, 800, 1000, 800, 300, 240), node("d", 1000, 800, 1000, 800, 300, 240),
                node("e", 2000, 100, 800, 600, 240, 180)]
    let split = [node("m", 0, 0, 2000, 1200, 500, 300), node("r1", 2000, 0, 1000, 500, 250, 125),
                 node("r2", 2000, 600, 1000, 600, 250, 150)]
    let stack = [node("top", 0, 0, 1600, 900, 400, 225), node("bottom", 100, 900, 1400, 800, 350, 200)]

    func on(_ screens: [ScreenNode], correct: Bool = true, pairs: [String: PairCalibration] = [:]) -> ScreenRouter {
        var config = BridgeConfiguration()
        config.correctCursor = correct
        config.pairs = pairs
        return ScreenRouter(screens: screens, configuration: config)
    }
    /// The drag of a display that can be dragged; a failure counts against the check.
    func drag(_ router: ScreenRouter, _ screen: String, main: String,
              file: StaticString = #filePath, line: UInt = #line) -> ArrangementDrag? {
        guard case .success(let found) = router.arrangementDrag(of: screen, main: main) else {
            XCTFail("\(screen) should be draggable", file: file, line: line)
            return nil
        }
        return found
    }
    func refusal(_ router: ScreenRouter, _ screen: String, main: String) -> ArrangementRefusal? {
        guard case .failure(let why) = router.arrangementDrag(of: screen, main: main) else { return nil }
        return why
    }

    check("A neighbor of the main display can be dragged along its seam") {
        let router = on(desk)
        if let dell = drag(router, "dell", main: "main") {
            expect(dell.parent == "main" && dell.link == "h:main:dell" && !dell.vertical, "the DELL hangs off the main display")
            expect(dell.branch == ["dell"], "only the DELL moves, got \(dell.branch)")
            expect(dell.range == -1534...1534, "got \(dell.range)")
            XCTAssertEqual(dell.parentLength, 335)
            XCTAssertEqual(dell.childLength, 597)
        }
        if let mac = drag(router, "mac", main: "main") {
            expect(mac.link == "h:mac:main" && mac.parent == "main", "the MacBook is the seam's first display")
            expect(mac.range == -1065...1065, "got \(mac.range)")
        }
        expect(refusal(router, "main", main: "main") == .main, "the main display stays")
    }
    check("A display behind another moves with it") {
        let router = on(chain)
        let tree = router.tree(from: "m")
        expect(tree.map(\.screen) == ["b", "c"] && tree.map(\.parent) == ["m", "b"], "placed in the order they are reached")
        if let b = drag(router, "b", main: "m") {
            expect(b.branch == ["b", "c"], "got \(b.branch)")
            expect(b.range == -998...898, "got \(b.range)")
        }
        if let c = drag(router, "c", main: "m") {
            expect(c.parent == "b" && c.branch == ["c"], "the far display slides along the middle one")
        }
    }
    check("A display in a loop cannot be dragged; a tail hanging off the loop can") {
        let router = on(grid)
        for inLoop in ["b", "c", "d"] {
            expect(refusal(router, inLoop, main: "a") == .loop, "\(inLoop) is held from two sides")
        }
        if let e = drag(router, "e", main: "a") {
            expect(e.parent == "b" && e.branch == ["e"], "the tail hangs off b")
            // At 100 its corner meets d's. One point further its left side would run along
            // d's right side for a point, which Topology.links does not see.
            expect(e.range == -698...100, "got \(e.range)")
        }
    }
    check("Two neighbors on one edge stop short of each other") {
        if let r1 = drag(on(split), "r1", main: "m") { expect(r1.range == -498...98, "got \(r1.range)") }
    }
    check("A display that only touches at a corner is not part of it") {
        let router = on([main, node("diagonal", 2048, 1152, 1080, 1920, 336, 597)])
        expect(refusal(router, "diagonal", main: "main") == .detached, "corner contact is no seam")
    }
    check("Stacked displays slide sideways") {
        if let bottom = drag(on(stack), "bottom", main: "top") {
            expect(bottom.vertical && bottom.link == "v:top:bottom", "got \(bottom.link)")
        }
    }

    // MARK: The plan: position, snapping, whole points and the remainder

    func frame(_ diagram: CrossingDiagram, _ id: String) -> CGRect {
        diagram.screens.first { $0.id == id }?.frame ?? .null
    }
    check("Where a display is") {
        let router = on(desk)
        guard let dell = drag(router, "dell", main: "main"), let mac = drag(router, "mac", main: "main") else { return }
        XCTAssertEqual(router.position(of: dell), -131, accuracy: 0.01)
        XCTAssertEqual(router.position(of: mac), 69.5, accuracy: 0.01)
        XCTAssertEqual(dell.centerOffset(at: router.position(of: dell)), 0, accuracy: 0.01)
        XCTAssertEqual(mac.centerOffset(at: router.position(of: mac)), 0, accuracy: 0.01)
        XCTAssertEqual(dell.position(centerOffset: dell.centerOffset(at: 12.3)), 12.3, accuracy: 1e-9)
    }
    check("Every reachable position is hit exactly, a point at most from the arrangement") {
        let router = on(desk)
        guard let dell = drag(router, "dell", main: "main") else { return }
        let lo = router.reach(dell, shift: dell.range.lowerBound), hi = router.reach(dell, shift: dell.range.upperBound)
        let before = Set(router.links.map(\.id))
        for (index, target) in stride(from: lo + 0.2, to: hi, by: 7.3).enumerated() {
            let plan = router.plan(dell, to: target)
            XCTAssertEqual(plan.position, target, accuracy: 1e-9)
            expect(!plan.clamped, "\(target) is within reach")
            expect(abs(plan.offset) <= 0.5 * 597.0 / 1920 + 1e-9, "the remainder \(plan.offset) is more than half a point at \(target)")
            let moved = router.applying(plan)
            XCTAssertEqual(moved.position(of: dell), target, accuracy: 1e-9)
            expect(Set(moved.links.map(\.id)) == before, "the seams changed at \(target)")
            guard index % 40 == 5, let again = drag(moved, "dell", main: "main") else { continue }
            expect(again.range == (dell.range.lowerBound - plan.shift)...(dell.range.upperBound - plan.shift),
                   "the same boundaries seen from the new place, got \(again.range)")
            expect(moved.plan(again, to: target).changesNothing, "planning the same position again changes nothing")
        }
    }
    check("The position rises with every point, without a jump") {
        let router = on(desk)
        for (screen, step) in [("dell", 597.0 / 1920), ("mac", 335.0 / 1152)] {
            guard let found = drag(router, screen, main: "main") else { continue }
            var worst = (least: Double.infinity, most: 0.0)
            for shift in found.range.lowerBound..<found.range.upperBound {
                let rise = router.reach(found, shift: shift + 1) - router.reach(found, shift: shift)
                worst = (min(worst.least, rise), max(worst.most, rise))
            }
            expect(worst.least > 0, "\(screen) must move further with every point, least rise \(worst.least)")
            expect(worst.most <= step + 1e-9, "\(screen) jumps \(worst.most) mm in one point")
        }
    }
    check("Centered means centered") {
        let low = [desk[0], main, node("dell", 2048, -300, 1080, 1920, 336, 597)]
        let router = on(low)
        guard let dell = drag(router, "dell", main: "main") else { return }
        let diagram = router.applying(router.plan(dell, to: dell.snapPosition(.center))).diagram(from: "main")
        XCTAssertEqual(frame(diagram, "dell").midY, frame(diagram, "main").midY, accuracy: 0.01)
        for line in diagram.lines { XCTAssertEqual(line.deviation, 0, accuracy: 0.01) }
    }
    check("The left neighbor moves the way it is dragged") {
        let router = on(desk)
        guard let mac = drag(router, "mac", main: "main") else { return }
        let plan = router.plan(mac, to: router.position(of: mac) + 10)
        expect(plan.shift > 0, "down on the desk is down in the system, got \(plan.shift)")
        expect(plan.origins["mac"] == CGPoint(x: -1512, y: 85 + Double(plan.shift)), "got \(String(describing: plan.origins["mac"]))")
        let moved = router.applying(plan)
        XCTAssertEqual(frame(moved.diagram(from: "main"), "mac").minY, frame(router.diagram(from: "main"), "mac").minY + 10, accuracy: 1e-6)
        expect(moved.configuration.pairs["h:mac:main"]?.alignment == "auto", "a moved seam follows the arrangement")
    }
    check("A chain moves together and its far seam lands as before") {
        let router = on(chain)
        guard let b = drag(router, "b", main: "m") else { return }
        let plan = router.plan(b, to: router.position(of: b) + 30)
        expect(plan.origins["b"] == CGPoint(x: 2000, y: 100 + Double(plan.shift)), "b moves along y only")
        expect(plan.origins["c"] == CGPoint(x: 3600, y: 300 + Double(plan.shift)), "c moves with it")
        func far(_ router: ScreenRouter) -> Double {
            router.links.first { $0.id == "h:b:c" }?.secondOrigin(calibration: .init(), branching: false) ?? .nan
        }
        XCTAssertEqual(far(router.applying(plan)), far(router), accuracy: 1e-9)
    }
    check("Stacked displays change x only") {
        let router = on(stack)
        if let bottom = drag(router, "bottom", main: "top") {
            let plan = router.plan(bottom, to: router.position(of: bottom) + 20)
            expect(plan.origins["bottom"]?.y == 900 && plan.origins["bottom"]?.x != 100, "got \(String(describing: plan.origins["bottom"]))")
            XCTAssertEqual(frame(router.applying(plan).diagram(from: "top"), "bottom").minX,
                           frame(router.diagram(from: "top"), "bottom").minX + 20, accuracy: 1e-6)
        }
        if let top = drag(router, "top", main: "bottom") {
            let plan = router.plan(top, to: router.position(of: top) - 15)
            expect(plan.origins["top"]?.y == 0 && plan.shift < 0, "got \(String(describing: plan.origins["top"]))")
            XCTAssertEqual(frame(router.applying(plan).diagram(from: "bottom"), "top").minX,
                           frame(router.diagram(from: "bottom"), "top").minX - 15, accuracy: 1e-6)
        }
    }
    check("Outside what the arrangement allows it stops at the boundary, with nothing left over") {
        let router = on(desk)
        guard let dell = drag(router, "dell", main: "main") else { return }
        let far = router.plan(dell, to: 5000)
        expect(far.clamped && far.shift == 1534 && far.shortEdge, "got shift \(far.shift)")
        expect(abs(far.offset) < 1e-9, "no offset papers over the rest, got \(far.offset)")
        expect(router.plan(dell, to: -5000).shift == -1534, "the other boundary")
    }
    check("Between two points it stays where it is, or takes the nearer one") {
        let router = on(desk)
        guard let dell = drag(router, "dell", main: "main") else { return }
        func reach(_ shift: Int) -> Double { router.reach(dell, shift: shift) }
        for (target, shift) in [((reach(0) + reach(1)) / 2, 0), ((reach(-1) + reach(0)) / 2, 0), (reach(1), 1),
                                ((reach(1) + reach(2)) / 2, 1), ((reach(-2) + reach(-1)) / 2, -1)] {
            let plan = router.plan(dell, to: target)
            expect(plan.shift == shift, "\(target) should give \(shift), got \(plan.shift)")
            expect(!plan.changesNothing, "\(target) is a real move")
        }
    }
    check("A seam that is already short can still be adjusted") {
        let router = on([node("m", 0, 0, 2000, 1000, 500, 250), node("s", 2000, 950, 1000, 800, 250, 200)])
        guard let short = drag(router, "s", main: "m") else { return }
        let plan = router.plan(short, to: router.position(of: short) - 5)
        expect(!plan.clamped && plan.shift < 0 && plan.shortEdge, "got shift \(plan.shift), short \(plan.shortEdge)")
    }
    check("An old offset is left alone until the display is moved") {
        let offset = on(desk, pairs: ["h:main:dell": PairCalibration(offset: 12)])
        if let dell = drag(offset, "dell", main: "main") {
            let still = offset.plan(dell, to: offset.position(of: dell))
            expect(still.changesNothing && still.shift == 0 && still.origins.isEmpty, "a click writes nothing")
            let moved = offset.plan(dell, to: offset.position(of: dell) + 1)
            expect(!moved.changesNothing && abs(moved.offset) <= 0.16, "the old offset goes into the arrangement, left \(moved.offset)")
        }
        let top = on(desk, pairs: ["h:main:dell": PairCalibration(alignment: "start", offset: 0)])
        if let dell = drag(top, "dell", main: "main") {
            XCTAssertEqual(top.position(of: dell), 0, accuracy: 0.001)
            expect(top.plan(dell, to: top.position(of: dell)).changesNothing, "an old alignment mode is left alone too")
            let moved = top.applying(top.plan(dell, to: 20))
            expect(moved.configuration.pairs["h:main:dell"]?.alignment == "auto", "a moved seam follows the arrangement")
            XCTAssertEqual(moved.position(of: dell), 20, accuracy: 1e-9)
        }
    }
    check("Snapping") {
        let router = on(desk)
        if let dell = drag(router, "dell", main: "main") {
            let top = router.plan(dell, to: 2.2, snapping: true)
            expect(top.snap == .start, "tops level"); XCTAssertEqual(top.position, 0)
            let bottom = router.plan(dell, to: -260, snapping: true)
            expect(bottom.snap == .end, "bottoms level"); XCTAssertEqual(bottom.position, -262)
            let free = router.plan(dell, to: 2.2, snapping: false)
            expect(free.snap == nil, "no snapping unless asked"); XCTAssertEqual(free.position, 2.2)
        }
        let two = on(split)
        if let r1 = drag(two, "r1", main: "m") {
            // Bottoms level would be 175 mm, which the display below does not allow.
            let plan = two.plan(r1, to: r1.snapPosition(.end) + 1, snapping: true)
            expect(plan.clamped && plan.snap == nil && plan.shift == 98, "got shift \(plan.shift), snap \(String(describing: plan.snap))")
        }
    }
    check("Already there, it still says where it is") {
        let router = on(desk)
        guard let dell = drag(router, "dell", main: "main") else { return }
        // The fixture's DELL is centered exactly.
        let centered = router.plan(dell, to: -128.5, snapping: true)
        expect(centered.changesNothing && centered.snap == .center && centered.shift == 0 && centered.origins.isEmpty,
               "snapped back to the center it is at")
        let moved = router.applying(router.plan(dell, to: 5000))
        guard let again = drag(moved, "dell", main: "main") else { return }
        let pushed = moved.plan(again, to: 5000)
        expect(pushed.changesNothing && pushed.clamped, "at the boundary already, and says so")
    }
    check("The plan is the same with correction off") {
        let with = on(desk), without = on(desk, correct: false)
        guard let dell = drag(with, "dell", main: "main"), let same = drag(without, "dell", main: "main") else { return }
        expect(dell == same, "what can be dragged does not depend on correction")
        expect(with.plan(dell, to: with.position(of: dell) + 30) == without.plan(same, to: without.position(of: same) + 30),
               "nor does where it goes")
    }
    return count
}
