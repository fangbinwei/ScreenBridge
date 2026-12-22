import AppKit
import ApplicationServices
import IOKit.pwr_mgt
import BridgeCore

/// Performs a hot-corner action for a corner the system no longer handles because a
/// neighboring display covers it. Codes are the Dock's (com.apple.dock wvous-*-corner).
///
/// Public mechanisms are used where macOS has one. Desktop, Application Windows and
/// Lock Screen use non-public entry points (the Dock's notification call, the login
/// framework) that macOS itself uses; they are looked up at run time, so a future
/// macOS that removes them makes that action do nothing instead of crashing.
enum CornerActions {
    /// Offered in settings, in the order System Settings lists them.
    static let all = [2, 3, 4, 11, 12, 14, 5, 6, 10, 13]
    static func name(_ action: Int) -> String? {
        switch action {
        case 2: tr("action.missionControl")
        case 3: tr("action.windows")
        case 4: tr("action.desktop")
        case 5: tr("action.startSaver")
        case 6: tr("action.disableSaver")
        case 10: tr("action.sleep")
        case 11: tr("action.launchpad")
        case 12: tr("action.notifications")
        case 13: tr("action.lock")
        case 14: tr("action.note")
        default: nil
        }
    }

    /// Called on the main thread when the pointer enters a taken-over corner.
    static func perform(_ target: HotCornerTarget, in bounds: CGRect) {
        switch target.action {
        case 2: open("/System/Applications/Mission Control.app")
        case 3: dock("com.apple.expose.front.awake")
        case 4: dock("com.apple.showdesktop.awake")
        case 5: open("/System/Library/CoreServices/ScreenSaverEngine.app")
        case 6: ScreenSaverHold.shared.hold(while: target.corner, in: bounds)
        case 10: run("/usr/bin/pmset", ["displaysleepnow"])
        case 11:
            // macOS 26 replaced Launchpad with Apps; the hot corner opens Apps there.
            let apps = "/System/Applications/Apps.app"
            open(FileManager.default.fileExists(atPath: apps) ? apps : "/System/Applications/Launchpad.app")
        case 12: notificationCenter()
        case 13: lockScreen()
        case 14: quickNote()
        default: break
        }
    }

    private static func open(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
    }

    private static func run(_ tool: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try? process.run()
    }

    private typealias DockNotify = @convention(c) (CFString, Int32) -> Void
    private static let dockNotify: DockNotify? = {
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let symbol = dlsym(handle, "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(symbol, to: DockNotify.self)
    }()
    private static func dock(_ notification: String) { dockNotify?(notification as CFString, 0) }

    private typealias LockNow = @convention(c) () -> Int32
    private static func lockScreen() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return }
        _ = unsafeBitCast(symbol, to: LockNow.self)()
    }

    /// Notification Center opens from the clock in the menu bar (Control Center owns it).
    private static func notificationCenter() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first
        else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXExtrasMenuBarAttribute as CFString, &bar) == .success,
              let menuBar = bar else { return }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return }
        for item in items {
            var identifier: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &identifier)
            if (identifier as? String)?.contains("clock") == true {
                AXUIElementPerformAction(item, kAXPressAction as CFString)
                return
            }
        }
    }

    /// Quick Note's system shortcut: Globe (fn) + Q.
    private static func quickNote() {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let key = CGEvent(keyboardEventSource: source, virtualKey: 12, keyDown: down) else { continue }
            key.flags = .maskSecondaryFn
            key.post(tap: .cghidEventTap)
        }
    }
}

/// "Disable Screen Saver": while the pointer stays in the corner, the screen saver and
/// display sleep do not start; leaving the corner ends it.
final class ScreenSaverHold {
    static let shared = ScreenSaverHold()
    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?
    /// The corner the pointer is resting in, while the assertion is held, and the main
    /// display it belongs to.
    private var holding: ScreenCorner?
    private var heldBounds = CGRect.zero

    /// Settings or displays changed: the hold ends unless the corner it came from still
    /// asks for it on the same main display.
    func release(unlessHeldBy corners: Set<ScreenCorner>, in bounds: CGRect) {
        if let holding, !corners.contains(holding) || bounds != heldBounds { release() }
    }

    func hold(while corner: ScreenCorner, in bounds: CGRect) {
        holding = corner
        heldBounds = bounds
        if assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "ScreenBridge: hot corner Disable Screen Saver" as CFString, &assertion)
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            let point = CGEvent(source: nil)?.location ?? .zero
            let corner = corner.point(in: bounds)
            // Same rearm distance as the trigger latch: well outside the corner.
            if abs(point.x - corner.x) > 64 || abs(point.y - corner.y) > 64 { self?.release() }
        }
    }

    func release() {
        timer?.invalidate(); timer = nil
        holding = nil
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
    }
}
