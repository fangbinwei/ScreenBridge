import Foundation
import BridgeCore

func runContinuityChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    let t: UInt64 = 1_000_000_000
    let destination = CGPoint(x: 2050, y: 642)
    check("Hardware Mach ticks and synthetic nanoseconds share the ordering clock") {
        let clock = PointerEventClock(numerator: 125, denominator: 3)
        let now: UInt64 = 30_000_000_000_000
        let ticks: UInt64 = 720_000_000_000
        XCTAssertEqual(Double(clock.normalize(ticks, now: now)!), Double(now), accuracy: 1)
        XCTAssertEqual(Double(clock.normalize(now, now: now)!), Double(now), accuracy: 1)
    }
    check("Fresh hardware events are not permanently dropped after synthetic positioning") {
        let clock = PointerEventClock(numerator: 125, denominator: 3)
        let completed: UInt64 = 30_000_000_000_000
        var pointer = PointerContinuity()
        pointer.relocated(to: destination, at: completed)
        for step in 1...2000 {
            let stamp = UInt64(720_000_000_000 + step * 24_000)
            let now = completed + UInt64(step) * 1_000_000
            if !pointer.accepts(timestamp: clock.normalize(stamp, now: now) ?? 0) {
                return XCTFail("Fresh physical input was mistaken for a stale event")
            }
        }
        let queued = clock.normalize(719_999_976_000, now: completed + 1_000_000)!
        if pointer.accepts(timestamp: queued) { XCTFail("Actually queued pre-positioning input passed") }
    }
    check("An unknown or zero timestamp cannot freeze the movement stream") {
        let clock = PointerEventClock(numerator: 125, denominator: 3)
        let now: UInt64 = 30_000_000_000_000
        var pointer = PointerContinuity()
        pointer.relocated(to: destination, at: now)
        for raw: UInt64 in [0, 1, UInt64.max] {
            if clock.normalize(raw, now: now) != nil { XCTFail("Unrelated clock accepted as ordering evidence") }
            if !pointer.accepts(timestamp: clock.normalize(raw, now: now) ?? 0) { XCTFail("Unknown clock blocks movement") }
        }
    }
    check("A one-to-one Intel timebase preserves event timestamps") {
        let clock = PointerEventClock(numerator: 1, denominator: 1)
        XCTAssertEqual(Double(clock.normalize(t, now: t + 1_000)!), Double(t))
    }
    check("Ordinary movement passes without a positioning echo") {
        let pointer = PointerContinuity(previous: .zero)
        if !pointer.accepts(timestamp: t) { XCTFail("Unexpected blocking") }
    }
    check("Queued events from before positioning completed cannot undo the origin") {
        var pointer = PointerContinuity()
        let completed = t + 1_000_000
        pointer.relocated(to: destination, at: completed)
        for stamp in [t - 1, t, t + 500_000, completed] {
            if pointer.accepts(timestamp: stamp) { XCTFail("Accepted a stale origin") }
        }
        XCTAssertEqual(pointer.previous!.x, destination.x)
        XCTAssertEqual(pointer.previous!.y, destination.y)
    }
    check("The first fresh movement and immediate reversal do not wait for an echo") {
        var pointer = PointerContinuity()
        pointer.relocated(to: destination, at: t)
        if !pointer.accepts(timestamp: t + 1) { XCTFail("Fresh movement was delayed") }
        pointer.observe(CGPoint(x: 2047, y: 642))
        XCTAssertEqual(pointer.previous!.x, 2047)
    }
    check("Missing positioning echoes cannot leave the stream waiting or timed out") {
        var pointer = PointerContinuity()
        pointer.relocated(to: destination, at: t)
        for stamp in [t + 1, t + 50_000_000, t + 500_000_000] {
            if !pointer.accepts(timestamp: stamp) { XCTFail("Synchronous movement needs no acknowledgement") }
        }
    }
    check("A second relocation updates the cutoff without adding a cooldown") {
        var pointer = PointerContinuity()
        pointer.relocated(to: destination, at: t)
        pointer.relocated(to: .zero, at: t + 100)
        if pointer.accepts(timestamp: t + 50) { XCTFail("Old second-crossing event passed") }
        if !pointer.accepts(timestamp: t + 101) { XCTFail("Fresh second-crossing event blocked") }
    }
    check("Rounding keeps mapped points inside every edge of the selected screen") {
        for bounds in [CGRect(x: 0, y: 0, width: 2048, height: 1152),
                       CGRect(x: -1080, y: -1920, width: 1080, height: 1920),
                       CGRect(x: -100.2, y: 23.2, width: 200.4, height: 100.4)] {
            for x in [bounds.minX + 0.01, bounds.maxX - 0.01] {
                for y in [bounds.minY + 0.01, bounds.maxY - 0.01] {
                    guard let point = PointerDestination.rounded(CGPoint(x: x, y: y), in: bounds),
                          bounds.contains(point) else { return XCTFail("Quantization escaped the target display") }
                }
            }
        }
        let bounds = CGRect(x: 0, y: 0, width: 2048, height: 1152)
        let point = PointerDestination.rounded(CGPoint(x: 2046.9091, y: 1151.7905), in: bounds)!
        XCTAssertEqual(point.y, 1151)
    }
    let left = Surface(bounds: CGRect(x: 0, y: 0, width: 2048, height: 1152), heightMM: 330, topMM: 0)
    let right = Surface(bounds: CGRect(x: 2048, y: 185, width: 1080, height: 1920), heightMM: 600, topMM: -135)
    check("Native exposed top-right corner passes through without repositioning") {
        for x in [2047.0, 2047.75] {
            let r = Mapper.cross(previous: CGPoint(x: 2045, y: 3), proposed: CGPoint(x: x, y: 0),
                                 deltaX: 12, left: left, right: right, corner: 20)
            guard case .none = r else { return XCTFail("Native corner was intercepted") }
        }
    }
    check("Repeated motion against exposed corner remains untouched") {
        for _ in 0..<1000 {
            let r = Mapper.cross(previous: CGPoint(x: 2047.75, y: 0), proposed: CGPoint(x: 2047.75, y: 0),
                                 deltaX: 4, left: left, right: right, corner: 20)
            guard case .none = r else { return XCTFail("Repeated corner corrections") }
        }
    }
    check("Physical non-overlap already clamped by macOS needs no correction") {
        let r = Mapper.cross(previous: CGPoint(x: 2048, y: 200), proposed: CGPoint(x: 2048, y: 200),
                             deltaX: -5, left: left, right: right, corner: 20)
        guard case .none = r else { return XCTFail("Clamped edge was repositioned") }
    }
    return count
}
