import XCTest
@testable import ScreenBridge

final class DiagnosticLogTests: XCTestCase {
    static let summaryKeys: Set<String> = [
        "version", "build", "commit", "edition", "macOS", "startedAt", "endedAt", "tapLocation",
        "trackingSessions", "positionCorrection", "cornerActivations", "beyondDisabled", "resistanceHolds",
        "mouseEvents", "corrections", "holds", "staleEvents", "timeoutRecoveries", "buttonResyncs",
        "configurationUpdates", "convertedTimestamps", "unknownTimestamps", "pointerPlacements",
        "cornerBarrierHolds", "releasedCrossings", "maxCallbackMS", "failed", "failureReason"
    ]

    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: URL { root.appendingPathComponent("ScreenBridge") }
    private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    override func tearDown() {
        try? fm.removeItem(at: root)
        super.tearDown()
    }

    private func summary(_ file: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    func testPausedRecordingRequiresConsentAndResetsEachTime() throws {
        let log = DiagnosticLog(folder: folder)
        let engine = CursorEngine(diagnostics: log)
        XCTAssertFalse(log.isEnabled)
        engine.stop()
        XCTAssertThrowsError(try engine.finishDiagnostics())
        try log.clear()
        XCTAssertFalse(exists(folder))

        XCTAssertTrue(engine.beginDiagnostics())
        XCTAssertFalse(engine.beginDiagnostics())
        let first = try XCTUnwrap(log.current)
        first.record { $0.mouseEvents = 10 }
        engine.stop()
        XCTAssertTrue(log.isEnabled)
        XCTAssertFalse(exists(folder))
        XCTAssertEqual(try engine.finishDiagnostics(), log.fileURL)
        XCTAssertFalse(log.isEnabled)
        let session = try summary(log.fileURL)
        XCTAssertEqual(session["mouseEvents"] as? Int, 10)
        XCTAssertNotNil(session["startedAt"])
        XCTAssertNotNil(session["endedAt"])
        XCTAssertEqual(Set(session.keys), Self.summaryKeys)

        XCTAssertTrue(engine.beginDiagnostics())
        first.record { $0.mouseEvents += 100 }
        XCTAssertEqual(try summary(engine.finishDiagnostics())["mouseEvents"] as? Int, 0)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), ["last-session.json"])
        try log.clear()
        XCTAssertFalse(exists(folder))
    }

    func testClearStopsRecordingAndPreservesUnrelatedFiles() throws {
        let log = DiagnosticLog(folder: folder)
        let engine = CursorEngine(diagnostics: log)
        XCTAssertTrue(engine.beginDiagnostics())
        try engine.finishDiagnostics()
        let empty = folder.appendingPathComponent("last-session.json.sb-7548907d-kR6yCf")
        let nonempty = folder.appendingPathComponent("last-session.json.sb-7548907d-PE4Xjn")
        let other = folder.appendingPathComponent("last-session.json.bak")
        let dev = root.appendingPathComponent("ScreenBridge Dev/last-session.json")
        try fm.createDirectory(at: dev.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: empty)
        for file in [nonempty, other, dev] { try Data([42]).write(to: file) }

        XCTAssertTrue(engine.beginDiagnostics())
        let retiring = try XCTUnwrap(log.current)
        try log.clear()
        retiring.record { $0.mouseEvents += 1 }
        engine.stop()
        XCTAssertFalse(log.isEnabled)
        XCTAssertThrowsError(try engine.finishDiagnostics())
        XCTAssertFalse(exists(log.fileURL))
        XCTAssertFalse(exists(empty))
        for file in [nonempty, other, dev] { XCTAssertEqual(try Data(contentsOf: file), Data([42])) }
    }

    func testSaveFailureKeepsRecordingAndDoesNotFollowLinks() throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = DiagnosticLog(folder: folder)
        let other = root.appendingPathComponent("unrelated")
        try Data([99]).write(to: other)
        try fm.createSymbolicLink(at: log.fileURL, withDestinationURL: other)
        let recording = try XCTUnwrap(log.begin())
        recording.record { $0.corrections += 1 }
        XCTAssertThrowsError(try log.finish())
        XCTAssertTrue(log.isEnabled)
        XCTAssertEqual(try Data(contentsOf: other), Data([99]))
        try fm.removeItem(at: log.fileURL)
        XCTAssertEqual(try summary(log.finish())["corrections"] as? Int, 1)
        try log.clear()

        let unrelatedFolder = root.appendingPathComponent("other")
        try fm.createDirectory(at: unrelatedFolder, withIntermediateDirectories: false)
        let outside = unrelatedFolder.appendingPathComponent("last-session.json")
        try Data([11]).write(to: outside)
        try fm.createSymbolicLink(at: folder, withDestinationURL: unrelatedFolder)
        XCTAssertNotNil(log.begin())
        XCTAssertThrowsError(try log.finish())
        XCTAssertThrowsError(try log.clear())
        XCTAssertFalse(log.isEnabled)
        XCTAssertEqual(try Data(contentsOf: outside), Data([11]))
    }
}
