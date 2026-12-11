import AppKit
import SwiftUI
import ApplicationServices
import BridgeCore

struct Display: Identifiable {
    let id: String
    let number: CGDirectDisplayID
    let name: String
    let bounds: CGRect
    let size: PhysicalSize
    var heightMM: Double { size.height }
    /// nil for a square display, which has no orientation to follow.
    var landscape: Bool? { bounds.width == bounds.height ? nil : bounds.width > bounds.height }
    var label: String { "\(name) · \(Int(bounds.width))×\(Int(bounds.height))" }
    static func all() -> [Display] {
        NSScreen.screens.compactMap { screen -> Display? in
            guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let number = n.uint32Value
            // Skip only displays that mirror another one; the source of a mirror
            // set is still a normal desktop (CGDisplayIsInMirrorSet covers both).
            guard CGDisplayMirrorsDisplay(number) == kCGNullDirectDisplay,
                  let displayUUID = CGDisplayCreateUUIDFromDisplayID(number) else { return nil }
            let uuid = displayUUID.takeRetainedValue()
            let id = CFUUIDCreateString(nil, uuid)! as String
            let size = CGDisplayScreenSize(number)
            let bounds = CGDisplayBounds(number)
            // CGDisplayScreenSize already reflects rotation on current macOS. Normalize
            // orientation against bounds instead of swapping a second time at 90 degrees.
            let sameOrientation = bounds.width == bounds.height
                || (size.width > size.height) == (bounds.width > bounds.height)
            let height = sameOrientation ? size.height : size.width
            let width = sameOrientation ? size.width : size.height
            return Display(id: id, number: number, name: screen.localizedName,
                           bounds: bounds, size: PhysicalSize(width: width > 0 ? width : 300 * bounds.width / bounds.height,
                                                            height: height > 0 ? height : 300))
        }.sorted { $0.bounds.minX == $1.bounds.minX ? $0.bounds.minY < $1.bounds.minY : $0.bounds.minX < $1.bounds.minX }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private var window: NSWindow!
    private let model = Model()
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "ScreenBridge")
        model.stateChanged = { [weak self] in self?.refreshMenu() }
        refreshMenu()
        // Launched at login with protection already resumed: stay in the menu bar.
        if model.needsAttention { showSettings() }
    }
    private func refreshMenu() {
        let menu = NSMenu()
        let state = NSMenuItem(title: model.enabled ? "● \(model.runningStatus)" : model.waitingForDisplays ? "○ 等待显示器恢复" : "○ 已暂停", action: nil, keyEquivalent: "")
        menu.addItem(state)
        add(menu, "设置…", #selector(showSettings), ",")
        add(menu, model.enabled || model.waitingForDisplays ? "暂停" : "启用", #selector(toggle), "")
        menu.addItem(.separator())
        add(menu, "退出 ScreenBridge", #selector(quit), "q")
        item.menu = menu
        item.button?.appearsDisabled = !model.enabled
    }
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self; menu.addItem(entry)
    }
    @objc func showSettings() {
        if window == nil {
            let controller = NSHostingController(rootView: SettingsView(model: model, closeSettings: { [weak self] in
                self?.window.performClose(nil)
            }))
            window = NSWindow(contentViewController: controller)
            window.title = "ScreenBridge 设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 540, height: 620))
            window.isReleasedWhenClosed = false
            window.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                   queue: .main) { [weak self] _ in
                self?.model.guideLink = nil
                self?.model.showCornerZones = false
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    @objc func toggle() { model.toggle() }
    @objc func quit() { model.pause(); NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { model.pause() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(); return true
    }
}

@main
enum ScreenBridgeApp {
    static func main() {
        if CommandLine.arguments.contains("--diagnose") {
            let displays = Display.all()
            for display in displays {
                print("\(display.name): id=\(display.number), bounds=\(display.bounds), size=\(display.size.width)×\(display.size.height) mm")
            }
            let nodes = displays.map { ScreenNode(id: $0.id, bounds: $0.bounds, size: $0.size) }
            for link in Topology.links(nodes) {
                let a = displays.first { $0.id == link.first.id }!.name
                let b = displays.first { $0.id == link.second.id }!.name
                print("\(link.vertical ? "Vertical" : "Horizontal"): \(a) ↔ \(b)")
            }
            let saved = BridgeConfiguration.load(UserDefaults.standard.data(forKey: "configuration"))
            print("Corner protection: \(saved.corner) pt")
            let corners = HotCornerSupport.read(screens: nodes, cornerProtection: saved.corner)
            print(corners.summary)
            for target in corners.targets {
                print("Corner takeover: \(target.corner.rawValue) = \(CornerActions.name(target.action) ?? "?"), modifiers=\(target.modifiers)")
            }
            print("Accessibility: \(AXIsProcessTrusted())")
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
