import Foundation
import CoreGraphics
import BridgeCore

var failures = 0
func XCTFail(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
    failures += 1
    print("FAIL: \(message) at \(file):\(line)")
}
func XCTAssertEqual(_ actual: Double, _ expected: Double, accuracy: Double = 0.000001,
                            file: StaticString = #filePath, line: UInt = #line) {
    if !actual.isFinite || !expected.isFinite || abs(actual - expected) > accuracy {
        XCTFail("Expected \(expected), got \(actual)", file: file, line: line)
    }
}

final class MappingTests {
    // System layout has the portrait display 160pt lower, while the physical
    // screens are centered. Both screens have 4 logical points per millimetre.
    let left = Surface(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), heightMM: 270, topMM: 0)
    let right = Surface(bounds: CGRect(x: 1920, y: 160, width: 1080, height: 1920), heightMM: 480, topMM: -105)
    func destination(_ result: Crossing, file: StaticString = #filePath, line: UInt = #line) -> CGPoint {
        guard case .move(let point) = result else { XCTFail("Expected crossing", file: file, line: line); return .zero }
        return point
    }
    func testCenterMatchesDespiteSystemOffset() {
        let p = destination(Mapper.cross(previous: CGPoint(x: 1918, y: 540), proposed: CGPoint(x: 1925, y: 540),
                                         deltaX: 7, left: left, right: right, corner: 20))
        XCTAssertEqual(p.y, 1120, accuracy: 0.001)
        XCTAssertEqual(p.x, 1925, accuracy: 0.001)
    }
    func testRoundTripPreservesHeight() {
        for y in stride(from: 25.0, to: 1055, by: 25) {
            let there = destination(Mapper.cross(previous: CGPoint(x: 1919, y: y), proposed: CGPoint(x: 1922, y: y),
                                                 deltaX: 3, left: left, right: right, corner: 20))
            let back = destination(Mapper.cross(previous: there, proposed: CGPoint(x: 1919, y: there.y),
                                                deltaX: -3, left: left, right: right, corner: 20))
            XCTAssertEqual(back.y, y, accuracy: 0.001)
        }
    }
    func testProtectedCornerStopsNativeCrossing() {
        let result = Mapper.cross(previous: CGPoint(x: 1918, y: 5), proposed: CGPoint(x: 1925, y: 5),
                                  deltaX: 7, left: left, right: right, corner: 20)
        guard case .hold(let point) = result else { return XCTFail("Corner must stay on source") }
        XCTAssertEqual(point.x, 1919)
        XCTAssertEqual(point.y, 5)
    }
    func testClampedEdgeCanCrossWithoutSystemOverlap() {
        let p = destination(Mapper.cross(previous: CGPoint(x: 1918, y: 100), proposed: CGPoint(x: 1919, y: 100),
                                         deltaX: 5, left: left, right: right, corner: 20))
        XCTAssertEqual(p.y, 680, accuracy: 0.001)
    }
    func testNoDestinationAtPhysicalHeightEntersNearestEnd() {
        guard case .beyond(let p) = Mapper.cross(previous: CGPoint(x: 1921, y: 200), proposed: CGPoint(x: 1915, y: 200),
                                                 deltaX: -6, left: left, right: right, corner: 20) else {
            return XCTFail("Expected a beyond crossing")
        }
        // Above the shorter display's physical top: its top end, kept out of corner reach.
        XCTAssertEqual(p.x, 1915)
        XCTAssertEqual(p.y, HotCornerGate.touchReach + 1)
    }
    func testMixedDensityUsesPhysicalHeight() {
        let dense = Surface(bounds: CGRect(x: 1920, y: -300, width: 1440, height: 2560), heightMM: 480, topMM: -105)
        let p = destination(Mapper.cross(previous: CGPoint(x: 1919, y: 270), proposed: CGPoint(x: 1923, y: 270),
                                         deltaX: 4, left: left, right: dense, corner: 20))
        XCTAssertEqual(p.y, 620, accuracy: 0.001)
        XCTAssertEqual(p.x, 1924, accuracy: 0.001)
    }
    func testOrdinaryMovementDoesNotWarp() {
        let result = Mapper.cross(previous: CGPoint(x: 300, y: 500), proposed: CGPoint(x: 305, y: 500),
                                  deltaX: 5, left: left, right: right, corner: 20)
        guard case .none = result else { return XCTFail("Ordinary movement must pass through") }
    }
    func testNegativeGlobalCoordinates() {
        let a = Surface(bounds: CGRect(x: -1920, y: -200, width: 1920, height: 1080), heightMM: 270, topMM: 0)
        let b = Surface(bounds: CGRect(x: 0, y: 0, width: 1080, height: 1920), heightMM: 480, topMM: -105)
        let p = destination(Mapper.cross(previous: CGPoint(x: -2, y: 340), proposed: CGPoint(x: 2, y: 340),
                                         deltaX: 4, left: a, right: b, corner: 20))
        XCTAssertEqual(p.y, 960, accuracy: 0.001)
    }
    func testInvalidHeightFailsOpen() {
        let invalid = Surface(bounds: right.bounds, heightMM: .nan, topMM: 0)
        let result = Mapper.cross(previous: CGPoint(x: 1919, y: 540), proposed: CGPoint(x: 1921, y: 540),
                                  deltaX: 2, left: left, right: invalid, corner: 20)
        guard case .none = result else { return XCTFail("Invalid geometry must pass through") }
    }
    func testZeroProtectionAllowsCorner() {
        _ = destination(Mapper.cross(previous: CGPoint(x: 1919, y: 0), proposed: CGPoint(x: 1921, y: 0),
                                     deltaX: 2, left: left, right: right, corner: 0))
    }
}

@main
enum MappingChecks {
    static func main() {
        let tests = MappingTests()
        tests.testCenterMatchesDespiteSystemOffset()
        tests.testRoundTripPreservesHeight()
        tests.testProtectedCornerStopsNativeCrossing()
        tests.testClampedEdgeCanCrossWithoutSystemOverlap()
        tests.testNoDestinationAtPhysicalHeightEntersNearestEnd()
        tests.testMixedDensityUsesPhysicalHeight()
        tests.testOrdinaryMovementDoesNotWarp()
        tests.testNegativeGlobalCoordinates()
        tests.testInvalidHeightFailsOpen()
        tests.testZeroProtectionAllowsCorner()
        let total = 10 + runRoutingChecks() + runContinuityChecks() + runHotCornerChecks() + runReviewChecks() + runDisplayChecks() + runDiagramChecks() + runArrangementChecks()
        print("\(total) mapping checks: \(failures == 0 ? "PASS" : "FAIL (\(failures) assertions)")")
        exit(failures == 0 ? 0 : 1)
    }
}
