import AppKit
import BridgeCore
import XCTest
@testable import ScreenBridge

final class DiagnosticExportTests: XCTestCase {
    private final class Desk: DisplayArranger {
        func read() -> [ArrangedDisplay] { [] }
        func write(_ origins: [String: CGPoint]) -> Bool {
            XCTFail("Unexpected display change")
            return false
        }
    }

    private let files = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: URL { root.appendingPathComponent("logs") }

    override func tearDown() {
        try? files.removeItem(at: root)
        super.tearDown()
    }

    @MainActor func testIsolatedDisplayRecoveryUsesSimulatedAccess() async throws {
        var displays: [Display] = []
        let app = Model(arranger: Desk(), rehearsal: false, defaults: AppPreferences(),
                        diagnostics: DiagnosticLog(folder: folder), observeSystem: false,
                        readDisplays: { displays })
        app.toggle { true }
        XCTAssertTrue(app.waitingForDisplays)
        displays = [Display(id: "sample", number: 0, name: "test",
                            bounds: CGRect(x: 0, y: 0, width: 1200, height: 900),
                            size: PhysicalSize(width: 400, height: 300))]
        app.reloadDisplays()
        XCTAssertTrue(app.trusted)
        XCTAssertFalse(app.enabled || app.waitingForDisplays)
        XCTAssertNotEqual(app.status, tr("status.revoked"))
        app.enabled = true
        app.saveAndApply()
        XCTAssertTrue(app.enabled)
        app.refreshAccess(false)
        XCTAssertFalse(app.enabled || app.trusted)
        app.toggle()
        XCTAssertFalse(app.enabled || app.trusted)
    }

    @MainActor func testSharedDiagnosticExport() async throws {
        let cases = try DiagnosticCases.load(Bundle.module.url(forResource: "apple-cases.v2", withExtension: "json"))
        let displays = cases.diagnosticExport.enumerated().map { i, row in
            Display(id: "id-\(row.input)", number: 0, name: row.input,
                    bounds: CGRect(x: i * 1600, y: 0, width: 1600, height: 900),
                    size: PhysicalSize(width: 400, height: 225))
        }
        let log = DiagnosticLog(folder: folder)
        let app = Model(arranger: Desk(), rehearsal: false, defaults: AppPreferences(), diagnostics: log,
                        observeSystem: false, readDisplays: { displays })
        XCTAssertFalse(app.trusted || app.enabled || app.recordingDiagnostics)
        XCTAssertEqual(app.displays.map(\.name), cases.diagnosticExport.map(\.input))
        XCTAssertTrue(app.startDiagnostics())
        XCTAssertFalse(app.startDiagnostics())
        let recording = try XCTUnwrap(log.current)
        recording.record { $0.mouseEvents = 12 }
        app.settingsClosed()
        app.pause(message: cases.diagnosticExport.map(\.input).joined(separator: "\n"))
        XCTAssertTrue(app.recordingDiagnostics)
        XCTAssertFalse(files.fileExists(atPath: folder.path))
        app.trusted = true
        let saved = try app.saveDiagnostics()
        XCTAssertEqual(saved, log.fileURL)
        let bytes = try DiagnosticCases.privateFile(at: saved)
        let fields = try cases.check(json: bytes)
        XCTAssertEqual(Set(fields.keys), DiagnosticLogTests.summaryKeys.union(["initialState", "finalState"]))
        XCTAssertEqual(fields["failureReason"] as? String, "")
        XCTAssertEqual(fields["mouseEvents"] as? Int, 12)
        for (key, access) in [("initialState", false), ("finalState", true)] {
            let state = try XCTUnwrap(fields[key] as? [String: Any])
            XCTAssertEqual(Set(state.keys), ["accessibilityGranted", "tracking", "waitingForDisplays", "displayCount",
                                             "linkCount", "positionCorrection", "crossBeyond"])
            XCTAssertEqual(state["accessibilityGranted"] as? Bool, access)
            XCTAssertEqual(state["displayCount"] as? Int, displays.count)
            XCTAssertEqual(state["tracking"] as? Bool, false)
        }

        // A second session replaces the file atomically, even when saved by Quit.
        let old = try FileHandle(forReadingFrom: saved)
        defer { try? old.close() }
        XCTAssertTrue(app.startDiagnostics())
        recording.record { $0.mouseEvents += 99 }
        XCTAssertTrue(app.saveDiagnosticsBeforeQuit { XCTFail("Save should succeed"); return false })
        XCTAssertFalse(app.recordingDiagnostics)
        let next = try cases.check(json: DiagnosticCases.privateFile(at: saved))
        XCTAssertEqual(next["mouseEvents"] as? Int, 0)
        XCTAssertEqual(try old.readToEnd(), bytes)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["last-session.json"])
    }

    @MainActor private func activeRecording() -> Model {
        let model = Model(arranger: Desk(), rehearsal: false, defaults: AppPreferences(),
                          diagnostics: DiagnosticLog(folder: folder), observeSystem: false, readDisplays: { [] })
        model.defaults.set(true, forKey: "resumeOnLaunch")
        model.trusted = true
        model.enabled = true
        XCTAssertTrue(model.startDiagnostics())
        return model
    }

    private func redirectFolder() throws -> URL {
        let other = root.appendingPathComponent("other")
        try files.createDirectory(at: other, withIntermediateDirectories: true)
        let sentinel = other.appendingPathComponent("last-session.json")
        try Data([11]).write(to: sentinel)
        try files.createSymbolicLink(at: folder, withDestinationURL: other)
        return sentinel
    }

    @MainActor func testDelegateSavesBeforePausing() async throws {
        let cases = try DiagnosticCases.load(Bundle.module.url(forResource: "apple-cases.v2", withExtension: "json"))
        let app = activeRecording()
        let delegate = AppDelegate(model: app, confirmDiscard: { XCTFail("Unexpected alert"); return false },
                                   terminateForHandoff: { XCTFail("Unexpected handoff") })
        XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateNow)
        XCTAssertFalse(app.enabled || app.recordingDiagnostics)
        let fields = try cases.check(json: DiagnosticCases.privateFile(at: app.diagnosticURL))
        let state = try XCTUnwrap(fields["finalState"] as? [String: Any])
        XCTAssertEqual(state["tracking"] as? Bool, true)
        XCTAssertTrue(app.trusted && app.defaults.bool(forKey: "resumeOnLaunch"))
    }

    @MainActor func testDelegateCancelKeepsRunningUntilHandoff() async throws {
        let app = activeRecording()
        let sentinel = try redirectFolder()
        var alerts = 0, requests = 0
        let delegate = AppDelegate(model: app, confirmDiscard: { alerts += 1; return false },
                                   terminateForHandoff: { requests += 1; XCTAssertFalse(app.enabled) })
        XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateCancel)
        XCTAssertTrue(app.enabled && app.recordingDiagnostics)
        XCTAssertEqual(alerts, 1)
        XCTAssertEqual(requests, 0)
        delegate.yieldToRelease()
        delegate.yieldToRelease()
        XCTAssertEqual(requests, 1)
        XCTAssertFalse(app.enabled)
        XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateNow)
        XCTAssertEqual(alerts, 1)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([11]))
        XCTAssertTrue(app.trusted && app.defaults.bool(forKey: "resumeOnLaunch"))
    }

    @MainActor func testHandoffDuringDiscardConfirmation() async throws {
        let app = activeRecording()
        let sentinel = try redirectFolder()
        var requests = 0
        weak var owner: AppDelegate?
        let delegate = AppDelegate(model: app, confirmDiscard: {
            owner?.yieldToRelease()
            return false
        }, terminateForHandoff: { requests += 1; XCTAssertFalse(app.enabled) })
        owner = delegate
        XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateNow)
        XCTAssertEqual(requests, 1)
        XCTAssertFalse(app.enabled)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([11]))
        XCTAssertTrue(app.trusted && app.defaults.bool(forKey: "resumeOnLaunch"))
    }

    @MainActor func testQuitOnFailedSaveRequiresDecisionAndCanRetry() async throws {
        let cases = try DiagnosticCases.load(Bundle.module.url(forResource: "apple-cases.v2", withExtension: "json"))
        let log = DiagnosticLog(folder: folder)
        let app = Model(arranger: Desk(), rehearsal: false, defaults: AppPreferences(), diagnostics: log,
                        observeSystem: false, readDisplays: { [] })
        var decisions = 0
        app.defaults.set(true, forKey: "resumeOnLaunch")
        app.trusted = true
        XCTAssertTrue(app.saveDiagnosticsBeforeQuit { decisions += 1; return false })
        XCTAssertFalse(files.fileExists(atPath: folder.path))
        XCTAssertTrue(app.startDiagnostics())
        try XCTUnwrap(log.current).record { $0.mouseEvents = 73 }
        let sentinel = try redirectFolder()
        XCTAssertFalse(app.saveDiagnosticsBeforeQuit { decisions += 1; return false })
        XCTAssertTrue(app.recordingDiagnostics)
        XCTAssertTrue(app.trusted && app.defaults.bool(forKey: "resumeOnLaunch"))
        XCTAssertEqual(decisions, 1)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([11]))
        try files.removeItem(at: folder)
        XCTAssertTrue(app.saveDiagnosticsBeforeQuit { decisions += 1; return false })
        XCTAssertEqual(decisions, 1)
        XCTAssertFalse(app.recordingDiagnostics)
        let retried = try cases.check(json: DiagnosticCases.privateFile(at: app.diagnosticURL))
        XCTAssertEqual(retried["mouseEvents"] as? Int, 73)
        XCTAssertTrue(app.trusted && app.defaults.bool(forKey: "resumeOnLaunch"))

        // Only explicit permission to discard lets a failed save proceed to exit.
        XCTAssertTrue(app.startDiagnostics())
        try files.removeItem(at: app.diagnosticURL)
        try files.createSymbolicLink(at: app.diagnosticURL, withDestinationURL: sentinel)
        XCTAssertTrue(app.saveDiagnosticsBeforeQuit { decisions += 1; return true })
        XCTAssertEqual(decisions, 2)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([11]))
        XCTAssertTrue(app.trusted && app.defaults.bool(forKey: "resumeOnLaunch"))
    }
}
