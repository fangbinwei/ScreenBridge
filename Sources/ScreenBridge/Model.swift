import AppKit
import SwiftUI
import ApplicationServices
import BridgeCore
import Combine

final class Model: ObservableObject {
    @Published var displays: [Display] = []
    @Published var config: BridgeConfiguration
    @Published var enabled = false
    @Published var status = "已暂停 · 系统排列保持不变"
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
        get { UserDefaults.standard.bool(forKey: "resumeOnLaunch") }
        set { UserDefaults.standard.set(newValue, forKey: "resumeOnLaunch") }
    }

    init() {
        let stored = UserDefaults.standard.data(forKey: "configuration")
        // Settings this version cannot interpret are kept aside, not overwritten.
        if let stored, !BridgeConfiguration.readable(stored) {
            UserDefaults.standard.set(stored, forKey: "configuration.unreadable")
        }
        config = BridgeConfiguration.load(stored)
        // A new installation corrects positions from the start, unless a display's size
        // is only macOS's rough estimate with the wrong shape: then correcting could land
        // worse than not, so it stays off until the size is filled in.
        if stored == nil {
            let found = Display.all()
            config.correctCursor = !found.isEmpty && found.allSatisfy(\.sizeTrusted)
        }
        // First run with own hot corners: start from what System Settings has.
        if config.corners == nil { config.corners = HotCornerSupport.imported() }
        reloadDisplays(initial: true)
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
    @Published var showMenuBarIcon = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showMenuBarIcon, forKey: "showMenuBarIcon"); stateChanged?() }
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
        let fresh = Display.all()
        // Where a size comes from counts too: EDID can confirm the very number guessed.
        if fresh.map(\.id) != displays.map(\.id) || fresh.map(\.size) != displays.map(\.size)
            || fresh.map(\.sizeTrusted) != displays.map(\.sizeTrusted) { reloadDisplays() }
    }
    func reloadDisplays(initial: Bool = false) {
        displays = Display.all()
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
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: "configuration") }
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
        guard showGuides, !links.isEmpty, let main = nodes.first(where: { $0.bounds == mainBounds }) else { return guides.hide() }
        // Draw where the pointer actually lands now: paused or without correction,
        // that is macOS's own row-to-row crossing, whatever the calibration says.
        var actual = config
        actual.correctCursor = correctionActive
        guides.show(router: ScreenRouter(screens: nodes, configuration: actual), displays: displays, main: main.id)
    }
    func pause(message: String = "已暂停 · 系统排列保持不变") {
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
