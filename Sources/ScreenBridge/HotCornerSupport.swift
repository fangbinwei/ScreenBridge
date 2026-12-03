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
    static func openMissionControl() {
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
