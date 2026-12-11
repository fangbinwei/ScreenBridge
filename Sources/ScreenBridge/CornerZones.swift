import AppKit
import SwiftUI
import BridgeCore

/// Draws the taken-over hot corners of the main display: the protection band (a
/// crossing there is held at the edge) and, inside it, the trigger area (Mission
/// Control opens). Shown while the sliders move, or while the user keeps it on.
struct CornerZonesCanvas: View {
    let corners: [ScreenCorner]
    let band: Double
    let trigger: Double
    var body: some View {
        Canvas { context, size in
            let reach = min(trigger, band)
            for corner in corners {
                let right = corner == .topRight || corner == .bottomRight
                let bottom = corner == .bottomLeft || corner == .bottomRight
                func square(_ side: Double) -> CGRect {
                    CGRect(x: right ? size.width - side : 0, y: bottom ? size.height - side : 0, width: side, height: side)
                }
                // Labels sit beside the band, toward the inside of the screen.
                let x = right ? size.width - max(band, reach) - 10 : max(band, reach) + 10
                let anchor = UnitPoint(x: right ? 1 : 0, y: 0.5)
                let firstY = bottom ? size.height - 40 : 18
                guard band > 0 else {
                    Overlay.badge("保护已关闭 · 交给系统", color: .gray, at: CGPoint(x: right ? size.width - 10 : 10, y: firstY),
                                  anchor: anchor, in: &context)
                    continue
                }
                let protection = Path(square(band))
                context.fill(protection, with: .color(.orange.opacity(0.22)))
                context.stroke(protection, with: .color(.orange), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                context.fill(Path(square(reach)), with: .color(.red))
                Overlay.badge("保护区域 \(Int(band.rounded())) pt", color: .orange, at: CGPoint(x: x, y: firstY),
                              anchor: anchor, in: &context)
                Overlay.badge("触发区域 \(Int(reach.rounded())) pt", color: .red,
                              at: CGPoint(x: x, y: firstY + (bottom ? -26 : 26)), anchor: anchor, in: &context)
            }
        }
        .ignoresSafeArea()
    }
}

final class CornerZones {
    private var window: NSWindow?

    func show(corners: [ScreenCorner], band: Double, trigger: Double) {
        guard !corners.isEmpty, let screen = Overlay.screen(CGMainDisplayID()) else { return hide() }
        let canvas = CornerZonesCanvas(corners: corners, band: band, trigger: trigger)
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
