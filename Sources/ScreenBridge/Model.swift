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
    @Published var status = "已暂停"
    @Published var trusted = AXIsProcessTrusted()
    var stateChanged: (() -> Void)?
    private let engine = CursorEngine()
    private let guides = AlignmentGuides()
    /// Alignment lines across all displays, from the main display.
    @Published var showGuides = false { didSet { refreshGuides() } }
    private let cornerZones = CornerZones()
    /// Keep the corner areas on screen, or show them only while a slider moves.
    @Published var showCornerZones = false { didSet { refreshCornerZones() } }
    /// 跨屏 lists every display's size because the user asked for it from 如何校准. Lasts
    /// until the settings window closes.
    @Published var sizesRequested = false
    @Published var editingCornerZones = false { didSet { refreshCornerZones() } }
    /// System Settings' hot corners, re-read every 2 s, to warn about double triggers.
    @Published private(set) var systemCorners = HotCornerSupport.systemCorners()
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
    /// The user's own choice from the 启用/暂停 button, kept across launches.
    /// Automatic pauses (failure, lost permission, unusable displays) leave it as is.
    private var wantsEnabled: Bool {
        get { defaults.bool(forKey: "resumeOnLaunch") }
        set { defaults.set(newValue, forKey: "resumeOnLaunch") }
    }

    // MARK: Arranging displays to match the desk

    /// Reads the system's display arrangement, and changes it.
    private let arranger: DisplayArranger
    private let defaults: UserDefaults
    private let readDisplays: () -> [Display]
    /// Nothing reaches the system and nothing is saved: letting go of a display only
    /// shows what would happen.
    let rehearsal: Bool
    /// Where the `arrangement.*` keys live. A rehearsal has its own, so it never marks
    /// the real displays as seen or arranged.
    private let arrangementStore: UserDefaults
    /// The move being dragged or stepped, or settling in the system; nil otherwise.
    @Published private(set) var candidate: ArrangementPlan?
    /// A write is settling: the picture and the rows take no input.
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
    /// All that `drags` depend on. Working them out walks every point a display could
    /// move, too much for every settings change (a slider being dragged).
    private struct DragInputs: Equatable {
        var ids: [String], bounds: [CGRect], sizes: [PhysicalSize], main: String
    }
    private var dragInputs: DragInputs?
    /// The write under way, from `commit` to `finish`.
    private var settling: (journal: ArrangementJournal, kind: ArrangementKind)?
    private var settleTimer: Timer?

    /// 撤销本次摆放 would change something, and what this app left is still there.
    @Published private(set) var canUndoArrangement = false
    /// There is a first arrangement to go back to for these displays, other than what
    /// is there now.
    @Published private(set) var hasOriginalArrangement = false
    /// These displays can be arranged and nobody has said they are: show the hint.
    @Published private(set) var needsArrangementHint = false
    /// The hint is due and the 跨屏 pane has not been shown for these displays yet.
    @Published private(set) var hasNewDisplays = false
    private var undo = ArrangementUndo()
    /// The arrangement and calibration before this app first changed them, by display
    /// set (`ArrangementSet.signature`): another mode or main display keeps its own.
    private var originals: [String: ArrangementSnapshot] = [:] {
        didSet {
            guard originals != oldValue else { return }
            if originals.isEmpty { arrangementStore.removeObject(forKey: "arrangement.original") }
            else if let data = try? JSONEncoder().encode(originals) { arrangementStore.set(data, forKey: "arrangement.original") }
        }
    }
    /// Display sets the user has arranged, or said are already right.
    private var confirmed: Set<String> = [] {
        didSet { if confirmed != oldValue { arrangementStore.set(confirmed.sorted(), forKey: "arrangement.confirmed") } }
    }
    /// Display sets the 跨屏 pane has been shown for.
    private var seen: Set<String> = [] {
        didSet { if seen != oldValue { arrangementStore.set(seen.sorted(), forKey: "arrangement.seen") } }
    }
    /// The arrangement as read, with the calibration of the seams there are now.
    private func snapshot(of system: [ArrangedDisplay]) -> ArrangementSnapshot {
        let ids = links.map(\.id)
        return ArrangementSnapshot(displays: system,
                                   calibrations: Calibrations(links: ids, pairs: config.pairs.filter { ids.contains($0.key) }))
    }
    /// The settings window is opening: 撤销本次摆放 goes back to how things are now.
    func settingsOpened() {
        guard !arranging else { return }
        // A notice describes an attempt in the previous settings session.
        if arrangementNotice != nil { arrangementNotice = nil }
        undo.rebase(snapshot(of: arranger.read()))
        refreshArrangement()
    }
    /// 撤销本次摆放: back to how things were when the window opened.
    func undoArrangement() {
        guard !arranging else { return }
        // A pending step must not fire after this.
        cancelArrangement()
        if arrangementNotice != nil { arrangementNotice = nil }
        let now = arranger.read()
        guard let before = undo.snapshot, undo.available(now: snapshot(of: now)), before.restorable(onto: now) else {
            return refreshArrangement()
        }
        commit(before.journal(from: now), as: .undo)
    }
    /// 恢复最初的排列: back to before this app first changed anything. The view asks first.
    func restoreOriginalArrangement() {
        guard !arranging else { return }
        cancelArrangement()
        if arrangementNotice != nil { arrangementNotice = nil }
        let now = arranger.read()
        guard let original = originals[ArrangementSet.signature(now)], original.restorable(onto: now) else {
            return refreshArrangement()
        }
        commit(original.journal(from: now), as: .restore)
    }
    private func recordConfirmation(_ system: [ArrangedDisplay]) {
        let signature = ArrangementSet.signature(system)
        if !signature.isEmpty { confirmed.insert(signature) }
    }
    /// 「已经一样了」: these displays need no arranging.
    func confirmArrangement() {
        recordConfirmation(arranger.read())
        refreshArrangement()
        stateChanged?()
    }
    /// The 跨屏 pane appeared: these displays are not new any more.
    func markArrangementSeen() {
        let signature = ArrangementSet.signature(arranger.read())
        // Asked whenever the pane comes on screen: nothing to do the second time.
        guard !signature.isEmpty, !seen.contains(signature) else { return }
        seen.insert(signature)
        refreshArrangement()
        stateChanged?()
    }

    /// The arrangement and calibration as the candidate would leave them, as corrected
    /// crossing sees them. The picture and the lines on the screens both draw this one.
    var previewRouter: ScreenRouter? {
        guard let candidate else { return nil }
        var shown = config
        shown.correctCursor = true
        return ScreenRouter(screens: nodes, configuration: shown).applying(candidate)
    }
    /// Where the display is shown: the candidate's position while it is the one moving.
    func position(of drag: ArrangementDrag) -> Double {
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
    func cancelArrangement() { preview(nil) }
    /// A step still waiting its half second is made now: whatever the user does next (a
    /// press in the picture, another display's row) starts from it. True: there was one
    /// to make. One that came to nothing (against the boundary, or there and back) is
    /// only dropped, and all is as it was.
    @discardableResult func commitPendingStep() -> Bool {
        guard pendingStep != nil, let candidate else { return false }
        apply(candidate)
        return !candidate.changesNothing
    }
    /// A step waiting on another display is made before anything is done to this one.
    /// False: that write is settling, and this request is dropped like any other meanwhile.
    private func settled(before screen: String) -> Bool {
        if candidate?.drag.screen != screen { commitPendingStep() }
        return !arranging
    }
    /// One arrow key or stepper click: shown at once, committed once the steps stop.
    func step(_ drag: ArrangementDrag, by millimeters: Double) {
        guard !arranging else { return }
        guard isCurrent(drag) else { return cancelArrangement() }
        guard settled(before: drag.screen) else { return }
        preview(router.plan(drag, to: position(of: drag) + millimeters))
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.pendingStep = nil
            if let candidate = self.candidate { self.apply(candidate) }
        }
        RunLoop.main.add(timer, forMode: .common)
        pendingStep = timer
    }
    /// Make the move: the system arrangement to the nearest whole point, the rest as the
    /// seam's offset.
    func apply(_ plan: ArrangementPlan) {
        guard !arranging else { return }
        guard isCurrent(plan.drag) else { return cancelArrangement() }
        guard settled(before: plan.drag.screen) else { return }
        pendingStep?.invalidate(); pendingStep = nil
        if arrangementNotice != nil { arrangementNotice = nil }
        guard !plan.changesNothing else { return cancelArrangement() }
        // The plan was made for the arrangement in `displays`; the system must still have it.
        let now = arranger.read()
        guard !now.contains(where: \.mirrored), matchesDisplays(now) else {
            cancelArrangement()
            arrangementNotice = "排列刚刚变过，这次调整已取消。"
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
        settling = (journal, kind)
        // The first change to these displays, of any kind (an offset alone too): keep
        // what was there, to go back to.
        let signature = ArrangementSet.signature(journal.baseline)
        if !signature.isEmpty, originals[signature] == nil { originals[signature] = snapshot(of: journal.baseline) }
        // Under a point: only the offset changes, nothing goes to the system. A rehearsal
        // does not store the offset either.
        guard journal.moves else { return finish(rehearsal ? .refused : .applied) }
        // Saved first: a crash in the middle is finished from this at the next launch.
        if let data = try? JSONEncoder().encode(journal) {
            arrangementStore.set(data, forKey: "arrangement.journal")
            arrangementStore.synchronize()
        }
        arranging = true
        engine.passthrough = true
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
        guard let (journal, kind) = settling else { return }
        settling = nil
        settleTimer?.invalidate(); settleTimer = nil
        arrangementStore.removeObject(forKey: "arrangement.journal")
        arranging = false
        candidate = nil
        displays = readDisplays()
        switch result {
        case .applied: config = journal.completing(config, screens: nodes)
        case .refused:
            if !rehearsal { arrangementNotice = "系统没有接受这次调整，排列没有变。" }
        case .different: arrangementNotice = "系统把屏幕放到了别的位置，图上显示的是实际排列。"
        case .rolledBack: arrangementNotice = "这次调整会让屏幕不再挨着，已恢复原来的排列。"
        case .broken: arrangementNotice = "排列被系统改动了，请到系统设置的「排列」里检查。"
        }
        let system = arranger.read()
        switch result {
        case .applied where kind == .undo:
            // Undone: this is the new starting point.
            undo.rebase(snapshot(of: system))
        case .applied:
            undo.wrote(system)
            // Arranged by hand: these displays need no hint any more.
            if kind == .move { recordConfirmation(system) }
        case .different:
            // The app did change the arrangement, and undo is the way back.
            undo.wrote(system)
        case .broken:
            undo.rebase(snapshot(of: system))
        case .refused, .rolledBack:
            break
        }
        // One publish of the final geometry and offsets to the engine, then routing again.
        reloadDisplays()
        engine.passthrough = false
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
        // Nothing to go back to (the first write was refused, or everything was put
        // back): dropped, and taken afresh before the next change.
        if let original = originals[signature], original.same(as: now) { originals[signature] = nil }
        let undoable = undo.available(now: now)
        let original = originals[signature] != nil
        let hint = !signature.isEmpty && !confirmed.contains(signature) && drags.values.contains {
            if case .success = $0 { return true } else { return false }
        }
        let new = hint && !seen.contains(signature)
        if undoable != canUndoArrangement { canUndoArrangement = undoable }
        if original != hasOriginalArrangement { hasOriginalArrangement = original }
        if hint != needsArrangementHint { needsArrangementHint = hint }
        if new != hasNewDisplays { hasNewDisplays = new }
    }

    init(arranger: DisplayArranger, rehearsal: Bool, defaults: UserDefaults = .standard,
         readDisplays: @escaping () -> [Display] = Display.all) {
        self.defaults = defaults
        self.readDisplays = readDisplays
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
        self.arranger = arranger
        self.rehearsal = rehearsal
        // Never nil: the name is neither this app's own domain nor the global one.
        arrangementStore = rehearsal ? UserDefaults(suiteName: "local.screenbridge.app.rehearsal")! : defaults
        originals = arrangementStore.data(forKey: "arrangement.original")
            .flatMap { try? JSONDecoder().decode([String: ArrangementSnapshot].self, from: $0) } ?? [:]
        confirmed = Set(arrangementStore.stringArray(forKey: "arrangement.confirmed") ?? [])
        seen = Set(arrangementStore.stringArray(forKey: "arrangement.seen") ?? [])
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
        if config.corners == nil { config.corners = HotCornerSupport.imported() }
        reloadDisplays(initial: true)
        // A write that was cut short (a crash, a forced quit): when the arrangement it set
        // out for is there, store the calibration that goes with it. Nothing is written
        // to the system. The configuration is not being watched yet, so save it here.
        if let data = arrangementStore.data(forKey: "arrangement.journal") {
            let system = arranger.read()
            if !rehearsal, let journal = try? JSONDecoder().decode(ArrangementJournal.self, from: data),
               journal.outcome(after: system) == .applied {
                config = journal.completing(config, screens: nodes)
                if journal.seam != nil { recordConfirmation(system) }
                saveAndApply()
            }
            arrangementStore.removeObject(forKey: "arrangement.journal")
        }
        sizeRereads = 5
        engine.onFailure = { [weak self] message in
            self?.pause(message: message)
        }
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
            let trusted = AXIsProcessTrusted()
            let granted = trusted && !self.trusted
            if trusted != self.trusted { self.trusted = trusted }
            if (self.enabled || self.waitingForDisplays) && !trusted {
                self.pause(message: "辅助功能权限已撤销，已暂停。")
            } else if granted && self.wantsEnabled && !self.enabled && !self.waitingForDisplays {
                self.resume()
            }
        }
        if wantsEnabled { resume() }
        // @Published emits before the value is stored; hop to the next turn of the
        // main queue so saveAndApply reads the new configuration.
        configChanges = $config.dropFirst().removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.saveAndApply() }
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
        if !AXIsProcessTrusted() {
            status = "请授权辅助功能，授权后自动启用。"
        } else if validation != nil {
            pause(message: "当前显示器排列无法保护；排列恢复后会自动继续。")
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
    var validation: String? { displays.isEmpty ? "未检测到显示器，显示器恢复后会自动继续。" : router.validation }
    var runningStatus: String {
        if router.crossingUnavailable != nil { return displays.count < 2 ? "单屏：只执行触发角" : "显示器没有挨着的边：只执行触发角" }
        return config.correctCursor ? "触发角保护与跨屏位置校正已启用" : "触发角保护已启用 · 跨屏位置校正已关闭"
    }
    func displayLabel(_ id: String) -> String {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return "未连接" }
        return "\(index + 1). \(displays[index].name)"
    }
    func title(for link: ScreenLink) -> String {
        "\(displayLabel(link.first.id)) ↔ \(displayLabel(link.second.id))"
    }
    func calibration(for id: String) -> PairCalibration { config.pairs[id] ?? .init() }
    func resetPair(_ id: String) { config.pairs.removeValue(forKey: id) }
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
        pair.offset = limited; config.pairs[id] = pair
        return true
    }
    /// The display System Settings marks as main (the one with the menu bar).
    var mainID: String? {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        return displays.first { $0.bounds == bounds }?.id
    }
    func displayName(_ id: String) -> String { displays.first { $0.id == id }?.name ?? "显示器" }
    /// The menu bar icon is optional (HIG: people decide); without it, opening the app
    /// from Applications, Spotlight or the Dock shows settings.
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
        // Changed from outside: undo starts over from here, unless what is there is still
        // what this app left. And it never jumps back past a change of mode or displays.
        let system = arranger.read()
        let now = snapshot(of: system)
        if (rearranged && !undo.available(now: now)) || undo.snapshot.map({ !$0.restorable(onto: system) }) == true {
            undo.rebase(now)
        }
        guard !initial && (enabled || waitingForDisplays) else { return saveAndApply() }
        guard AXIsProcessTrusted() else {
            pause(message: "辅助功能权限已撤销，已暂停。")
            return saveAndApply()
        }
        guard validation == nil else {
            pause(message: "显示器配置已变化，当前排列无法保护；排列恢复后会自动继续。")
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
            else if !AXIsProcessTrusted() { pause(message: "辅助功能权限已撤销，已暂停。") }
            else {
                engine.systemCorners = systemCorners
                engine.router = router
                if enabled { status = runningStatus }
            }
        } else if waitingForDisplays && validation == nil && AXIsProcessTrusted() {
            // The arrangement recovered, or a settings fix made it valid again.
            return start()
        }
        stateChanged?()
    }
    /// "Disable Screen Saver" must not outlive the corner that asked for it: one no
    /// longer set to it, or one this app has handed to the system.
    private func releaseStaleScreenSaverHold() {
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
    func toggle() {
        // While waiting for the displays, the button is "暂停": cancel the automatic resume.
        if enabled || waitingForDisplays { wantsEnabled = false; pause(); return }
        wantsEnabled = true
        if let error = validation { status = error; return }
        guard AXIsProcessTrusted() else { status = "请先授权辅助功能，再点击启用。"; return }
        saveAndApply(); start()
    }
    private func start() {
        waitingForDisplays = false
        engine.systemCorners = systemCorners
        engine.router = router
        enabled = engine.start()
        status = enabled ? runningStatus : "无法监听鼠标，请检查辅助功能权限后重新打开。"
        refreshGuides()
        stateChanged?()
    }
    /// Show settings at launch only when something needs the user: no permission yet,
    /// or protection is not on (first run, or the user left it paused).
    var needsAttention: Bool { !trusted || !(enabled || waitingForDisplays) }
    private func refreshCornerZones() {
        guard showCornerZones || editingCornerZones else { return cornerZones.hide() }
        cornerZones.show(corners: HotCornerSupport.overview(screens: nodes, configuration: config), band: config.corner,
                         trigger: config.trigger, conflicts: cornerConflicts)
    }
    /// Correction is in effect only while protection runs with correction on.
    var correctionActive: Bool { enabled && config.correctCursor }
    private func refreshGuides() {
        let mainBounds = CGDisplayBounds(CGMainDisplayID())
        // 校准预览: while a display is being moved the lines show where rows would continue
        // once it is there, with correction, whatever the switches and the pause say.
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
    func pause(message: String = "已暂停") {
        waitingForDisplays = false
        engine.stop(); enabled = false; status = message
        ScreenSaverHold.shared.release()
        refreshGuides()
        stateChanged?()
    }
    func authorize() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
