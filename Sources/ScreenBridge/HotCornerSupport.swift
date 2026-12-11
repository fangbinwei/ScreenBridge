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
        guard !targets.isEmpty else { return "原生触发角沿用系统设置。" }
        let list = targets.map { "\($0.corner.label)（\(CornerActions.name($0.action) ?? "未知")）" }.joined(separator: "、")
        return "已接管主屏被邻屏遮挡的触发角：\(list)。"
    }
    static func read(screens: [ScreenNode], cornerProtection: Double) -> Self {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        // Never protect a main display the router does not know about.
        guard screens.contains(where: { $0.bounds == bounds }) else { return Self(bounds: bounds, targets: []) }
        let neighbors = screens.map(\.bounds).filter { $0 != bounds }
        let settings = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
        let targets = ScreenCorner.allCases.compactMap { corner -> HotCornerTarget? in
            // Every action the user set on a corner that a neighbor covers is taken over,
            // as long as this app can perform it (see CornerActions).
            let action = (settings["wvous-\(corner.rawValue)-corner"] as? NSNumber)?.intValue ?? 0
            guard cornerProtection > 0, CornerActions.name(action) != nil,
                  corner.isCovered(in: bounds, by: neighbors) else { return nil }
            let modifiers = (settings["wvous-\(corner.rawValue)-modifier"] as? NSNumber)?.uint64Value ?? 0
            return HotCornerTarget(corner: corner, modifiers: modifiers, action: action)
        }
        return Self(bounds: bounds, targets: targets)
    }
    /// What each corner of the main display does, for the on-screen overview.
    enum CornerState: Equatable {
        case takenOver(String)          // covered corner whose action is performed here
        case native(String)             // exposed corner with a system action
        case coveredUnsupported(String) // covered corner with an action this app cannot perform
        case unset
    }
    static func overview(screens: [ScreenNode]) -> [(corner: ScreenCorner, state: CornerState)] {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let neighbors = screens.map(\.bounds).filter { $0 != bounds }
        let settings = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]
        return ScreenCorner.allCases.map { corner in
            let action = (settings["wvous-\(corner.rawValue)-corner"] as? NSNumber)?.intValue ?? 0
            guard action > 1 else { return (corner, .unset) }
            let name = CornerActions.name(action)
            guard corner.isCovered(in: bounds, by: neighbors) else { return (corner, .native(name ?? "动作 \(action)")) }
            return (corner, name.map { .takenOver($0) } ?? .coveredUnsupported("动作 \(action)"))
        }
    }
}

extension ScreenCorner {
    var label: String {
        switch self { case .topLeft: "左上"; case .topRight: "右上"; case .bottomLeft: "左下"; case .bottomRight: "右下" }
    }
}
