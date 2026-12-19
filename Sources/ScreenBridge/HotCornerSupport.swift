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
            : "\(layout.yielded.map(\.label).sorted().joined(separator: "、"))角由系统设置触发。"
        guard !targets.isEmpty else { return left.isEmpty ? "未设置触发角。" : left }
        let list = targets.map { "\($0.corner.label)（\(CornerActions.name($0.action) ?? "未知")）" }.joined(separator: "、")
        return "触发角：\(list)。" + left
    }
    static func read(screens: [ScreenNode], configuration: BridgeConfiguration,
                     system: [ScreenCorner: CornerSetting] = systemCorners()) -> Self {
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

    /// System Settings › Desktop & Dock › Hot Corners, as the Dock stores it.
    static func systemCorners() -> [ScreenCorner: CornerSetting] {
        let settings = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
        var result: [ScreenCorner: CornerSetting] = [:]
        for corner in ScreenCorner.allCases {
            let action = (settings["wvous-\(corner.rawValue)-corner"] as? NSNumber)?.intValue ?? 0
            guard action > 1 else { continue }
            let modifiers = (settings["wvous-\(corner.rawValue)-modifier"] as? NSNumber)?.uint64Value ?? 0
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
    /// Exposed corners set both here and in System Settings, with the system's action:
    /// the system fires them and this app's setting waits (HotCornerLayout.yielded). A
    /// covered corner is never one: the system ignores it.
    static func conflicts(screens: [ScreenNode], configuration: BridgeConfiguration,
                          system: [ScreenCorner: CornerSetting]) -> [ScreenCorner: String] {
        var result: [ScreenCorner: String] = [:]
        for corner in ScreenCorner.allCases {
            guard let own = configuration.corners?[corner.rawValue], own.action != 0,
                  let theirs = system[corner], !isCovered(corner, screens: screens) else { continue }
            result[corner] = CornerActions.name(theirs.action) ?? "动作 \(theirs.action)"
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
        switch self { case .topLeft: "左上"; case .topRight: "右上"; case .bottomLeft: "左下"; case .bottomRight: "右下" }
    }
}
