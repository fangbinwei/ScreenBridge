import CryptoKit
import XCTest
@testable import ScreenBridge

/// A versioned subset of the shared Apple update cases. Tests run from this
/// checkout alone, with in-memory preferences and no release service.
final class UpdateContractTests: XCTestCase {
    private struct Contract: Decodable {
        struct Check: Decodable {
            let id: String
            let elapsedSeconds: Int?
            let retry: Bool
            let due: Bool

            private enum Key: CodingKey { case id, elapsedSeconds, retry, due }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: Key.self)
                id = try values.decode(String.self, forKey: .id)
                // An explicit null means no prior check. A missing key is malformed.
                elapsedSeconds = try values.decode(Int?.self, forKey: .elapsedSeconds)
                retry = try values.decode(Bool.self, forKey: .retry)
                due = try values.decode(Bool.self, forKey: .due)
            }
        }

        struct Selection: Decodable {
            enum Choice: String, Decodable { case skip, dismiss }
            let id: String
            let installing: Bool
            let choice: Choice
            let result: String
        }

        let schemaVersion: Int
        let sourceSHA256: String
        let automaticCheck: [Check]
        let updateChoice: [Selection]
    }

    private func contract() throws -> Contract {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "apple-cases.v1", withExtension: "json"))
        let data = try Data(contentsOf: url)
        // sourceSHA256 identifies the complete upstream file. Pin the exported
        // subset separately so even a one-second edit to a boundary is detected.
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "475e1da58b0b8f85a2732c203aaa5efa7d373ab02b84604ae567201e8aced045")
        let cases = try JSONDecoder().decode(Contract.self, from: data)
        XCTAssertEqual(cases.schemaVersion, 1)
        XCTAssertEqual(cases.sourceSHA256, "a29bdbaab911ec930d8cdc8286b1b1bf52e088ce5efbc5b67b3f6f4164e4ff62")
        XCTAssertEqual(cases.automaticCheck.count, 6)
        XCTAssertEqual(cases.updateChoice.count, 4)
        XCTAssertEqual(Set(cases.automaticCheck.map(\.id) + cases.updateChoice.map(\.id)).count, 10)
        return cases
    }

    func testReviewedScheduleDependency() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Package.resolved"))
        let lock = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let pins = try XCTUnwrap(lock["pins"] as? [[String: Any]])
        let selected = pins.filter { $0["identity"] as? String == "swift-app-services" }
        XCTAssertEqual(selected.count, 1)
        let pin = try XCTUnwrap(selected.first)
        XCTAssertEqual(pin["kind"] as? String, "remoteSourceControl")
        XCTAssertEqual(pin["location"] as? String, "https://github.com/fangbinwei/swift-app-services.git")
        let state = try XCTUnwrap(pin["state"] as? [String: String])
        let source = try Data(contentsOf: root.appendingPathComponent("scripts/app_services.json"))
        let review = try JSONDecoder().decode([String: String].self, from: source)
        XCTAssertEqual(review["identity"], pin["identity"] as? String)
        XCTAssertEqual(review["url"], pin["location"] as? String)
        XCTAssertEqual(state["version"], try XCTUnwrap(review["version"]))
        XCTAssertEqual(state["revision"], try XCTUnwrap(review["revision"]))
    }

    @MainActor func testRemainingDelayAndHeldUpdates() throws {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let preferences = AppPreferences()
        preferences.set(true, forKey: "updates.automatic")
        preferences.set("1.1.0", forKey: "updates.latest")
        preferences.set(now.addingTimeInterval(-37), forKey: "updates.lastAttempt")
        let installer = FakeInstaller()
        let checker = UpdateChecker(defaults: preferences, version: "1.0.0", installer: installer, now: { now }, fetch: {
            XCTFail("An early check or held update must not fetch")
            throw URLError(.cancelled)
        })
        defer { checker.stopForExit() }

        func expectDelay(_ seconds: TimeInterval, line: UInt = #line) throws {
            let start = Date()
            XCTAssertNil(checker.checkIfDue(), line: line)
            let end = Date()
            let timer = try XCTUnwrap(Mirror(reflecting: checker).children
                .first { $0.label == "timer" }?.value as? Timer, line: line)
            XCTAssertTrue(timer.isValid, line: line)
            XCTAssertGreaterThanOrEqual(timer.fireDate, start.addingTimeInterval(seconds - 0.1), line: line)
            XCTAssertLessThanOrEqual(timer.fireDate, end.addingTimeInterval(seconds + 0.1), line: line)
            timer.invalidate() // Simulate a one-shot timer firing before the next check.
        }

        try expectDelay(86_400 - 37)
        preferences.set(true, forKey: "updates.retry")
        try expectDelay(3_600 - 37)
        preferences.removeObject(forKey: "updates.retry")
        preferences.removeObject(forKey: "updates.lastAttempt")
        checker.reviewUpdate()
        XCTAssertEqual(checker.status, .installing)
        try expectDelay(3_600)
        installer.complete?(.staged)
        XCTAssertEqual(checker.status, .staged)
        try expectDelay(3_600)
    }

    func testMissingElapsedSecondsCannotStandForNoHistory() {
        let incomplete = Data(#"{"id":"due.first","retry":false,"due":true}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(Contract.Check.self, from: incomplete)) { error in
            guard case DecodingError.keyNotFound(let key, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(key.stringValue, "elapsedSeconds")
        }
    }

    @MainActor func testAutomaticCheck() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let installed = try XCTUnwrap(ReleaseVersion("1.0.0"))
        for row in try contract().automaticCheck {
            let preferences = AppPreferences()
            preferences.set(true, forKey: "updates.automatic")
            preferences.set(row.retry, forKey: "updates.retry")
            XCTAssertEqual(row.elapsedSeconds == nil, row.id == "due.first", row.id)
            if let elapsed = row.elapsedSeconds {
                preferences.set(now.addingTimeInterval(-Double(elapsed)), forKey: "updates.lastAttempt")
            }
            var calls = 0
            let checker = UpdateChecker(defaults: preferences, version: installed.number, now: { now }) {
                calls += 1
                return installed
            }
            defer { checker.stopForExit() }
            let request = checker.checkIfDue()
            XCTAssertEqual(request != nil, row.due, row.id)
            await request?.value
            XCTAssertEqual(calls, row.due ? 1 : 0, row.id)
        }
    }

    func testUpdateChoice() throws {
        let outcomes: [String: UpdateOutcome] = ["dismissed": .dismissed, "skipped": .skipped, "staged": .staged]
        for row in try contract().updateChoice {
            let expected = try XCTUnwrap(outcomes[row.result], row.id)
            let actual = UpdateOutcome.outcome(for: row.choice == .skip ? .skip : .dismiss,
                                               stage: row.installing ? .installing : .notDownloaded)
            XCTAssertEqual(actual, expected, row.id)
            if !row.installing {
                let downloaded = UpdateOutcome.outcome(for: row.choice == .skip ? .skip : .dismiss,
                                                       stage: .downloaded)
                XCTAssertEqual(downloaded, expected, "\(row.id) after download")
            }
        }
    }
}
