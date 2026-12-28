import XCTest
import BridgeCore
@testable import ScreenBridge

/// Never writes to Quartz or uses the application's preferences.
private final class Desk: DisplayArranger {
    var displays = [
        Display(id: "main", number: 0, name: "Main", bounds: CGRect(x: 0, y: 0, width: 2000, height: 1100),
                size: PhysicalSize(width: 595, height: 335)),
        Display(id: "right", number: 0, name: "Right", bounds: CGRect(x: 2000, y: -357, width: 1080, height: 1920),
                size: PhysicalSize(width: 320, height: 570))
    ]
    func updateRight(y: CGFloat = -357, height: Double = 570) {
        let right = displays[1]
        var bounds = right.bounds
        bounds.origin.y = y
        displays[1] = Display(id: right.id, number: right.number, name: right.name, bounds: bounds,
                              size: PhysicalSize(width: right.size.width, height: height))
    }

    var writes = 0
    var acceptWrites = false
    func read() -> [ArrangedDisplay] {
        displays.map { ArrangedDisplay(id: $0.id, bounds: $0.bounds, main: $0.id == "main", mode: "test") }
    }
    func write(_ origins: [String: CGPoint]) -> Bool {
        writes += 1
        guard acceptWrites else { return false }
        for i in displays.indices {
            let d = displays[i]
            guard let origin = origins[d.id] else { continue }
            displays[i] = Display(id: d.id, number: d.number, name: d.name,
                                  bounds: CGRect(origin: origin, size: d.bounds.size), size: d.size)
        }
        return true
    }
}

final class ArrangementModelTests: XCTestCase {
    private let desk = Desk()
    private let settings = AppPreferences()
    private let log = DiagnosticLog(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

    private func model(rehearsal: Bool = false) -> Model {
        Model(arranger: desk, rehearsal: rehearsal, defaults: settings, diagnostics: log,
              readDisplays: { [desk] in desk.displays })
    }

    @MainActor func testDebugAndClearOnlyAffectThisSession() async throws {
        let app = model()
        let updates = UpdateChecker(defaults: settings, version: "0.5.0")
        defer { try? FileManager.default.removeItem(at: log.fileURL.deletingLastPathComponent()) }
        app.trusted = false
        settings.set(true, forKey: "showMenuBarIcon")
        app.settingsOpened()
        XCTAssertFalse(app.recordingDiagnostics)
        XCTAssertTrue(app.startDiagnostics())
        XCTAssertFalse(app.startDiagnostics())
        app.settingsClosed()
        XCTAssertTrue(app.recordingDiagnostics)
        XCTAssertFalse(app.enabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.diagnosticURL.path))
        app.trusted = true
        let saved = try app.saveDiagnostics()
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        let summary = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: saved)) as? [String: Any])
        let initial = try XCTUnwrap(summary["initialState"] as? [String: Any])
        let final = try XCTUnwrap(summary["finalState"] as? [String: Any])
        XCTAssertEqual(Set(initial.keys), ["accessibilityGranted", "tracking", "waitingForDisplays", "displayCount",
                                          "linkCount", "positionCorrection", "crossBeyond"])
        XCTAssertEqual(Set(initial.keys), Set(final.keys))
        XCTAssertEqual(initial["displayCount"] as? Int, 2)
        XCTAssertEqual(initial["accessibilityGranted"] as? Bool, false)
        XCTAssertEqual(final["accessibilityGranted"] as? Bool, true)
        XCTAssertFalse(app.recordingDiagnostics)
        XCTAssertTrue(app.startDiagnostics())
        try app.clearLocalDataForExit(updates: updates)
        XCTAssertFalse(app.recordingDiagnostics)
        XCTAssertFalse(app.startDiagnostics())
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        app.settingsClosed()
        app.saveAndApply()
        await Task.yield()
        XCTAssertTrue(settings.cleared)
        XCTAssertNil(settings.object(forKey: "showMenuBarIcon"))
        XCTAssertNil(settings.object(forKey: "configuration"))
        XCTAssertEqual(desk.writes, 0)
    }

    @MainActor func testFailedSaveCanRetryAndFailedCleanupPreservesSettings() async throws {
        let app = model()
        let updates = UpdateChecker(defaults: settings, version: "0.5.0")
        let folder = app.diagnosticURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A directory at the log path is not a log file. Never overwrite or delete it.
        try FileManager.default.createDirectory(at: app.diagnosticURL, withIntermediateDirectories: true)
        settings.set(true, forKey: "showMenuBarIcon")
        XCTAssertTrue(app.startDiagnostics())
        XCTAssertThrowsError(try app.saveDiagnostics())
        XCTAssertTrue(app.recordingDiagnostics)
        XCTAssertThrowsError(try app.clearLocalDataForExit(updates: updates))
        XCTAssertFalse(app.recordingDiagnostics)
        XCTAssertFalse(settings.cleared)
        XCTAssertTrue(settings.bool(forKey: "showMenuBarIcon"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.diagnosticURL.path))
        XCTAssertTrue(app.startDiagnostics())
        XCTAssertThrowsError(try app.saveDiagnostics())
        try FileManager.default.removeItem(at: app.diagnosticURL)
        XCTAssertEqual(try app.saveDiagnostics(), app.diagnosticURL)
        XCTAssertFalse(app.recordingDiagnostics)
        XCTAssertEqual(desk.writes, 0)
    }

    @MainActor func testCannotClearFilesWhileInstallingOrWaitingForQuit() async throws {
        let app = model()
        let installer = FakeInstaller()
        let updates = UpdateChecker(defaults: settings, version: "0.6.0", installer: installer,
                                    fetch: { ReleaseVersion("0.6.1")! })
        await updates.checkNow()?.value
        XCTAssertTrue(app.startDiagnostics())
        updates.reviewUpdate()
        XCTAssertThrowsError(try app.clearLocalDataForExit(updates: updates))
        installer.complete?(.staged)
        XCTAssertThrowsError(try app.clearLocalDataForExit(updates: updates))
        XCTAssertTrue(app.recordingDiagnostics)
        XCTAssertFalse(settings.cleared)
        XCTAssertEqual(desk.writes, 0)
    }

    @MainActor func testCleanupRefusedDuringRehearsalAndPendingDisplayWrite() async throws {
        let updates = UpdateChecker(defaults: settings, version: "0.5.0")
        let rehearsal = model(rehearsal: true)
        XCTAssertFalse(rehearsal.startDiagnostics())
        XCTAssertThrowsError(try rehearsal.clearLocalDataForExit(updates: updates))
        desk.acceptWrites = true
        let app = model()
        app.step(try XCTUnwrap(app.drags["right"]).get(), by: 1)
        XCTAssertTrue(app.commitPendingStep())
        XCTAssertTrue(app.arranging)
        XCTAssertThrowsError(try app.clearLocalDataForExit(updates: updates))
        XCTAssertFalse(settings.cleared)
        settle(app)
        XCTAssertTrue(app.canClearLocalData)
    }

    func testAccessRecoveryOnlyWhenRequestedAndUntrusted() {
        let app = model()
        app.trusted = false
        XCTAssertFalse(app.needsAccessRecovery)
        settings.set(true, forKey: "resumeOnLaunch")
        XCTAssertTrue(app.needsAccessRecovery)
        app.trusted = true
        XCTAssertFalse(app.needsAccessRecovery)
        app.trusted = false
        settings.set(false, forKey: "resumeOnLaunch")
        XCTAssertFalse(app.needsAccessRecovery)
        XCTAssertEqual(desk.writes, 0)
    }

    func testEnableRequestsAccessThenResumesAfterGrant() {
        // An empty desk lets us observe automatic resume without installing a real event tap.
        desk.displays = []
        let app = model()
        app.trusted = false
        var requests = 0
        app.toggle { requests += 1; return false }
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(settings.bool(forKey: "resumeOnLaunch"))
        XCTAssertFalse(app.enabled)
        XCTAssertFalse(app.waitingForDisplays)
        XCTAssertEqual(app.status, tr("status.access"))
        app.refreshAccess(false)
        XCTAssertFalse(app.enabled)
        XCTAssertEqual(requests, 1)

        app.refreshAccess(true)
        XCTAssertTrue(app.trusted)
        XCTAssertTrue(app.waitingForDisplays)
        XCTAssertFalse(app.needsAccessRecovery)
        app.toggle { XCTFail("Pausing must not request permission"); return false }
        XCTAssertFalse(settings.bool(forKey: "resumeOnLaunch"))
        app.refreshAccess(false)
        app.refreshAccess(true)
        XCTAssertFalse(app.waitingForDisplays)
        XCTAssertFalse(app.enabled)
        XCTAssertEqual(desk.writes, 0)
    }

    private func settle(_ model: Model, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(2)
        while model.arranging, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(model.arranging, "transaction did not settle", line: line)
    }

    private func move(_ model: Model, by delta: Double) throws {
        let drag = try XCTUnwrap(model.drags["right"]).get()
        model.apply(model.router.plan(drag, to: model.position(of: drag) + delta))
        settle(model)
    }

    func testCancelDuringWriteDiscardsQueuedClicks() throws {
        desk.acceptWrites = true
        let m = model()
        let drag = try XCTUnwrap(m.drags["right"]).get()
        m.step(drag, by: 1)
        XCTAssertTrue(m.commitPendingStep())
        let accepted = desk.read()
        m.step(drag, by: 12)
        m.cancelArrangement()
        settle(m)
        RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        settle(m)
        XCTAssertEqual(desk.writes, 1, "canceled follow-up must not be sent to macOS")
        XCTAssertEqual(accepted, desk.read())
    }

    func testSwitchingTabsCancelsStepWithoutClearingHistory() throws {
        desk.acceptWrites = true
        let m = model()
        m.settingsOpened()
        m.crossingVisible = true
        let start = desk.read()
        try move(m, by: 10)
        m.step(try XCTUnwrap(m.drags["right"]).get(), by: 1)
        m.crossingVisible = false
        XCTAssertNil(m.candidate)
        XCTAssertFalse(m.canShowGuides)
        XCTAssertFalse(m.commitPendingStep())
        m.crossingVisible = true
        XCTAssertTrue(m.canUndoArrangement)
        m.undoArrangement()
        settle(m)
        XCTAssertEqual(desk.read(), start)
        XCTAssertEqual(desk.writes, 2)
    }

    func testStepThenTypeOtherDisplay() throws {
        desk.acceptWrites = true
        desk.displays.append(Display(id: "left", number: 0, name: "Left",
            bounds: CGRect(x: -1512, y: 446, width: 1512, height: 982), size: PhysicalSize(width: 301, height: 196)))
        let m = model()
        let right = try XCTUnwrap(m.drags["right"]).get()
        let left = try XCTUnwrap(m.drags["left"]).get()
        m.step(right, by: 1)
        XCTAssertFalse(m.arranging)
        m.apply(m.router.plan(left, to: left.position(centerOffset: 55)))
        settle(m)
        let current = try XCTUnwrap(m.drags["left"]).get()
        XCTAssertEqual(current.centerOffset(at: m.position(of: current)), 55, accuracy: 0.05)
        XCTAssertEqual(desk.writes, 2)
    }

    func testExternalValidRearrangementDuringWrite() throws {
        desk.acceptWrites = true
        let m = model()
        let right = try XCTUnwrap(m.drags["right"]).get()
        m.step(right, by: 1)
        XCTAssertTrue(m.commitPendingStep())
        let d = desk.displays[1]
        desk.displays[1] = Display(id: d.id, number: d.number, name: d.name,
            bounds: CGRect(x: 0, y: 1100, width: d.bounds.width, height: d.bounds.height), size: d.size)
        m.reloadDisplays()
        settle(m)
        XCTAssertEqual(desk.writes, 1, "valid external change from right to below should not be overwritten")
        XCTAssertEqual(desk.displays[1].bounds.origin, CGPoint(x: 0, y: 1100))
    }

    func testOffsetAndResetInLoopAreUndoable() throws {
        let frames = [CGRect(x: 0, y: 0, width: 2000, height: 1100), CGRect(x: 2000, y: 0, width: 2000, height: 1100),
                      CGRect(x: 0, y: 1100, width: 2000, height: 1100), CGRect(x: 2000, y: 1100, width: 2000, height: 1100)]
        desk.displays = frames.enumerated().map { i, frame in
            Display(id: i == 0 ? "main" : String(i), number: 0, name: String(i), bounds: frame,
                    size: PhysicalSize(width: 595, height: 335))
        }
        let m = model()
        m.settingsOpened()
        let id = try XCTUnwrap(m.links.first).id
        XCTAssertTrue(m.setOffset(7, link: id))
        XCTAssertTrue(m.canUndoArrangement)
        XCTAssertTrue(m.canRestoreOpeningArrangement)
        m.resetPair(id)
        XCTAssertNil(m.config.pairs[id])
        XCTAssertFalse(m.canRestoreOpeningArrangement)
        m.undoArrangement()
        XCTAssertEqual(m.config.pairs[id]?.offset, 7)
        m.restoreOpeningArrangement()
        XCTAssertNil(m.config.pairs[id])
        XCTAssertEqual(desk.writes, 0)
    }

    func testRestoreSheetHoldsPendingStepUntilDecision() throws {
        desk.acceptWrites = true
        let m = model()
        let start = desk.read()
        try move(m, by: 12)
        let drag = try XCTUnwrap(m.drags["right"]).get()
        m.step(drag, by: 1)
        m.beginRestoreConfirmation()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(desk.writes, 1)
        XCTAssertFalse(m.arranging)
        m.restoreOpeningArrangement()
        m.endRestoreConfirmation()
        settle(m)
        XCTAssertEqual(desk.read(), start)
        XCTAssertEqual(desk.writes, 2)
        XCTAssertFalse(m.canRestoreOpeningArrangement)
    }

    func testDismissingRestoreSheetKeepsEditedValue() throws {
        desk.acceptWrites = true
        let m = model()
        try move(m, by: 10)
        let drag = try XCTUnwrap(m.drags["right"]).get()
        m.step(drag, by: 1)
        m.beginRestoreConfirmation()
        m.endRestoreConfirmation()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        settle(m)
        XCTAssertEqual(desk.writes, 2)
        XCTAssertTrue(m.canRestoreOpeningArrangement)
    }

    func testClosedSettingsHideGuidesEvenWithWriteInFlight() throws {
        desk.acceptWrites = true
        let m = model()
        m.settingsOpened()
        m.crossingVisible = true
        XCTAssertTrue(m.canShowGuides)
        m.step(try XCTUnwrap(m.drags["right"]).get(), by: 1)
        m.settingsClosed()
        XCTAssertTrue(m.arranging)
        XCTAssertFalse(m.canShowGuides)
        settle(m)
        XCTAssertFalse(m.canShowGuides)
    }

    func testRehearsalNeverWritesToLivePreferences() throws {
        let original = try JSONEncoder().encode(BridgeConfiguration())
        settings.set(original, forKey: "configuration")
        let m = model(rehearsal: true)
        m.config.correctCursor.toggle()
        m.showMenuBarIcon = false
        m.saveAndApply()
        XCTAssertEqual(settings.data(forKey: "configuration"), original)
        XCTAssertNil(settings.object(forKey: "showMenuBarIcon"))
        XCTAssertEqual(desk.writes, 0)
    }

    func testUndoStepsWithinWindowAndRefusal() throws {
        let model = model()
        desk.acceptWrites = true
        model.settingsOpened()
        let start = desk.read()
        try move(model, by: 12)
        let first = desk.read(), pairs = model.config.pairs
        XCTAssertNotEqual(first, start)
        try move(model, by: 16)
        XCTAssertNotEqual(first, desk.read())
        desk.acceptWrites = false
        model.undoArrangement()
        XCTAssertTrue(model.canUndoArrangement)
        desk.acceptWrites = true
        model.undoArrangement()
        settle(model)
        XCTAssertEqual(desk.read(), first)
        XCTAssertEqual(model.config.pairs, pairs)
        XCTAssertTrue(model.canUndoArrangement)
        model.undoArrangement()
        settle(model)
        XCTAssertEqual(desk.read(), start)
        XCTAssertFalse(model.canUndoArrangement)
        XCTAssertFalse(model.canRestoreOpeningArrangement)
    }

    func testRestoreReturnsToThisOpeningAndCanBeUndone() throws {
        desk.acceptWrites = true
        let current = model()
        current.settingsOpened()
        try move(current, by: 15)
        let accepted = desk.read(), acceptedPairs = current.config.pairs
        XCTAssertTrue(current.canRestoreOpeningArrangement)
        current.settingsClosed()
        XCTAssertFalse(current.canUndoArrangement)
        XCTAssertFalse(current.canRestoreOpeningArrangement)

        current.settingsOpened()
        XCTAssertFalse(current.canUndoArrangement)
        XCTAssertFalse(current.canRestoreOpeningArrangement)
        XCTAssertFalse(model().canRestoreOpeningArrangement)
        try move(current, by: 6)
        try move(current, by: 10)
        let latest = desk.read(), latestPairs = current.config.pairs
        current.restoreOpeningArrangement()
        settle(current)
        XCTAssertEqual(desk.read(), accepted)
        XCTAssertEqual(current.config.pairs, acceptedPairs)
        XCTAssertFalse(current.canRestoreOpeningArrangement)
        XCTAssertTrue(current.canUndoArrangement)
        current.undoArrangement()
        settle(current)
        XCTAssertEqual(desk.read(), latest)
        XCTAssertEqual(current.config.pairs, latestPairs)
        XCTAssertTrue(current.canRestoreOpeningArrangement)
        XCTAssertTrue(current.canUndoArrangement)
    }

    func testCloseCommitsPendingStepWithoutCarryingHistoryIntoReopenedWindow() throws {
        desk.acceptWrites = true
        let current = model()
        current.settingsOpened()
        let start = desk.read()
        let drag = try XCTUnwrap(current.drags["right"]).get()
        current.step(drag, by: 1)
        current.settingsClosed()
        XCTAssertTrue(current.arranging)
        current.settingsOpened()
        settle(current)
        XCTAssertNotEqual(desk.read(), start)
        XCTAssertEqual(desk.writes, 1)
        XCTAssertFalse(current.canUndoArrangement)
        XCTAssertFalse(current.canRestoreOpeningArrangement)
    }

    func testOldSavedOriginalIsIgnoredOnOpen() throws {
        let original = ArrangementSnapshot(displays: desk.read(), calibrations: Calibrations(links: [], pairs: [:]))
        desk.updateRight(y: -250)
        let data = try JSONEncoder().encode([ArrangementSet.signature(desk.read()): original])
        settings.set(data, forKey: "arrangement.original")
        let current = model()
        current.settingsOpened()
        XCTAssertFalse(current.canUndoArrangement)
        XCTAssertFalse(current.canRestoreOpeningArrangement)
        current.restoreOpeningArrangement()
        XCTAssertEqual(desk.writes, 0)
    }

    func testUndoCancelsUncommittedStepsBeforeRevertingAnOffset() throws {
        let model = model()
        try move(model, by: 0.01)
        let fine = model.config.pairs
        XCTAssertFalse(fine.isEmpty)
        let drag = try XCTUnwrap(model.drags["right"]).get()
        model.step(drag, by: 1)
        model.step(drag, by: 1)
        model.undoArrangement()
        XCTAssertFalse(model.commitPendingStep())
        XCTAssertEqual(model.config.pairs, fine)
        XCTAssertTrue(model.canUndoArrangement)
        model.undoArrangement()
        XCTAssertTrue(model.config.pairs.isEmpty)
        XCTAssertFalse(model.canUndoArrangement)
        XCTAssertEqual(desk.writes, 0)
    }

    func testExternalRearrangementInvalidatesAllSteps() throws {
        let model = model()
        try move(model, by: 0.01)
        try move(model, by: 0.02)
        XCTAssertTrue(model.canUndoArrangement)
        desk.updateRight(y: -250)
        model.reloadDisplays()
        XCTAssertFalse(model.canRestoreOpeningArrangement)
        XCTAssertFalse(model.canUndoArrangement)
        model.undoArrangement()
        XCTAssertEqual(desk.writes, 0)
    }

    func testOffsetCalibrationStartsClosedAndCorrectionRespectsSavedChoice() {
        // Use the actual pixel aspect ratio for a trustworthy size reading.
        let main = desk.displays[0]
        desk.displays[0] = Display(id: main.id, number: main.number, name: main.name, bounds: main.bounds,
                                   size: PhysicalSize(width: 600, height: 330))
        let current = model()
        XCTAssertTrue(current.displays.allSatisfy(\.sizeTrusted))
        XCTAssertTrue(current.config.correctCursor)
        XCTAssertFalse(current.showsOffsetCalibration)
        current.showsOffsetCalibration = true
        current.config.correctCursor = false
        current.saveAndApply()
        let reopened = model()
        XCTAssertFalse(reopened.showsOffsetCalibration)
        XCTAssertFalse(reopened.config.correctCursor)
        XCTAssertEqual(desk.writes, 0)
    }

    func testClosingOtherPanesDoesNotConsumeTheIntroduction() {
        let current = model()
        current.settingsOpened()
        current.settingsClosed()
        current.settingsOpened()
        current.crossingVisible = true
        XCTAssertTrue(current.needsArrangementHint)
        current.crossingVisible = false
        current.crossingVisible = true
        XCTAssertTrue(current.needsArrangementHint)
        current.crossingVisible = false
        current.settingsClosed()
        XCTAssertFalse(model().needsArrangementHint)
        XCTAssertEqual(desk.writes, 0)
    }

    func testClosingSettingsOnlyRetiresHintsShownOnTheDisplaysPane() {
        let current = model()
        current.settingsOpened()
        current.crossingVisible = true
        XCTAssertTrue(current.needsArrangementHint)
        current.crossingVisible = false
        desk.displays.append(Display(id: "left", number: 0, name: "Left",
                                     bounds: CGRect(x: -1512, y: 446, width: 1512, height: 982),
                                     size: PhysicalSize(width: 301, height: 196)))
        current.reloadDisplays()
        current.settingsClosed()
        current.settingsOpened()
        current.crossingVisible = true
        XCTAssertTrue(current.needsArrangementHint)
        desk.displays.removeLast()
        current.reloadDisplays()
        XCTAssertFalse(current.needsArrangementHint)
        XCTAssertEqual(desk.writes, 0)
    }

    func testLateDisplaySizeCancelsPendingStep() throws {
        let model = model()
        let drag = try XCTUnwrap(model.drags["right"]).get()
        model.step(drag, by: 1)
        XCTAssertNotNil(model.candidate)
        desk.updateRight(height: 597)
        model.reloadDisplays()
        XCTAssertNil(model.candidate)
        XCTAssertFalse(model.commitPendingStep())
        XCTAssertEqual(desk.writes, 0)
        XCTAssertNil(model.config.pairs[drag.link])
    }

    func testManualSizeEditBeforeNextRunLoopCannotCommitOldPlan() throws {
        let model = model()
        let drag = try XCTUnwrap(model.drags["right"]).get()
        model.step(drag, by: 1)
        let plan = try XCTUnwrap(model.candidate)
        model.config.sizes["right"] = PhysicalSize(width: 336, height: 597)
        model.apply(plan)
        XCTAssertEqual(desk.writes, 0)
        XCTAssertNil(model.candidate)
        model.saveAndApply()
        model.apply(plan)
        XCTAssertEqual(desk.writes, 0)
    }

    func testBurstPreviewsEveryClickButWritesAndUndoesOnce() throws {
        desk.acceptWrites = true
        let current = model()
        let start = desk.read()
        let drag = try XCTUnwrap(current.drags["right"]).get()
        let position = current.position(of: drag)
        for _ in 0..<10 { current.step(drag, by: 1) }
        XCTAssertEqual(current.position(of: drag), position + 10, accuracy: 0.001)
        XCTAssertEqual(desk.writes, 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        settle(current)
        XCTAssertEqual(desk.writes, 1)
        current.undoArrangement()
        settle(current)
        XCTAssertEqual(desk.read(), start)
        XCTAssertFalse(current.canUndoArrangement)
    }

    func testClicksDuringWriteAreNotLostOrWrittenConcurrently() throws {
        desk.acceptWrites = true
        let current = model()
        let drag = try XCTUnwrap(current.drags["right"]).get()
        let position = current.position(of: drag)
        current.step(drag, by: 1)
        XCTAssertTrue(current.commitPendingStep())
        XCTAssertTrue(current.arranging)
        for delta in [1.0, 1.0, -1.0, 1.0] { current.step(drag, by: delta) }
        XCTAssertEqual(current.position(of: drag), position + 3, accuracy: 0.001)
        XCTAssertEqual(desk.writes, 1)
        settle(current)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        settle(current)
        let fresh = try XCTUnwrap(current.drags["right"]).get()
        XCTAssertEqual(current.position(of: fresh), position + 3, accuracy: 0.001)
        XCTAssertEqual(desk.writes, 2)
    }

    func testCloseDuringWriteAcceptsQueuedClicksWithoutNewHistory() throws {
        desk.acceptWrites = true
        let current = model()
        let drag = try XCTUnwrap(current.drags["right"]).get()
        let position = current.position(of: drag)
        current.step(drag, by: 1)
        XCTAssertTrue(current.commitPendingStep())
        current.step(drag, by: 1)
        current.settingsClosed()
        current.settingsOpened()
        settle(current)
        let fresh = try XCTUnwrap(current.drags["right"]).get()
        XCTAssertEqual(current.position(of: fresh), position + 2, accuracy: 0.001)
        XCTAssertEqual(desk.writes, 2)
        XCTAssertFalse(current.canUndoArrangement)
        XCTAssertFalse(current.canRestoreOpeningArrangement)
    }

    func testSizeChangeDuringWriteDropsQueuedClicks() throws {
        desk.acceptWrites = true
        let current = model()
        let drag = try XCTUnwrap(current.drags["right"]).get()
        current.step(drag, by: 1)
        XCTAssertTrue(current.commitPendingStep())
        current.step(drag, by: 2)
        desk.updateRight(y: desk.displays[1].bounds.minY, height: 597)
        settle(current)
        XCTAssertFalse(current.commitPendingStep())
        XCTAssertNil(current.candidate)
        XCTAssertEqual(desk.writes, 1)
    }

    func testSwitchingSteppersKeepsFirstClickOnSecondScreen() throws {
        desk.acceptWrites = true
        desk.displays.append(Display(id: "left", number: 0, name: "Left",
                                     bounds: CGRect(x: -1512, y: 446, width: 1512, height: 982),
                                     size: PhysicalSize(width: 301, height: 196)))
        let current = model()
        let right = try XCTUnwrap(current.drags["right"]).get()
        let left = try XCTUnwrap(current.drags["left"]).get()
        let position = current.position(of: left)
        current.step(right, by: 1)
        current.step(left, by: -1)
        XCTAssertEqual(current.position(of: left), position - 1, accuracy: 0.001)
        let preview = try XCTUnwrap(current.previewRouter)
        XCTAssertEqual(preview.position(of: left), current.position(of: left), accuracy: 0.001)
        XCTAssertEqual(preview.position(of: right), current.position(of: right), accuracy: 0.001)
        XCTAssertEqual(desk.writes, 1)
        settle(current)
        current.commitPendingStep()
        settle(current)
        let fresh = try XCTUnwrap(current.drags["left"]).get()
        XCTAssertEqual(current.position(of: fresh), position - 1, accuracy: 0.001)
        XCTAssertEqual(desk.writes, 2)
    }

    func testUnchangedRefreshPreservesPendingStep() throws {
        let model = model()
        let drag = try XCTUnwrap(model.drags["right"]).get()
        model.step(drag, by: 1)
        model.reloadDisplays()
        XCTAssertTrue(model.commitPendingStep())
        XCTAssertEqual(desk.writes, 1)
    }

    func testRecoveredFirstMoveSuppressesHintWithoutRewritingDisplays() throws {
        let before = desk.read()
        desk.updateRight(y: -347)
        let journal = ArrangementJournal(baseline: before, planned: ["right": desk.displays[1].bounds.origin],
                                         seam: .init(link: "h:main:right", origin: -117))
        settings.set(try JSONEncoder().encode(journal), forKey: "arrangement.journal")
        let recovered = model()
        XCTAssertNotNil(recovered.config.pairs["h:main:right"])
        XCTAssertFalse(recovered.needsArrangementHint)
        XCTAssertFalse(model().needsArrangementHint)
        XCTAssertNil(settings.object(forKey: "arrangement.journal"))
        XCTAssertEqual(desk.writes, 0)
    }

    func testUnappliedJournalStillOffersArrangement() throws {
        let journal = ArrangementJournal(baseline: desk.read(), planned: ["right": CGPoint(x: 2000, y: -347)],
                                         seam: .init(link: "h:main:right", origin: -117))
        settings.set(try JSONEncoder().encode(journal), forKey: "arrangement.journal")
        let recovered = model()
        XCTAssertTrue(recovered.needsArrangementHint)
        XCTAssertNil(recovered.config.pairs["h:main:right"])
        XCTAssertNil(settings.object(forKey: "arrangement.journal"))
        XCTAssertEqual(desk.writes, 0)
    }

    func testInvalidSizeRequiresCorrectionBeforeArranging() throws {
        desk.updateRight(height: 4000)
        let model = model()
        XCTAssertEqual(model.drags["right"], .failure(.invalidSize))
        model.setDiagonal(27, display: desk.displays[1])
        model.saveAndApply()
        let drag = try XCTUnwrap(model.drags["right"]).get()
        model.step(drag, by: 1)
        XCTAssertNotNil(model.candidate)
        model.config.sizes.removeValue(forKey: "right")
        model.saveAndApply()
        XCTAssertNil(model.candidate)
        XCTAssertEqual(model.drags["right"], .failure(.invalidSize))
        XCTAssertEqual(desk.writes, 0)
    }

    func testOverLimitEntryAtBoundaryDoesNotWrite() throws {
        desk.updateRight(y: 1092)
        let model = model()
        let drag = try XCTUnwrap(model.drags["right"]).get()
        let plan = model.router.plan(drag, to: drag.position(centerOffset: 9999))
        XCTAssertTrue(plan.clamped && plan.changesNothing && plan.shortEdge)
        XCTAssertEqual(plan.position, model.position(of: drag))
        model.apply(plan)
        XCTAssertEqual(desk.writes, 0)
        XCTAssertNil(model.config.pairs[drag.link])
    }

    func testSynchronousRefusalDiscardsAlreadyQueuedCorners() {
        let engine = CursorEngine()
        let before = engine.cornerEpoch
        XCTAssertTrue(engine.acceptsCorner(from: before))
        XCTAssertTrue(engine.setPassthrough(true))
        XCTAssertFalse(engine.acceptsCorner(from: engine.cornerEpoch))
        XCTAssertTrue(engine.setPassthrough(false))
        XCTAssertFalse(engine.acceptsCorner(from: before))
        XCTAssertTrue(engine.acceptsCorner(from: engine.cornerEpoch))
    }

    func testPositionEntryCommitsOnlyTheFinalValueOnce() throws {
        let model = model()
        let drag = try XCTUnwrap(model.drags["right"]).get()
        let center = drag.centerOffset(at: model.position(of: drag))
        var draft = PositionDraft()
        for prefix in ["1", "12", "120"] { draft.text = prefix }
        let typed = try XCTUnwrap(draft.finish(center: center, locale: Locale(identifier: "en_US")))
        XCTAssertEqual(typed, 120)
        model.apply(model.router.plan(drag, to: drag.position(centerOffset: typed)))
        XCTAssertEqual(desk.writes, 1)
        XCTAssertNil(draft.finish(center: center, locale: .current))
        XCTAssertNil(draft.text)
    }

    func testExplicitZeroAndAdjacentDisplayedTenthsAreAccepted() {
        let locale = Locale(identifier: "en_US")
        for center in [0.06, -0.06, 0.074, -0.074] {
            var draft = PositionDraft(text: "0")
            XCTAssertEqual(draft.finish(center: center, locale: locale), 0)
        }
        var draft = PositionDraft(text: "10.1")
        XCTAssertEqual(draft.finish(center: 10.04, locale: locale), 10.1)
        draft.text = "10"
        XCTAssertEqual(draft.finish(center: 10.06, locale: locale), 10)
    }

    func testPositionEntryHandlesDecimalsAndDiscardsInvalidOrUnchangedInput() {
        let locale = Locale(identifier: "de_DE")
        var draft = PositionDraft(text: " -12,5 ")
        XCTAssertEqual(draft.finish(center: 0, locale: locale), -12.5)
        for input in ["", "-", "12mm", "0xFF", "nan", "1.2.3", "12,3"] {
            draft.text = input
            XCTAssertNil(draft.finish(center: 12.32, locale: locale))
            XCTAssertNil(draft.text)
        }
    }
}
