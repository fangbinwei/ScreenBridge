import AppKit
import SwiftUI
import ApplicationServices
import BridgeCore

final class Model: ObservableObject {
    @Published var displays: [Display] = []
    @Published var config: BridgeConfiguration
    @Published var enabled = false
    @Published var status = "已暂停 · 系统排列保持不变"
    @Published var trusted = AXIsProcessTrusted()
    var stateChanged: (() -> Void)?
    private let engine = CursorEngine()
    private var observer: NSObjectProtocol?
    private var permissionTimer: Timer?

    init() {
        config = BridgeConfiguration.load(UserDefaults.standard.data(forKey: "configuration"))
        reloadDisplays(initial: true)
        engine.onFailure = { [weak self] message in
            self?.pause(message: message)
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in self?.reloadDisplays() }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.trusted = AXIsProcessTrusted()
            if self.enabled && !self.trusted { self.pause(message: "辅助功能权限已撤销，已暂停。") }
        }
    }

    func size(for display: Display) -> PhysicalSize {
        guard let saved = config.sizes[display.id] else { return display.size }
        let sameOrientation = (saved.width > saved.height) == (display.size.width > display.size.height)
        return sameOrientation ? saved : PhysicalSize(width: saved.height, height: saved.width)
    }
    var nodes: [ScreenNode] {
        displays.map { ScreenNode(id: $0.id, bounds: $0.bounds, size: size(for: $0)) }
    }
    var router: ScreenRouter { ScreenRouter(screens: nodes, configuration: config) }
    var links: [ScreenLink] { router.links }
    var cornerSummary: String { HotCornerSupport.read(screens: nodes, cornerProtection: config.corner).summary }
    var validation: String? { router.validation }
    var runningStatus: String {
        config.correctCursor ? "触发角保护与跨屏位置校正已启用" : "触发角保护已启用 · 跨屏位置校正已关闭"
    }
    func displayLabel(_ id: String) -> String {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return "未连接" }
        return "\(index + 1). \(displays[index].name)"
    }
    func title(for link: ScreenLink) -> String {
        "\(displayLabel(link.first.id)) ↔ \(displayLabel(link.second.id))"
    }
    func calibration(for id: String) -> PairCalibration { config.pairs[id] ?? .init() }
    func setAlignment(_ value: String, link: String) {
        var pair = calibration(for: link); pair.alignment = value; config.pairs[link] = pair
    }
    func nudge(_ amount: Double, link: String) {
        var pair = calibration(for: link)
        pair.offset = min(3000, max(-3000, pair.offset + amount)); config.pairs[link] = pair
    }
    func resetPair(_ id: String) { config.pairs.removeValue(forKey: id) }
    func setDimension(_ value: Double, display: Display, width: Bool) {
        var updated = size(for: display)
        if width { updated.width = value } else { updated.height = value }
        config.sizes[display.id] = updated
    }
    func reloadDisplays(initial: Bool = false) {
        if !initial { pause(message: "显示器配置已变化，已重新识别连接；请确认后启用。") }
        displays = Display.all()
        for display in displays {
            if let saved = config.sizes[display.id], saved.width == 0 {
                config.sizes[display.id] = PhysicalSize(width: saved.height * display.size.width / display.size.height,
                                                       height: saved.height)
            }
        }
        saveAndApply()
    }
    func saveAndApply() {
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: "configuration") }
        if enabled {
            if let error = validation { pause(message: error) }
            else {
                engine.router = router
                if enabled { status = runningStatus }
            }
        }
        stateChanged?()
    }
    func toggle() {
        if enabled { pause(); return }
        if let error = validation { status = error; return }
        guard AXIsProcessTrusted() else { status = "请先授权辅助功能，再点击启用。"; return }
        saveAndApply(); engine.router = router
        enabled = engine.start()
        status = enabled ? runningStatus : "无法监听鼠标，请检查辅助功能权限后重新打开。"
        stateChanged?()
    }
    func pause(message: String = "已暂停 · 系统排列保持不变") {
        engine.stop(); enabled = false; status = message; stateChanged?()
    }
    func authorize() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
