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
    return count
}
