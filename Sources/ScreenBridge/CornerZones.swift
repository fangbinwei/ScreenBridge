import AppKit
import SwiftUI
import BridgeCore

/// Draws all four corners of the main display as this app runs them: a covered corner
/// shows its protection band (a crossing there is held at the edge) and trigger area,
/// an exposed one only its trigger area. A corner System Settings also uses is flagged.
/// Shown while the sliders move, or while the user keeps it on.
struct CornerZonesCanvas: View {
    let corners: [(corner: ScreenCorner, state: HotCornerSupport.CornerState)]
    let band: Double
    let trigger: Double
    let conflicts: [ScreenCorner: String]
    var body: some View {
        Canvas { context, size in
            for (corner, state) in corners {
                let right = corner == .topRight || corner == .bottomRight
                let bottom = corner == .bottomLeft || corner == .bottomRight
                func square(_ side: Double) -> CGRect {
                    CGRect(x: right ? size.width - side : 0, y: bottom ? size.height - side : 0, width: side, height: side)
                }
                let anchor = UnitPoint(x: right ? 1 : 0, y: 0.5)
                let step: Double = bottom ? -26 : 26
                var y = bottom ? size.height - 40 : 18
                func badge(_ text: String, _ color: Color, beside width: Double) {
                    Overlay.badge(text, color: color, at: CGPoint(x: right ? size.width - width - 10 : width + 10, y: y),
                                  anchor: anchor, in: &context)
                    y += step
                }
                switch state {
                case .unset:
                    badge("未设置", .gray, beside: 0)
                case .exposed(let action):
                    context.fill(Path(square(trigger)), with: .color(.red))
                    badge("\(action) · 触发区域 \(Int(trigger.rounded())) pt", .red, beside: trigger)
                case .covered(let action):
                    let wall = band > 0 ? band : 0
                    if wall > 0 {
                        let protection = Path(square(wall))
                        context.fill(protection, with: .color(.orange.opacity(0.22)))
                        context.stroke(protection, with: .color(.orange), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    }
                    context.fill(Path(square(trigger)), with: .color(.red))
                    let beside = max(wall, trigger)
                    badge(wall > 0 ? "\(action) · 保护区域 \(Int(wall.rounded())) pt" : "\(action) · 保护已关闭，可能滑到邻屏",
                          wall > 0 ? .orange : .gray, beside: beside)
                    badge("触发区域 \(Int(trigger.rounded())) pt", .red, beside: beside)
                }
                if let system = conflicts[corner] {
                    badge("⚠ 系统也设了「\(system)」，会触发两次", .purple, beside: 0)
                }
            }
        }
        .ignoresSafeArea()
    }
}

final class CornerZones {
    private var window: NSWindow?

    func show(corners: [(corner: ScreenCorner, state: HotCornerSupport.CornerState)], band: Double, trigger: Double,
              conflicts: [ScreenCorner: String]) {
        guard !corners.isEmpty, let screen = Overlay.screen(CGMainDisplayID()) else { return hide() }
        let canvas = CornerZonesCanvas(corners: corners, band: band, trigger: trigger, conflicts: conflicts)
        if let window, let host = window.contentView as? NSHostingView<CornerZonesCanvas> {
            host.rootView = canvas
            window.setFrame(screen.frame, display: true)
        } else {
            window = Overlay.window(on: screen, showing: canvas)
        }
    }

    func hide() {
        window?.orderOut(nil)
        window = nil
    }
}
