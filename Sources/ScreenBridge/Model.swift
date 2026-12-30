import AppKit
import SwiftUI
import ApplicationServices
import BridgeCore
import Combine

/// What a write to the system arrangement is for.
enum ArrangementKind { case move, undo, restore }

final class Model: ObservableObject {
    @Published var displays: [Display] = []
    @Published var config: BridgeConfiguration
    @Published var enabled = false
    @Published var status = tr("status.paused")
    @Published var trusted: Bool
    var stateChanged: (() -> Void)?
    private let engine: CursorEngine
    private let observeSystem: Bool
    private var accessGranted: Bool { observeSystem ? AXIsProcessTrusted() : trusted }
    @Published private(set) var recordingDiagnostics = false {
        didSet { stateChanged?() }
    }
    var diagnosticURL: URL { engine.diagnostics.fileURL }
    var diagnosticRecording: DiagnosticLog.Recording? { engine.diagnostics.current }
    private let guides = AlignmentGuides()
    /// Alignment lines across all displays, from the main display.
    @Published var showGuides = false { didSet { refreshGuides() } }
    private let cornerZones = CornerZones()
    /// Keep the corner areas on screen, or show them only while a slider moves.
    @Published var showCornerZones = false { didSet { refreshCornerZones() } }
    /// Show all display sizes until the section is collapsed or the pane closes.
    @Published var sizesRequested = false
    /// Offset-only calibration for seams that cannot be dragged.
    @Published var showsOffsetCalibration = false
    @Published var editingCornerZones = false { didSet { refreshCornerZones() } }
    /// System Settings' hot corners, re-read every 2 s, to warn about double triggers.
    @Published private(set) var systemCorners: [ScreenCorner: CornerSetting]
    var cornerConflicts: [ScreenCorner: String] {
        HotCornerSupport.conflicts(screens: nodes, configuration: config, system: systemCorners)
    }
    func cornerSetting(_ corner: ScreenCorner) -> CornerSetting {
        config.corners?[corner.rawValue] ?? CornerSetting(action: 0)
    }
    func setCorner(_ corner: ScreenCorner, action: Int? = nil, modifiers: UInt64? = nil) {
        var setting = cornerSetting(corner)
        if let action { setting.action = action }
        if let modifiers { setting.modifiers = modifiers }
        var corners = config.corners ?? [:]
        corners[corner.rawValue] = setting.action == 0 ? nil : setting
        config.corners = corners
    }
    func isCovered(_ corner: ScreenCorner) -> Bool { HotCornerSupport.isCovered(corner, screens: nodes) }
    private var observer: NSObjectProtocol?
    /// Every settings change is saved and applied here, whichever view made it.
    private var configChanges: AnyCancellable?
    private var permissionTimer: Timer?
    /// Paused only because the display arrangement was temporarily unusable (sleep,
    /// wake, replug often report one display first). Resume once it recovers.
    /// Any other pause — by the user, a failure, or lost permission — clears it.
    @Published private(set) var waitingForDisplays = false
    /// Persist the requested state across launches, even during an automatic pause.
    /// Automatic pauses (failure, lost permission, unusable displays) leave it as is.
    private var wantsEnabled: Bool {
        get { defaults.bool(forKey: "resumeOnLaunch") }
        set { defaults.set(newValue, forKey: "resumeOnLaunch") }
    }
    // A saved request to run survives an update. macOS can still list an older
    // signature as allowed, but only the running app can check its own access.
    var needsAccessRecovery: Bool { !trusted && wantsEnabled }

    // MARK: Arranging displays to match the desk

    /// Reads the system's display arrangement, and changes it.
    private let arranger: DisplayArranger
    let defaults: AppPreferences
    private let readDisplays: () -> [Display]
    /// Nothing reaches the system and nothing is saved: letting go of a display only
    /// shows what would happen.
    let rehearsal: Bool
    /// The move being dragged or stepped, or settling in the system; nil otherwise.
    @Published private(set) var candidate: ArrangementPlan?
    /// While a write settles, the next edit waits for the updated geometry.
    @Published private(set) var arranging = false
    /// What the last write came to, when not what was asked for.
    @Published private(set) var arrangementNotice: String?
    /// By display id: how it can be dragged, or why not. Empty when nothing can.
    @Published private(set) var drags: [String: Result<ArrangementDrag, ArrangementRefusal>] = [:]
    @Published private(set) var arrangementAvailable = false
    /// The system reports a mirrored display.
    @Published private(set) var displaysMirrored = false
    /// Commits the candidate half a second after the last arrow key or stepper click.
    private var pendingStep: Timer?
    private static let stepDelay: TimeInterval = 0.5
    /// The current system write is immutable. Keep the next burst's displayed
    /// target, then plan it again from the actual arrangement read back from macOS.
    @Published private var queuedStep: (plan: ArrangementPlan, deadline: TimeInterval)?
    /// All that `drags` depend on. Working them out walks every point a display could
    /// move, too much for every settings change (a slider being dragged).
    private struct DragInputs: Equatable {
        var ids: [String], bounds: [CGRect], sizes: [PhysicalSize], main: String
    }
    private var dragInputs: DragInputs?
    /// The write under way, from `commit` to `finish`.
    private var settling: (journal: ArrangementJournal, kind: ArrangementKind, before: ArrangementSnapshot?)?
    private var settleTimer: Timer?

    @Published private var hasUndoStep = false
    private var hasPendingMove: Bool { pendingStep != nil && candidate?.changesNothing == false }
    var canUndoArrangement: Bool { hasUndoStep || hasPendingMove }
    @Published private(set) var canRestoreOpeningArrangement = false
    /// Keep the introduction for this visit, even if the user switches tabs.
    @Published private var hintSignature: String?
    var needsArrangementHint: Bool { hintSignature != nil }
    private var hintsSeen = Set<String>()
    private var undo = ArrangementUndo()
    /// Display sets already arranged or introduced in a previous settings session.
    private var confirmed: Set<String> = [] {
        didSet { if confirmed != oldValue { defaults.set(confirmed.sorted(), forKey: "arrangement.confirmed") } }
    }
    /// The arrangement as read, with the calibration of the seams there are now.
    private func snapshot(of system: [ArrangedDisplay]) -> ArrangementSnapshot {
        let ids = links.map(\.id)
        return ArrangementSnapshot(displays: system,
                                   calibrations: Calibrations(links: ids, pairs: config.pairs.filter { ids.contains($0.key) }))
    }
    /// History belongs to a single opening of the settings window. A write
    /// already sent to macOS must finish without repopulating the next session.
    private func resetArrangementHistory() {
        undo = ArrangementUndo()
        settling?.before = nil
        hasUndoStep = false
        canRestoreOpeningArrangement = false
    }
    private var settingsVisible = false
    var crossingVisible = false {
        didSet {
            if !crossingVisible { cancelArrangement() }
            noteVisibleHint()
            refreshGuides()
        }
    }
    private func noteVisibleHint() {
        if settingsVisible, crossingVisible, let hintSignature { hintsSeen.insert(hintSignature) }
    }
    var canShowGuides: Bool { settingsVisible && crossingVisible }
    func settingsOpened() {
        settingsVisible = true
        resetArrangementHistory()
        arrangementNotice = nil
        refreshArrangement()
    }
    func settingsClosed() {
        guard !defaults.cleared else { return }
        settingsVisible = false
        confirmed.formUnion(hintsSeen)
        hintsSeen.removeAll()
        hintSignature = nil
        showGuides = false
        // Accept completed clicks, including those waiting behind a system write.
        commitPendingStep()
        if !arranging { cancelArrangement() }
        resetArrangementHistory()
    }
    /// A group of arrow/stepper presses is one step, even before its timer fires.
    func undoArrangement() {
        guard !arranging else { return }
        if hasPendingMove { return cancelArrangement() }
        cancelArrangement()
        if arrangementNotice != nil { arrangementNotice = nil }
        let now = arranger.read()
        guard matchesDisplays(now), let before = undo.target(for: snapshot(of: now)) else {
            return refreshArrangement()
        }
        commit(before.journal(from: now), as: .undo)
    }
    /// Keep a pending edit intact until the user accepts or dismisses the sheet.
    func beginRestoreConfirmation() {
        pendingStep?.invalidate()
    }
    func endRestoreConfirmation() {
        guard pendingStep?.isValid == false, let candidate, !arranging else { return }
        scheduleStep(candidate, after: Self.stepDelay)
    }
    /// Return to the beginning of this session, after confirmation.
    func restoreOpeningArrangement() {
        guard !arranging else { return }
        cancelArrangement()
        if arrangementNotice != nil { arrangementNotice = nil }
        let now = arranger.read()
        guard matchesDisplays(now), let original = undo.openingTarget(for: snapshot(of: now)) else {
            return refreshArrangement()
        }
        commit(original.journal(from: now), as: .restore)
    }
    private func recordConfirmation(_ system: [ArrangedDisplay]) {
        let signature = ArrangementSet.signature(system)
        if !signature.isEmpty { confirmed.insert(signature) }
    }
    /// The arrangement and calibration as the candidate would leave them, as corrected
    /// crossing sees them. The picture and the lines on the screens both draw this one.
    var previewRouter: ScreenRouter? {
        guard let candidate else { return nil }
        var shown = config
        shown.correctCursor = true
        let base = ScreenRouter(screens: nodes, configuration: shown)
        guard let next = queuedStep?.plan else { return base.applying(candidate) }
        // A second target on the same seam replaces the first. On another seam
        // the two relative movements both contribute to the preview.
        if next.drag.link == candidate.drag.link { return base.applying(next) }
        return base.applying(candidate).applying(next)
    }
    /// Where the display is shown: the candidate's position while it is the one moving.
    func position(of drag: ArrangementDrag) -> Double {
        if let queuedStep, queuedStep.plan.drag.link == drag.link { return queuedStep.plan.position }
        if let candidate, candidate.drag.screen == drag.screen { return candidate.position }
        return router.position(of: drag)
    }
    /// Manual size edits reach config one run-loop turn before its change observer.
    /// Check both the current drag and the scale it was computed with.
    private func isCurrent(_ drag: ArrangementDrag) -> Bool {
        arrangementAvailable && drags[drag.screen] == .success(drag)
            && dragInputs?.sizes == displays.map { size(for: $0) }
    }
    /// Show a move without making it (nil: show none). Clearing always works.
    func preview(_ plan: ArrangementPlan?) {
        guard !arranging else { return }
        pendingStep?.invalidate(); pendingStep = nil
        guard let plan else {
            if candidate != nil { candidate = nil; refreshGuides() }
            return
        }
        guard isCurrent(plan.drag) else { return cancelArrangement() }
        if arrangementNotice != nil { arrangementNotice = nil }
        if candidate != plan { candidate = plan; refreshGuides() }
    }
    func cancelArrangement() {
        // A submitted write must settle. Esc and pane changes can still cancel
        // the next move. Closing the window accepts it instead.
        if arranging {
            if settling?.before != nil, queuedStep != nil {
                queuedStep = nil
                refreshGuides()
            }
            return
        }
        preview(nil)
    }
    /// A step still waiting its half second is made now: whatever the user does next (a
    /// press in the picture, another display's row) starts from it. True: there was one
    /// to make. One that came to nothing (against the boundary, or there and back) is
    /// only dropped, and all is as it was.
    @discardableResult func commitPendingStep() -> Bool {
        guard pendingStep != nil, let candidate else { return false }
        apply(candidate)
        return !candidate.changesNothing
    }
    func canStep(_ drag: ArrangementDrag) -> Bool {
        guard arranging else { return true }
        guard settling?.kind == .move, settling?.before != nil else { return false }
        return queuedStep == nil || queuedStep?.plan.drag.link == drag.link
    }

    /// Preview every click. Only the system write waits for a pause in input.
    func step(_ drag: ArrangementDrag, by millimeters: Double) {
        guard isCurrent(drag) else { return cancelArrangement() }
        if !arranging && candidate?.drag.screen != drag.screen { commitPendingStep() }
        guard canStep(drag) else { return }
        let plan = router.plan(drag, to: position(of: drag) + millimeters)
        if arranging {
            queuedStep = (plan, ProcessInfo.processInfo.systemUptime + Self.stepDelay)
            refreshGuides()
        } else {
            scheduleStep(plan, after: Self.stepDelay)
        }
    }

    private func scheduleStep(_ plan: ArrangementPlan, after delay: TimeInterval) {
        guard delay > 0 else { return apply(plan) }
        preview(plan)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.commitPendingStep()
        }
        RunLoop.main.add(timer, forMode: .common)
        pendingStep = timer
    }
    /// Make the move: the system arrangement to the nearest whole point, the rest as the
    /// seam's offset.
    func apply(_ plan: ArrangementPlan) {
        guard isCurrent(plan.drag) else { return cancelArrangement() }
        if !arranging && candidate?.drag.screen != plan.drag.screen { commitPendingStep() }
        if arranging {
            // A number entered on another screen while the previous edit is
            // being committed is an absolute target, ready as soon as it settles.
            guard canStep(plan.drag) else { return }
            queuedStep = (plan, ProcessInfo.processInfo.systemUptime)
            refreshGuides()
            return
        }
        pendingStep?.invalidate(); pendingStep = nil
        if arrangementNotice != nil { arrangementNotice = nil }
        guard !plan.changesNothing else { return cancelArrangement() }
        // The plan was made for the arrangement in `displays`; the system must still have it.
        let now = arranger.read()
        guard !now.contains(where: \.mirrored), matchesDisplays(now) else {
            cancelArrangement()
            arrangementNotice = tr("layout.cancelled")
            return
        }
        // The picture and the rows show the target while it settles.
        if candidate != plan { candidate = plan; refreshGuides() }
        commit(ArrangementJournal(baseline: now, planned: plan.origins,
                                  seam: .init(link: plan.drag.link, origin: plan.seamOrigin)), as: .move)
    }
    /// The two lists are ordered differently, and can disagree for a moment or while a
    /// display sleeps.
    private func matchesDisplays(_ system: [ArrangedDisplay]) -> Bool {
        Dictionary(system.map { ($0.id, $0.bounds) }, uniquingKeysWith: { first, _ in first })
            == Dictionary(displays.map { ($0.id, $0.bounds) }, uniquingKeysWith: { first, _ in first })
    }
    private func commit(_ journal: ArrangementJournal, as kind: ArrangementKind) {
        let before = snapshot(of: journal.baseline)
        settling = (journal, kind, before)
        // Under a point: only the offset changes, nothing goes to the system. A rehearsal
        // does not store the offset either.
        guard journal.moves else { return finish(rehearsal ? .refused : .applied) }
        // Saved first: a crash in the middle is finished from this at the next launch.
        guard let data = try? JSONEncoder().encode(journal) else { return finish(.refused) }
        defaults.set(data, forKey: "arrangement.journal")
        guard defaults.synchronize() else { return finish(.refused) }
        arranging = true
        guard engine.setPassthrough(true) else {
            finish(.refused)
            arrangementNotice = tr("layout.busy")
            return
        }
        let transaction = ArrangementTransaction(journal: journal, arranger: arranger)
        guard transaction.begin() else { return finish(.refused) }
        // The transaction runs out of patience by itself: 4 seconds for the write, and
        // as long again for a rollback.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            if let result = transaction.poll() { self?.finish(result) }
        }
        RunLoop.main.add(timer, forMode: .common)
        settleTimer = timer
    }
    /// The only way out of a commit.
    private func finish(_ result: ArrangementResult) {
        guard let (journal, kind, before) = settling else { return }
        let next = queuedStep
        if next != nil { queuedStep = nil }
        settling = nil
        settleTimer?.invalidate(); settleTimer = nil
        arranging = false
        candidate = nil
        displays = readDisplays()
        switch result {
        case .applied: config = journal.completing(config, screens: nodes)
        case .refused:
            if !rehearsal { arrangementNotice = tr("layout.rejected") }
        case .external: arrangementNotice = tr("layout.external")
        case .different: arrangementNotice = tr("layout.different")
        case .rolledBack: arrangementNotice = tr("layout.rollback")
        case .broken: arrangementNotice = tr("layout.broken")
        }
        let system = arranger.read()
        if result == .applied && kind == .move { recordConfirmation(system) }
        if let before {
            switch result {
            case .applied where kind == .undo:
                undo.didUndo(to: snapshot(of: system))
            case .applied, .different:
                undo.record(from: before, to: snapshot(of: system))
            case .broken, .external:
                undo = ArrangementUndo()
            case .refused, .rolledBack:
                break
            }
        }
        // One publish of the final geometry and offsets to the engine, then routing again.
        reloadDisplays()
        // Persist the calibration before retiring the recovery journal.
        if journal.moves && (result != .applied || defaults.synchronize()) {
            defaults.removeObject(forKey: "arrangement.journal")
        }
        guard engine.setPassthrough(false) else {
            pause(message: tr("status.restart"))
            return
        }

        // Never replay a stale set of Quartz origins, or continue a failed write.
        guard let next, result == .applied else { return }
        let previous = next.plan.drag
        guard case .success(let drag)? = drags[previous.screen], drag.link == previous.link,
              drag.parentLength == previous.parentLength, drag.childLength == previous.childLength,
              drag.branch == previous.branch else { return }
        let plan = router.plan(drag, to: next.plan.position)
        if before == nil {
            // The window closed with clicks outstanding. Accept those clicks without
            // adding history to the next window, even if it has already reopened.
            apply(plan)
            resetArrangementHistory()
        } else {
            scheduleStep(plan, after: next.deadline - ProcessInfo.processInfo.systemUptime)
        }
    }
    /// Who can be dragged, from one reading of the system's arrangement. While a write
    /// settles the answer stays as it was, like `displays`; `finish` asks again.
    private func refreshArrangement() {
        guard !arranging else { return }
        let system = arranger.read()
        let mirrored = system.contains(where: \.mirrored)
        let main = system.first(where: \.main)?.id
        let available = !mirrored && main != nil && !links.isEmpty && matchesDisplays(system)
        var found: [String: Result<ArrangementDrag, ArrangementRefusal>] = [:]
        var inputs: DragInputs?
        if available, let main {
            inputs = DragInputs(ids: displays.map(\.id), bounds: displays.map(\.bounds),
                                sizes: displays.map { size(for: $0) }, main: main)
            if inputs == dragInputs {
                found = drags
            } else {
                let router = router
                for display in displays { found[display.id] = router.arrangementDrag(of: display.id, main: main) }
            }
        }
        // A change in physical size alone invalidates the pending millimeter offset.
        if inputs != dragInputs || !available { cancelArrangement() }
        dragInputs = inputs
        if mirrored != displaysMirrored { displaysMirrored = mirrored }
        if available != arrangementAvailable { arrangementAvailable = available }
        if found != drags { drags = found }

        let now = snapshot(of: system)
        let signature = ArrangementSet.signature(system)
        // A rearrangement outside the app invalidates the whole chain.
        undo.invalidateIfChanged(now)
        let undoable = matchesDisplays(system) && undo.target(for: now) != nil
        let restorable = matchesDisplays(system) && undo.openingTarget(for: now) != nil
        let hint = !signature.isEmpty && !confirmed.contains(signature) && drags.values.contains {
            if case .success = $0 { return true } else { return false }
        }
        if undoable != hasUndoStep { hasUndoStep = undoable }
        if restorable != canRestoreOpeningArrangement { canRestoreOpeningArrangement = restorable }
        let nextHint = hint ? signature : nil
        if nextHint != hintSignature { hintSignature = nextHint }
        noteVisibleHint()
    }

    init(arranger: DisplayArranger, rehearsal: Bool, defaults: AppPreferences, diagnostics: DiagnosticLog,
         observeSystem: Bool = true,
         readDisplays: @escaping () -> [Display] = Display.all) {
        // Isolated model tests supply their own displays, settings and trust state.
        self.observeSystem = observeSystem
        trusted = observeSystem && AXIsProcessTrusted()
        systemCorners = observeSystem ? HotCornerSupport.systemCorners() : [:]
        // Simulation starts from the user's preferences but never writes back
        // settings, calibration, startup choices or the last selected tab.
        engine = CursorEngine(diagnostics: diagnostics)
        let defaults = rehearsal ? defaults.rehearsalCopy() : defaults
        self.defaults = defaults
        self.readDisplays = readDisplays
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
        self.arranger = arranger
        self.rehearsal = rehearsal
        confirmed = Set(defaults.stringArray(forKey: "arrangement.confirmed") ?? [])
        let stored = defaults.data(forKey: "configuration")
        // Settings this version cannot interpret are kept aside, not overwritten.
        if let stored, !BridgeConfiguration.readable(stored) {
            defaults.set(stored, forKey: "configuration.unreadable")
        }
        config = BridgeConfiguration.load(stored)
        // A new installation corrects positions from the start, unless a display's size
        // is only macOS's rough estimate with the wrong shape: then correcting could land
        // worse than not, so it stays off until the size is filled in.
        if stored == nil {
            let found = readDisplays()
            config.correctCursor = !found.isEmpty && found.allSatisfy(\.sizeTrusted)
        }
        // First run with own hot corners: start from what System Settings has.
        if config.corners == nil { config.corners = observeSystem ? HotCornerSupport.imported() : [:] }
        reloadDisplays(initial: true)
        // A write that was cut short (a crash, a forced quit): when the arrangement it set
        // out for is there, store the calibration that goes with it. Nothing is written
        // to the system. The configuration is not being watched yet, so save it here.
        if let data = defaults.data(forKey: "arrangement.journal") {
            let system = arranger.read()
            if !rehearsal, let journal = try? JSONDecoder().decode(ArrangementJournal.self, from: data),
               journal.outcome(after: system) == .applied {
                config = journal.completing(config, screens: nodes)
                if journal.seam != nil { recordConfirmation(system) }
                saveAndApply()
                if defaults.synchronize() { defaults.removeObject(forKey: "arrangement.journal") }
            } else {
                defaults.removeObject(forKey: "arrangement.journal")
            }
        }
        sizeRereads = 5
        engine.onFailure = { [weak self] message in
            self?.pause(message: message)
        }
        if observeSystem { startSystemObservation() }
        if wantsEnabled { resume() }
        // @Published emits before the value is stored; hop to the next turn of the
        // main queue so saveAndApply reads the new configuration.
        configChanges = $config.dropFirst().removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.saveAndApply() }
    }

    private func startSystemObservation() {
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                self?.sizeRereads = 5
                self?.reloadDisplays()
            }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Publish only real changes; every assignment redraws the settings window.
            self.rereadSizes()
            let system = HotCornerSupport.systemCorners()
            if system != self.systemCorners {
                self.systemCorners = system
                self.applyCorners()
            }
            self.refreshAccess(AXIsProcessTrusted())
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        permissionTimer?.invalidate()
        pendingStep?.invalidate()
        settleTimer?.invalidate()
    }

    /// Turn protection back on as the user last left it: at launch, or once the
    /// Accessibility grant arrives. An unusable arrangement waits for the displays.
    private func resume() {
        if !trusted {
            status = tr("status.access")
        } else if validation != nil {
            pause(message: tr("status.waiting"))
            waitingForDisplays = true
        } else {
            return start()
        }
        stateChanged?()
    }

    func size(for display: Display) -> PhysicalSize {
        guard let saved = config.sizes[display.id] else { return display.size }
        return saved.oriented(toLandscape: display.landscape)
    }
    var nodes: [ScreenNode] {
        displays.map { ScreenNode(id: $0.id, bounds: $0.bounds, size: size(for: $0)) }
    }
    var router: ScreenRouter { ScreenRouter(screens: nodes, configuration: config) }
    var links: [ScreenLink] { router.links }
    /// No display at all (asleep, mid-replug) waits like an unusable setting; one
    /// display is fine: the corners work, crossing waits for a neighbor.
    var validation: String? { displays.isEmpty ? tr("status.noDisplays") : router.validation.map { tr("validation." + $0.rawValue) } }
    var runningStatus: String {
        if router.crossingUnavailable != nil { return displays.count < 2 ? tr("status.single") : tr("status.separate") }
        return config.correctCursor ? tr("status.running") : tr("status.corners")
    }
    func displayLabel(_ id: String) -> String {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return tr("display.disconnected") }
        return "\(index + 1). \(displays[index].name)"
    }
    func title(for link: ScreenLink) -> String {
        "\(displayLabel(link.first.id)) ↔ \(displayLabel(link.second.id))"
    }
    func calibration(for id: String) -> PairCalibration { config.pairs[id] ?? .init() }
    func resetPair(_ id: String) {
        guard config.pairs[id] != nil else { return }
        _ = editCalibration(nil, on: id)
    }
    /// Offset-only seams in a loop share the same history as draggable displays.
    /// No display origin needs to be written.
    private func editCalibration(_ pair: PairCalibration?, on id: String) -> Bool {
        guard !arranging, pendingStep == nil, !rehearsal, links.contains(where: { $0.id == id }) else { return false }
        let system = arranger.read()
        guard matchesDisplays(system), !system.contains(where: \.mirrored) else { return false }
        commit(ArrangementJournal(baseline: system, planned: [:],
                                  calibrations: Calibrations(links: [id], pairs: pair.map { [id: $0] } ?? [:])),
               as: .move)
        return true
    }
    /// A field that only lost focus changes nothing (an offset converted from an older
    /// alignment mode may lie outside the range new input is limited to).
    /// An offset that would leave the two displays with no physical overlap is refused:
    /// stored, it would stop everything, hot corners included.
    @discardableResult
    func setOffset(_ value: Double, link id: String) -> Bool {
        var pair = calibration(for: id)
        guard value.isFinite else { return false }
        // The same value the field already shows: not an edit, and not a refusal.
        guard !BridgeConfiguration.sameAsShown(value, pair.offset) else { return true }
        let limited = min(3000, max(-3000, value))
        guard let link = links.first(where: { $0.id == id }), router.accepts(offset: limited, on: link) else { return false }
        pair.offset = limited
        return editCalibration(pair, on: id)
    }
    /// The display System Settings marks as main (the one with the menu bar).
    var mainID: String? {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        return displays.first { $0.bounds == bounds }?.id
    }
    func displayName(_ id: String) -> String { displays.first { $0.id == id }?.name ?? tr("display.name") }
    /// When the icon is hidden, reopening the app brings up settings.
    @Published var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon"); stateChanged?() }
    }
    var cornerDefaults: Bool {
        let defaults = BridgeConfiguration()
        return config.corner == defaults.corner && config.trigger == defaults.trigger
    }
    func resetCornerAreas() {
        let defaults = BridgeConfiguration()
        config.corner = defaults.corner
        config.trigger = defaults.trigger
    }
    /// The size given as the screen's diagonal in inches. A field that only lost focus
    /// (same value to one decimal) or holds an unusable number changes nothing.
    func setDiagonal(_ inches: Double, display: Display) {
        // The field also reports when it merely loses focus: the number shown is not an
        // edit, also for a size that cannot be trusted (clicking through its field must
        // not turn the stand-in into a hand-entered size).
        guard !BridgeConfiguration.sameAsShown(inches, size(for: display).diagonalInches),
              let updated = PhysicalSize(diagonalInches: inches, pixelWidth: display.bounds.width,
                                         pixelHeight: display.bounds.height) else { return }
        store(updated, for: display)
    }
    private func store(_ updated: PhysicalSize, for display: Display) {
        // An impossible size (zero, negative, enormous) is never saved.
        guard updated.valid else { return }
        // Typed back to what the display reports: that is the automatic size again.
        let reported = display.size
        if display.sizeTrusted, abs(updated.width - reported.width) < 0.05, abs(updated.height - reported.height) < 0.05 {
            config.sizes.removeValue(forKey: display.id)
        } else {
            config.sizes[display.id] = updated
        }
    }
    /// How many more times to look for a display's own size data after the displays
    /// changed. macOS announces a newly connected display before its EDID is in the
    /// I/O Registry; read only at that moment, the display would keep the system's
    /// rougher estimate (and the wrong landing) until the app is restarted.
    private var sizeRereads = 0
    private func rereadSizes() {
        guard sizeRereads > 0 else { return }
        sizeRereads -= 1
        guard displays.contains(where: { !$0.sizeFromEDID }) else { sizeRereads = 0; return }
        let fresh = readDisplays()
        // Where a size comes from counts too: EDID can confirm the very number guessed.
        if fresh.map(\.id) != displays.map(\.id) || fresh.map(\.size) != displays.map(\.size)
            || fresh.map(\.sizeTrusted) != displays.map(\.sizeTrusted) { reloadDisplays() }
    }
    func reloadDisplays(initial: Bool = false) {
        // A write is settling: what it causes is read once, when it is over.
        guard !arranging else { return }
        let fresh = readDisplays()
        // Displays came, went or moved: a move planned for the old arrangement is off.
        // (The notification also comes for a changed Dock, color profile or HDR
        // headroom: those cancel nothing.)
        let rearranged = fresh.map(\.id) != displays.map(\.id) || fresh.map(\.bounds) != displays.map(\.bounds)
        displays = fresh
        if rearranged { cancelArrangement() }
        for display in displays {
            if let saved = config.sizes[display.id], saved.width == 0 {
                config.sizes[display.id] = PhysicalSize(width: saved.height * display.size.width / display.size.height,
                                                       height: saved.height, landscape: display.landscape)
            }
        }
        // Older alignment modes become an automatic offset once their displays are here.
        let converted = config.convertingAlignments(for: links)
        if converted != config { config = converted }
        guard !initial && (enabled || waitingForDisplays) else { return saveAndApply() }
        guard accessGranted else {
            pause(message: tr("status.revoked"))
            return saveAndApply()
        }
        guard validation == nil else {
            pause(message: tr("status.changed"))
            waitingForDisplays = true
            return saveAndApply()
        }
        // Running: hands the session the new arrangement. Waiting: resumes.
        saveAndApply()
    }
    func saveAndApply() {
        if let data = try? JSONEncoder().encode(config) { defaults.set(data, forKey: "configuration") }
        refreshArrangement()
        refreshGuides()
        refreshCornerZones()
        releaseStaleScreenSaverHold()
        if enabled {
            if let error = validation { pause(message: error) }
            else if !accessGranted { pause(message: tr("status.revoked")) }
            else {
                engine.systemCorners = systemCorners
                engine.router = router
                if enabled { status = runningStatus }
            }
        } else if waitingForDisplays && validation == nil && accessGranted {
            // The arrangement recovered, or a settings fix made it valid again.
            return start()
        }
        stateChanged?()
    }
    /// Release the hold if a corner changes action or returns to macOS control.
    private func releaseStaleScreenSaverHold() {
        guard observeSystem else { return }
        let acting = HotCornerSupport.read(screens: nodes, configuration: config, system: systemCorners)
        ScreenSaverHold.shared.release(unlessHeldBy: Set(acting.targets.filter { $0.action == 6 }.map(\.corner)),
                                       in: acting.bounds)
    }
    /// System Settings' hot corners changed: nothing of this app's own is saved or
    /// redrawn, only who fires which corner.
    private func applyCorners() {
        refreshCornerZones()
        releaseStaleScreenSaverHold()
        guard enabled, validation == nil else { return }
        engine.systemCorners = systemCorners
        engine.router = router
    }
    /// The menu bar and General share the same explicit request to enable.
    /// Remember it while macOS handles permission, without starting the tap early.
    func toggle() {
        toggle { observeSystem ? Self.requestAccess() : trusted }
    }
    func toggle(requestAccess: () -> Bool) {
        // Pausing while displays reconnect cancels automatic resume.
        if enabled || waitingForDisplays { wantsEnabled = false; pause(); return }
        wantsEnabled = true
        trusted = requestAccess()
        guard trusted, validation == nil else { return resume() }
        saveAndApply(); start()
    }
    private func start() {
        waitingForDisplays = false
        engine.systemCorners = systemCorners
        engine.router = router
        enabled = observeSystem && engine.start()
        status = enabled ? runningStatus : tr("status.failed")
        refreshGuides()
        stateChanged?()
    }
    /// Show settings at launch only when something needs the user: no permission yet,
    /// or protection is not on (first run, or the user left it paused).
    var needsAttention: Bool { !trusted || !(enabled || waitingForDisplays) }
    private func refreshCornerZones() {
        guard observeSystem else { return }
        guard showCornerZones || editingCornerZones else { return cornerZones.hide() }
        cornerZones.show(corners: HotCornerSupport.overview(screens: nodes, configuration: config), band: config.corner,
                         trigger: config.trigger, conflicts: cornerConflicts)
    }
    /// Correction is in effect only while protection runs with correction on.
    var correctionActive: Bool { enabled && config.correctCursor }
    private func refreshGuides() {
        guard observeSystem else { return }
        guard canShowGuides else { return guides.hide() }
        let mainBounds = CGDisplayBounds(CGMainDisplayID())
        // During a drag, preview the corrected landing positions for the proposed
        // layout even if correction is off or protection is paused.
        if let previewRouter, let main = nodes.first(where: { $0.bounds == mainBounds }) {
            return guides.show(router: previewRouter, displays: displays, main: main.id)
        }
        guard showGuides, !links.isEmpty, let main = nodes.first(where: { $0.bounds == mainBounds }) else { return guides.hide() }
        // Draw where the pointer actually lands now: paused or without correction,
        // that is macOS's own row-to-row crossing, whatever the calibration says.
        var actual = config
        actual.correctCursor = correctionActive
        guides.show(router: ScreenRouter(screens: nodes, configuration: actual), displays: displays, main: main.id)
    }
    func pause(message: String = tr("status.paused")) {
        waitingForDisplays = false
        engine.stop(); enabled = false; status = message
        if observeSystem { ScreenSaverHold.shared.release() }
        refreshGuides()
        stateChanged?()
    }

    private var diagnosticState: DiagnosticLog.State {
        DiagnosticLog.State(accessibilityGranted: trusted, tracking: enabled, waitingForDisplays: waitingForDisplays,
                            displayCount: displays.count, linkCount: links.count,
                            positionCorrection: config.correctCursor, crossBeyond: config.crossBeyond)
    }

    func startDiagnostics() -> Bool {
        guard !rehearsal, !defaults.cleared, !recordingDiagnostics, engine.beginDiagnostics() else { return false }
        let state = diagnosticState
        engine.diagnostics.current?.record { $0.initialState = state; $0.positionCorrection = state.positionCorrection }
        recordingDiagnostics = true
        return true
    }

    @discardableResult
    func saveDiagnostics() throws -> URL {
        let state = diagnosticState
        engine.diagnostics.current?.record { $0.finalState = state }
        let file = try engine.finishDiagnostics()
        recordingDiagnostics = false
        return file
    }

    func saveDiagnosticsBeforeQuit(discardOnFailure: () -> Bool) -> Bool {
        !recordingDiagnostics || (try? saveDiagnostics()) != nil || discardOnFailure()
    }

    var canClearLocalData: Bool { !rehearsal && !arranging && defaults.canClear }

    /// The caller confirms the operation first, then terminates on success.
    /// Never undo a display layout or manipulate the system's privacy database.
    @MainActor
    func clearLocalDataForExit(updates: UpdateChecker) throws {
        guard canClearLocalData, !updates.holdsUpdateFiles else { throw CocoaError(.fileWriteNoPermission) }
        do {
            try engine.diagnostics.clear()
        } catch {
            recordingDiagnostics = engine.diagnostics.isEnabled
            throw error
        }
        recordingDiagnostics = false
        try defaults.clearForExit()
        updates.stopForExit()
        configChanges?.cancel()
        permissionTimer?.invalidate()
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        cancelArrangement()
        pause()
    }

    func refreshAccess(_ allowed: Bool) {
        guard allowed != trusted else { return }
        trusted = allowed
        if (enabled || waitingForDisplays) && !allowed {
            pause(message: tr("status.revoked"))
        } else if allowed && wantsEnabled && !enabled && !waitingForDisplays {
            resume()
        } else {
            stateChanged?()
        }
    }
    private static func requestAccess() -> Bool {
        if AXIsProcessTrusted() { return true }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { return true }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        return false
    }
}
