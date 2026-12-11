import AppKit
import BridgeCore

struct HotCornerSupport {
    let bounds: CGRect
    let targets: [HotCornerTarget]
    func protectedCorners(previous: CGPoint, flags: UInt64) -> Set<ScreenCorner> {
        guard bounds.contains(previous) else { return [] }
        return Set(targets.filter { $0.matches(flags: flags) }.map(\.corner))
    }
    var summary: String {
        targets.isEmpty ? "原生触发角沿用系统设置。" : "已接管主屏被邻屏遮挡的调度中心触发角。"
    }
    static func read(screens: [ScreenNode], cornerProtection: Double) -> Self {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        // Never protect a main display the router does not know about.
        guard screens.contains(where: { $0.bounds == bounds }) else { return Self(bounds: bounds, targets: []) }
        let neighbors = screens.map(\.bounds).filter { $0 != bounds }
        let settings = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
        let targets = ScreenCorner.allCases.compactMap { corner -> HotCornerTarget? in
            // Only the user's existing Mission Control action is supported. Other
            // actions (lock, sleep, etc.) must never be silently substituted.
            guard cornerProtection > 0,
                  (settings["wvous-\(corner.rawValue)-corner"] as? NSNumber)?.intValue == 2,
                  corner.isCovered(in: bounds, by: neighbors) else { return nil }
            let modifiers = (settings["wvous-\(corner.rawValue)-modifier"] as? NSNumber)?.uint64Value ?? 0
            return HotCornerTarget(corner: corner, modifiers: modifiers)
        }
        return Self(bounds: bounds, targets: targets)
    }
    /// What each corner of the main display does, for the on-screen overview.
    enum CornerState: Equatable {
        case takenOver                 // covered Mission Control corner handled here
        case native(String)            // exposed corner with a system action
        case coveredUnsupported(String) // covered corner whose action this app does not take over
        case unset
    }
    static func overview(screens: [ScreenNode]) -> [(corner: ScreenCorner, state: CornerState)] {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let neighbors = screens.map(\.bounds).filter { $0 != bounds }
        let settings = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
        return ScreenCorner.allCases.map { corner in
            let action = (settings["wvous-\(corner.rawValue)-corner"] as? NSNumber)?.intValue ?? 0
            guard let name = actionNames[action] else { return (corner, .unset) }
            guard corner.isCovered(in: bounds, by: neighbors) else { return (corner, .native(name)) }
            return (corner, action == 2 ? .takenOver : .coveredUnsupported(name))
        }
    }
    /// System Settings › Desktop & Dock › Hot Corners actions (com.apple.dock wvous-*-corner).
    private static let actionNames: [Int: String] = [
        2: "调度中心", 3: "应用程序窗口", 4: "桌面", 5: "启动屏幕保护程序", 6: "停用屏幕保护程序",
        7: "Dashboard", 10: "显示器进入睡眠", 11: "启动台", 12: "通知中心", 13: "锁定屏幕", 14: "快速备忘录"
    ]
    static func openMissionControl() {
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
