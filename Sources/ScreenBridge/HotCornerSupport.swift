import AppKit
import BridgeCore

/// The main display's hot corners as this app runs them. The actions come from this
/// app's own settings (BridgeConfiguration.corners), not from System Settings: a
/// covered corner is dead for the system anyway, and owning all four keeps one place
/// to configure them. System Settings is read to import once, and to step back from
/// an exposed corner the system fires itself (HotCornerLayout.yielded).
struct HotCornerSupport {
    let layout: HotCornerLayout
    var bounds: CGRect { layout.bounds }
    var targets: [HotCornerTarget] { layout.targets }
    init(bounds: CGRect, targets: [HotCornerTarget], neighbors: [CGRect] = [], system: Set<ScreenCorner> = []) {
        layout = HotCornerLayout(bounds: bounds, targets: targets, neighbors: neighbors, system: system)
    }
    func protectedCorners(previous: CGPoint, flags: UInt64) -> Set<ScreenCorner> {
        layout.protectedCorners(previous: previous, flags: flags)
    }
    var summary: String {
        let left = layout.yielded.isEmpty ? ""
            : tr("corners.handled", layout.yielded.map(\.label).sorted().joined(separator: tr("list.separator")))
        guard !targets.isEmpty else { return left.isEmpty ? tr("corners.none") : left }
        let list = targets.map { tr("corners.entry", $0.corner.label, CornerActions.name($0.action) ?? tr("action.unknown")) }.joined(separator: tr("list.separator"))
        return [tr("corners.summary", list), left].filter { !$0.isEmpty }.joined(separator: " ")
    }
    static func read(screens: [ScreenNode], configuration: BridgeConfiguration,
                     system: [ScreenCorner: CornerSetting]) -> Self {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        // Never act on a main display the router does not know about.
        guard screens.contains(where: { $0.bounds == bounds }) else { return Self(bounds: bounds, targets: []) }
        let targets = ScreenCorner.allCases.compactMap { corner -> HotCornerTarget? in
            guard let setting = configuration.corners?[corner.rawValue],
                  CornerActions.name(setting.action) != nil else { return nil }
            return HotCornerTarget(corner: corner, modifiers: setting.modifiers, action: setting.action)
        }
        return Self(bounds: bounds, targets: targets, neighbors: screens.map(\.bounds).filter { $0 != bounds },
                    system: Set(system.keys))
    }

    /// System Settings › Desktop & Dock › Hot Corners, as the Dock stores it. Only the
    /// eight keys are read: the Dock's whole domain carries every pinned item's bookmark.
    static func systemCorners() -> [ScreenCorner: CornerSetting] {
        let dock = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(dock)
        var result: [ScreenCorner: CornerSetting] = [:]
        for corner in ScreenCorner.allCases {
            let action = (CFPreferencesCopyAppValue("wvous-\(corner.rawValue)-corner" as CFString, dock) as? NSNumber)?.intValue ?? 0
            guard action > 1 else { continue }
            let modifiers = (CFPreferencesCopyAppValue("wvous-\(corner.rawValue)-modifier" as CFString, dock) as? NSNumber)?.uint64Value ?? 0
            result[corner] = CornerSetting(action: action, modifiers: modifiers)
        }
        return result
    }
    /// The first run keeps the user's habits: copy the system's supported corner actions.
    static func imported() -> [String: CornerSetting] {
        var corners: [String: CornerSetting] = [:]
        for (corner, setting) in systemCorners() where CornerActions.name(setting.action) != nil {
            corners[corner.rawValue] = setting
        }
        return corners
    }
    static func isCovered(_ corner: ScreenCorner, screens: [ScreenNode]) -> Bool {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        return corner.isCovered(in: bounds, by: screens.map(\.bounds).filter { $0 != bounds })
    }
    /// Exposed corners set both here and in System Settings, with how the system fires
    /// them (its modifier keys and action): the system does, and this app's setting
    /// waits (HotCornerLayout.yielded). A covered corner is never one: the system ignores it.
    static func conflicts(screens: [ScreenNode], configuration: BridgeConfiguration,
                          system: [ScreenCorner: CornerSetting]) -> [ScreenCorner: String] {
        var result: [ScreenCorner: String] = [:]
        for corner in ScreenCorner.allCases {
            // The same test read() applies: an action this app cannot name is not configured.
            guard let own = configuration.corners?[corner.rawValue], CornerActions.name(own.action) != nil,
                  let theirs = system[corner], !isCovered(corner, screens: screens) else { continue }
            // Only the four keys this app can name; other bits are not something to hold.
            let keys = HotCornerTarget.modifierLabel(theirs.modifiers)
            let action = CornerActions.name(theirs.action) ?? tr("action.other")
            result[corner] = keys.isEmpty ? action : tr("corners.hold", keys, action)
        }
        return result
    }

    /// What each corner does, for the on-screen overview.
    enum CornerState: Equatable {
        case covered(String)            // a neighbor covers it: protection band and trigger area
        case exposed(String)            // trigger area only
        case unset
    }
    static func overview(screens: [ScreenNode], configuration: BridgeConfiguration) -> [(corner: ScreenCorner, state: CornerState)] {
        ScreenCorner.allCases.map { corner in
            guard let setting = configuration.corners?[corner.rawValue],
                  let name = CornerActions.name(setting.action) else { return (corner, .unset) }
            return (corner, isCovered(corner, screens: screens) ? .covered(name) : .exposed(name))
        }
    }
}

extension ScreenCorner {
    var label: String {
        switch self { case .topLeft: tr("corner.topLeft"); case .topRight: tr("corner.topRight"); case .bottomLeft: tr("corner.bottomLeft"); case .bottomRight: tr("corner.bottomRight") }
    }
}
