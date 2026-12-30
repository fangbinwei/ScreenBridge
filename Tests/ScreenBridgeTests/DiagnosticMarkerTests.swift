import Foundation
import XCTest

/// The same test runs in both consumer test bundles. Keep all fixture bytes unchanged.
final class DiagnosticMarkerTests: XCTestCase {
    func testCompleteMarkersWithCombiningSuffixes() throws {
        let cases = try DiagnosticCases.load(Bundle.module.url(forResource: "apple-cases.v2", withExtension: "json"))
        let valid = Data(#"{"count":3}"#.utf8)
        func detected(_ id: String, summary: String = "", json: Data) throws -> Bool {
            do {
                _ = try cases.check(json: json, summary: summary)
                return false
            } catch DiagnosticCases.Failure.disclosed(let found) where found == id {
                return true
            }
        }
        var missed = 0
        for row in cases.diagnosticExport {
            for marker in row.forbidden {
                for suffix in ["\u{0301}", "\u{200D}", "\u{FE0F}", "\u{20E3}", "→"] {
                    let value = marker.uppercased() + suffix
                    if try !detected(row.id, summary: value, json: valid) { missed += 1 }
                    for object in [[value: 1] as [String: Any], ["x": [value]]] {
                        let json = try JSONSerialization.data(withJSONObject: object)
                        if try !detected(row.id, json: json) { missed += 1 }
                    }
                }
            }
        }
        XCTAssertEqual(missed, 0, "unreported complete markers")
        let duplicate = Data(#"{"x":"ROUTE-AX\u0033\u0031\u0301","x":"ok"}"#.utf8)
        XCTAssertTrue(try detected("report.url", json: duplicate), "unreported escaped marker")
        XCTAssertTrue(try detected("report.error", summary: "调试示\u{F9B5}", json: valid))
        _ = try cases.check(json: valid, summary: "route-ax3\u{0301}1")
    }
}
