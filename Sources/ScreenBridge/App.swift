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
    /// The size came from the display's own EDID, not macOS's rougher estimate.
    var sizeFromEDID = false
    /// macOS reported no size at all, so this one is a stand-in (300 mm tall).
    var sizeGuessed = false
    /// Good enough to convert with: the display's own data, or a system reading that is
    /// real, in range and shaped like the pixels. Anything else needs the user's number.
    var sizeTrusted: Bool { sizeFromEDID || (!sizeGuessed && size.valid && sizePlausible) }
    /// The size's shape matches the pixels (pixels are square), so it is plausible.
    var sizePlausible: Bool {
        guard bounds.width > 0, bounds.height > 0, size.height > 0 else { return false }
        return abs((size.width / size.height) / (bounds.width / bounds.height) - 1) <= 0.02
    }
    var heightMM: Double { size.height }
    /// nil for a square display, which has no orientation to follow.
    var landscape: Bool? { bounds.width == bounds.height ? nil : bounds.width > bounds.height }
    var label: String { "\(name) · \(Int(bounds.width))×\(Int(bounds.height))" }
    static func all() -> [Display] {
        let edids = DisplayEDID.all()
        return NSScreen.screens.compactMap { screen -> Display? in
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
            if let edid = DisplayEDID.info(for: number, in: edids)?.size(forPixelWidth: bounds.width, height: bounds.height) {
                return Display(id: id, number: number, name: screen.localizedName, bounds: bounds, size: edid, sizeFromEDID: true)
            }
            return Display(id: id, number: number, name: screen.localizedName,
                           bounds: bounds, size: PhysicalSize(width: width > 0 ? width : 300 * bounds.width / bounds.height,
                                                            height: height > 0 ? height : 300),
                           sizeGuessed: width <= 0 || height <= 0)
        }.sorted { $0.bounds.minX == $1.bounds.minX ? $0.bounds.minY < $1.bounds.minY : $0.bounds.minX < $1.bounds.minX }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private var window: NSWindow!
    private lazy var updates = UpdateChecker(defaults: model.defaults, rehearsal: model.rehearsal)
    private let model: Model
    private let confirmDiscard: () -> Bool
    private let terminateForHandoff: () -> Void

    override convenience init() {
        let rehearsal = CommandLine.arguments.contains("--dry-arrange")
        let model = Model(arranger: rehearsal ? RefusingArranger() : SystemArranger(), rehearsal: rehearsal,
                          defaults: .standard, diagnostics: DiagnosticLog())
        self.init(model: model, confirmDiscard: {
            let alert = NSAlert()
            alert.messageText = tr("debug.saveFailed")
            alert.addButton(withTitle: tr("button.cancel"))
            alert.addButton(withTitle: tr("debug.discard"))
            return alert.runModal() == .alertSecondButtonReturn
        }, terminateForHandoff: {
            if NSApp.modalWindow != nil { NSApp.abortModal() }
            NSApp.terminate(nil)
        })
    }

    init(model: Model, confirmDiscard: @escaping () -> Bool, terminateForHandoff: @escaping () -> Void) {
        self.model = model
        self.confirmDiscard = confirmDiscard
        self.terminateForHandoff = terminateForHandoff
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = mainMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: AppEdition.name)
        model.stateChanged = { [weak self] in self?.refreshMenu() }
        updates.onAvailabilityChange = { [weak self] in self?.refreshMenu() }
        updates.onInstallerClosed = { [weak self] in
            guard let self, self.window?.isVisible != true else { return }
            self.leaveForeground()
        }
        refreshMenu()
        if !model.rehearsal { updates.checkIfDue() }
        // Launched at login with protection already resumed: stay in the menu bar.
        if model.needsAttention { openSettings(general: !model.trusted) }
    }
    private func refreshMenu() {
        let menu = NSMenu()
        let state = NSMenuItem(title: model.enabled ? "● \(model.runningStatus)" : model.waitingForDisplays ? tr("menu.wait") : tr("menu.paused"), action: nil, keyEquivalent: "")
        menu.addItem(state)
        add(menu, tr("menu.settings"), #selector(showSettings), ",")
        let enable = model.trusted ? tr("menu.enable") : tr("menu.enableWithAccess")
        add(menu, model.enabled || model.waitingForDisplays ? tr("menu.pause") : enable, #selector(toggle), "")
        if model.recordingDiagnostics {
            add(menu, tr("debug.menu"), #selector(stopDebugging), "")
        }
        menu.addItem(.separator())
        let update = updates.menuUpdate
        if let version = update {
            add(menu, tr("menu.updateAvailable", version.number), #selector(showUpdates), "")
        } else if updates.canCheck {
            add(menu, tr("menu.checkUpdates"), #selector(checkUpdates), "")
        }
        add(menu, tr("menu.quit"), #selector(quit), "q")
        item.menu = menu
        var badge = AppEdition.isDev ? "DEV" : (update == nil ? "" : "•")
        var description = update.map { AppEdition.name + ", " + tr("updates.available", $0.number) } ?? AppEdition.name
        if model.recordingDiagnostics {
            badge = AppEdition.isDev ? "DEV REC" : "REC"
            description += ", " + tr("debug.active")
        }
        item.button?.title = badge
        item.button?.imagePosition = badge.isEmpty ? .imageOnly : .imageLeading
        item.button?.toolTip = description
        item.button?.setAccessibilityLabel(description)
        item.button?.appearsDisabled = !model.enabled
        item.isVisible = model.showMenuBarIcon
    }
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self; menu.addItem(entry)
    }
    /// Shown while the settings window makes the app a regular app (Dock icon, menu bar).
    private func mainMenu() -> NSMenu {
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            entry.submenu = menu
            return entry
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ target: AnyObject? = nil,
                  modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.keyEquivalentModifierMask = modifiers
            entry.target = target
            return entry
        }
        let main = NSMenu()
        var appItems = [item(tr("menu.about"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "")]
        if updates.canCheck {
            appItems.append(item(tr("menu.checkUpdates"), #selector(checkUpdates), "", self))
        }
        main.addItem(submenu(AppEdition.name, appItems + [
            .separator(),
            item(tr("menu.settings"), #selector(showSettings), ",", self),
            .separator(),
            item(tr("menu.hide"), #selector(NSApplication.hide(_:)), "h"),
            item(tr("menu.quit"), #selector(quit), "q", self)
        ]))
        main.addItem(submenu(tr("menu.edit"), [
            item(tr("menu.undo"), Selector(("undo:")), "z"),
            item(tr("menu.redo"), Selector(("redo:")), "z", modifiers: [.command, .shift]),
            .separator(),
            item(tr("menu.cut"), #selector(NSText.cut(_:)), "x"),
            item(tr("menu.copy"), #selector(NSText.copy(_:)), "c"),
            item(tr("menu.paste"), #selector(NSText.paste(_:)), "v"),
            item(tr("menu.selectAll"), #selector(NSText.selectAll(_:)), "a")
        ]))
        main.addItem(submenu(tr("menu.window"), [
            item(tr("menu.minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(tr("menu.close"), #selector(NSWindow.performClose(_:)), "w")
        ]))
        return main
    }
    @objc private func checkUpdates() {
        showUpdates()
        updates.checkNow(recording: model.diagnosticRecording)
    }
    @objc private func showUpdates() {
        if updates.status == .installing {
            NSApp.activate(ignoringOtherApps: true)
            updates.reviewUpdate()
        } else {
            openSettings(general: true)
        }
    }
    @objc func showSettings() { openSettings(general: false) }
    private func openSettings(general: Bool) {
        if window == nil {
            let tabs = SettingsTabs(model: model, updates: updates)
            window = tabs.makeWindow(visibleFrame: NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 760))
            window.center()
            NotificationCenter.default.addObserver(self, selector: #selector(settingsWillClose(_:)),
                                                    name: NSWindow.willCloseNotification, object: window)
        } else if !window.isVisible {
            fitSettingsToScreen()
        }
        // Select the destination before recording visible hints. Checking for
        // updates must not dismiss the introduction on a previously selected tab.
        if general { (window.contentViewController as? SettingsTabs)?.selectedTabViewItemIndex = 0 }
        if !window.isVisible { model.settingsOpened() }
        // A Dock icon (and ⌘-Tab entry) only while the settings window is open.
        if !NSApp.isActive, let front = NSWorkspace.shared.frontmostApplication, front != .current {
            previousApp = front
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if window?.isVisible == true { fitSettingsToScreen() }
    }
    private func fitSettingsToScreen() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        SettingsTabs.fit(window, to: screen.visibleFrame)
    }
    @objc private func settingsWillClose(_ notification: Notification) {
        model.showCornerZones = false
        model.sizesRequested = false
        model.showsOffsetCalibration = false
        model.settingsClosed()
        leaveForeground()
    }
    /// The app that was in front before settings opened; it gets the focus back.
    private var previousApp: NSRunningApplication?
    /// Back to a menu-bar-only app. Dropping the Dock icon while still the active app
    /// blanks the menu bar for a moment before another app takes it. So give the
    /// focus back first, then drop the icon. (NSApp.hide does not hand the focus over
    /// on macOS 27; the app stays "in front" with no windows.)
    private func leaveForeground() {
        guard updates.status != .installing else { return }
        guard NSApp.isActive, let previous = previousApp, !previous.isTerminated else {
            NSApp.setActivationPolicy(.accessory)
            return
        }
        previous.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.window?.isVisible != true, self.updates.status != .installing else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }
    @objc func toggle() { model.toggle() }
    @objc private func stopDebugging() {
        guard model.recordingDiagnostics else { return }
        do {
            let file = try model.saveDiagnostics()
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } catch {
            openSettings(general: true)
            let alert = NSAlert()
            alert.messageText = tr("debug.saveFailed")
            alert.beginSheetModal(for: window)
        }
    }
    @objc func quit() { NSApp.terminate(nil) }
    private var handingOffToRelease = false
    func yieldToRelease() {
        guard !handingOffToRelease else { return }
        // Older releases don't take the session lock. Stop routing immediately,
        // even when the log can't be saved or a quit dialog is already open.
        handingOffToRelease = true
        model.cancelArrangement()
        model.pause()
        terminateForHandoff()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let mayQuit = model.saveDiagnosticsBeforeQuit {
            if handingOffToRelease { return true }
            return confirmDiscard() || handingOffToRelease
        }
        guard mayQuit else { return .terminateCancel }
        model.cancelArrangement()
        model.pause()
        // A display write already submitted to macOS must finish or roll back
        // before another instance takes ownership of the pointer.
        guard model.arranging else { return .terminateNow }
        let timer = Timer(timeInterval: 0.1, target: self, selector: #selector(finishQuit(_:)),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        return .terminateLater
    }
    @objc private func finishQuit(_ timer: Timer) {
        guard !model.arranging else { return }
        timer.invalidate()
        NSApp.reply(toApplicationShouldTerminate: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if updates.status == .installing { showUpdates() } else { showSettings() }
        return true
    }
}

@main
enum ScreenBridgeApp {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--diagnose") {
            let displays = Display.all()
            for display in displays {
                print("\(display.name): id=\(display.number), bounds=\(display.bounds), size=\(display.size.width)×\(display.size.height) mm")
            }
            for display in SystemArranger().read() {
                print("Arrangement: \(display.id) origin=(\(Int(display.bounds.minX)), \(Int(display.bounds.minY))) main=\(display.main) mirrored=\(display.mirrored) mode=\(display.mode)")
            }
            let nodes = displays.map { ScreenNode(id: $0.id, bounds: $0.bounds, size: $0.size) }
            for link in Topology.links(nodes) {
                let a = displays.first { $0.id == link.first.id }!.name
                let b = displays.first { $0.id == link.second.id }!.name
                print("\(link.vertical ? "Vertical" : "Horizontal"): \(a) ↔ \(b)")
            }
            let saved = BridgeConfiguration.load(UserDefaults.standard.data(forKey: "configuration"))
            print("Corner protection: \(saved.corner) pt")
            let corners = HotCornerSupport.read(screens: nodes, configuration: saved, system: HotCornerSupport.systemCorners())
            print(corners.summary)
            for target in corners.targets {
                print("Corner takeover: \(target.corner.rawValue) = \(CornerActions.name(target.action) ?? "?"), modifiers=\(target.modifiers)")
            }
            // A shell may have Accessibility access even if the Finder-launched
            // app does not. Report the GUI's actual mouse tap separately.
            print("Accessibility (diagnostic process only): \(AXIsProcessTrusted())")
            print("Running app mouse tracking: \(TrackingDiagnostic.current())")
            return
        }
        guard let session = SessionLock() else {
            fputs("Another ScreenBridge session is active or the session lock is unavailable.\n", stderr)
            exit(1)
        }
        // Published versions through 0.5.0 predate the shared lock. Give those
        // copies priority if opened directly while a developer session is running.
        var observer: NSKeyValueObservation?
        if AppEdition.isDev {
            // Menu bar apps can be missing from didLaunchApplicationNotification.
            observer = NSWorkspace.shared.observe(\.runningApplications) { workspace, _ in
                guard workspace.runningApplications.contains(where: {
                    $0.bundleIdentifier == AppEdition.releaseID && !$0.isTerminated
                }) else { return }
                DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.yieldToRelease() }
            }
            guard NSRunningApplication.runningApplications(withBundleIdentifier: AppEdition.releaseID).isEmpty else {
                fputs("Quit ScreenBridge first or use scripts/dev.command.\n", stderr)
                exit(1)
            }
            if !CommandLine.arguments.contains("--dry-arrange") {
                let saved = UserDefaults.standard.persistentDomain(forName: AppEdition.releaseID)
                AppEdition.seedCalibration(into: .standard, from: saved?["configuration"] as? Data)
            }
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime((session, observer, delegate)) { app.run() }
    }
}

enum TrackingDiagnostic: String {
    case active, inactive, unavailable
    case notRunning = "not running"

    static func current() -> String {
        guard let id = Bundle.main.bundleIdentifier else { return unavailable.rawValue }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter {
            !$0.isTerminated && $0.processIdentifier != getpid() && $0.bundleURL?.path == Bundle.main.bundleURL.path
        }
        guard !apps.isEmpty else { return notRunning.rawValue }
        guard apps.count == 1, let app = apps.first, app.isFinishedLaunching else { return unavailable.rawValue }
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success else { return unavailable.rawValue }
        var taps = Array(repeating: CGEventTapInformation(), count: Int(count) + 1)
        guard CGGetEventTapList(UInt32(taps.count), &taps, &count) == .success,
              count <= taps.count else { return unavailable.rawValue }
        return status(for: app.processIdentifier, taps: taps.prefix(Int(count))).rawValue
    }

    static func status(for pid: pid_t, taps: ArraySlice<CGEventTapInformation>) -> Self {
        let mouseMoved = CGEventMask(1) << CGEventType.mouseMoved.rawValue
        return taps.contains { $0.tappingProcess == pid && $0.enabled && $0.eventsOfInterest & mouseMoved != 0 }
            ? .active : .inactive
    }
}

/// The window owns its size. Each pane scrolls independently inside that frame.
final class SettingsTabs: NSTabViewController {
    private let model: Model
    private let navigation = SettingsToolbar()

    init(model: Model, updates: UpdateChecker) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        tabStyle = .unspecified
        transitionOptions = []
        canPropagateSelectedChildViewControllerTitle = false
        title = AppEdition.name
        func pane<Content: View>(_ title: String, _ symbol: String, _ content: Content) -> NSTabViewItem {
            let host = NSHostingController(rootView: content)
            host.sizingOptions = []
            host.title = title
            let item = NSTabViewItem(viewController: host)
            item.label = title
            navigation.choices.append(.init(title: title, symbol: symbol))
            return item
        }
        let last = model.defaults.integer(forKey: "settingsPane")
        addTabViewItem(pane(tr("tab.general"), "gearshape", GeneralPane(model: model, updates: updates)))
        addTabViewItem(pane(tr("tab.displays"), "display.2", CrossingPane(model: model)))
        addTabViewItem(pane(tr("tab.corners"), "rectangle.dashed", CornersPane(model: model)))
        selectedTabViewItemIndex = tabViewItems.indices.contains(last) ? last : 0
        model.crossingVisible = selectedTabViewItemIndex == 1
        navigation.selected = selectedTabViewItemIndex
        navigation.select = { [weak self] index in
            guard let self, self.selectedTabViewItemIndex != index else { return }
            self.selectedTabViewItemIndex = index
        }
    }

    func makeWindow(visibleFrame: NSRect) -> NSWindow {
        let window = NSWindow(contentViewController: self)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.title = AppEdition.name
        let toolbar = NSToolbar(identifier: "ScreenBridge.settings")
        toolbar.delegate = navigation
        if #available(macOS 15, *) { toolbar.allowsDisplayModeCustomization = false }
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifier = SettingsToolbar.identifier
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        Self.fit(window, to: visibleFrame)
        return window
    }

    /// A retained window may reopen on a different display. Its size depends only
    /// on that display and the title bar, never on which pane is selected.
    static func fit(_ window: NSWindow, to visibleFrame: NSRect) {
        let old = window.frame
        let titleBarHeight = old.height - window.contentLayoutRect.height
        let available = visibleFrame.insetBy(dx: 12, dy: 12)
        guard available.width > 0, available.height > titleBarHeight else { return }
        let width = min(720, available.width)
        let height = min(612 + titleBarHeight, available.height)
        if old.size == NSSize(width: width, height: height), visibleFrame.contains(old) { return }
        let x = min(max(old.minX, available.minX), available.maxX - width)
        let y = min(max(old.maxY - height, available.minY), available.maxY - height)
        window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: window.isVisible)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        navigation.selected = selectedTabViewItemIndex
        model.crossingVisible = selectedTabViewItemIndex == 1
        model.defaults.set(selectedTabViewItemIndex, forKey: "settingsPane")
        releaseFirstField()
    }
    /// A pane must not open with a number field already being edited: AppKit gives the
    /// first field the keyboard, and a stray key would then change a setting.
    private func releaseFirstField() {
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.view.window, window.firstResponder is NSTextView else { return }
            window.makeFirstResponder(nil)
        }
    }
    override func viewDidAppear() {
        super.viewDidAppear()
        releaseFirstField()
    }
}

/// Separate from NSTabViewController's automatic per-pane toolbar items.
@MainActor
private final class SettingsToolbar: NSObject, NSToolbarDelegate {
    static let identifier = NSToolbarItem.Identifier("ScreenBridge.panes")
    private weak var selector: NSHostingView<PaneSelector>?
    var choices: [PaneSelector.Choice] = []
    var select: (Int) -> Void = { _ in }
    var selected = 0 {
        didSet { selector?.rootView.selected = selected }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.identifier]
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.identifier, .flexibleSpace]
    }
    @objc private func selectPane(_ sender: NSMenuItem) {
        select(sender.tag)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard identifier == Self.identifier else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = AppEdition.name
        let control = NSHostingView(rootView: PaneSelector(items: choices, selected: selected, select: select))
        control.setFrameSize(control.fittingSize)
        selector = control
        item.view = control
        // The whole selector can move into the overflow menu on a narrow screen.
        let menu = NSMenu(title: item.label)
        for (index, choice) in choices.enumerated() {
            let entry = menu.addItem(withTitle: choice.title, action: #selector(selectPane(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
        }
        let fallback = NSMenuItem(title: item.label, action: nil, keyEquivalent: "")
        fallback.submenu = menu
        item.menuFormRepresentation = fallback
        item.autovalidates = false
        return item
    }
}

/// A single row in the title bar. The tab controller still owns selection,
/// focus changes, and the lifetime of each pane.
private struct PaneSelector: View {
    struct Choice {
        let title: String
        let symbol: String
    }
    let items: [Choice]
    var selected: Int
    let select: (Int) -> Void
    @State private var hovered: Int?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { index in
                let active = selected == index
                Button {
                    select(index)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: items[index].symbol)
                            .accessibilityHidden(true)
                        Text(items[index].title)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(active ? .accentColor : Color(nsColor: .labelColor).opacity(0.76))
                    .padding(.horizontal, 14)
                    .frame(minWidth: 80, minHeight: 30)
                    .background {
                        if active {
                            Capsule().fill(Color(nsColor: .controlBackgroundColor))
                                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                        } else if hovered == index {
                            Capsule().fill(Color(nsColor: .labelColor).opacity(0.06))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hovered = index } else if hovered == index { hovered = nil }
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .fixedSize()
        .background(Color(nsColor: .labelColor).opacity(0.055), in: Capsule())
    }
}
