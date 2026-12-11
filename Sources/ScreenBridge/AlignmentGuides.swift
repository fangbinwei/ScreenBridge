import AppKit
import SwiftUI
import BridgeCore

/// One guide drawn across a display, at a display-local coordinate along the shared
/// edge (y for left/right neighbors, x for top/bottom neighbors).
struct GuideLine: Identifiable {
    let id: Int
    let position: Double
    let color: Color
}

struct GuideCanvas: View {
    let vertical: Bool
    /// True on the first (left/top) display: its edge-facing end is the far end.
    let labelAtEnd: Bool
    let lines: [GuideLine]
    var body: some View {
        Canvas { context, size in
            for line in lines {
                var path = Path()
                if vertical {
                    path.move(to: CGPoint(x: line.position, y: 0))
                    path.addLine(to: CGPoint(x: line.position, y: size.height))
                } else {
                    path.move(to: CGPoint(x: 0, y: line.position))
                    path.addLine(to: CGPoint(x: size.width, y: line.position))
                }
                // A dark halo keeps the line visible on light and dark content alike.
                context.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 4)
                context.stroke(path, with: .color(line.color), lineWidth: 2)
                // Number each pair next to the shared edge: color alone is not enough.
                let along = labelAtEnd ? (vertical ? size.height : size.width) - 16 : 16
                let label = vertical ? CGPoint(x: line.position + 12, y: along) : CGPoint(x: along, y: line.position - 12)
                Overlay.badge("\(line.id + 1)", color: line.color, at: label, in: &context)
            }
        }
        .ignoresSafeArea()
    }
}

/// Click-through overlay windows that show where rows of one display continue on its
/// neighbor under the current calibration. When the lines look straight across the
/// gap, the landing is right; adjust with 微调 or by moving a display in System
/// Settings > Displays > Arrange (the automatic alignment follows the arrangement).
final class AlignmentGuides {
    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    private static let colors: [Color] = [.red, .green, .blue]

    func show(link: ScreenLink, router: ScreenRouter, displays: [Display]) {
        var lines: [String: [GuideLine]] = [link.first.id: [], link.second.id: []]
        for (index, fraction) in [0.25, 0.5, 0.75].enumerated() {
            let tangent = link.firstStart + link.firstSpan * fraction
            guard let counterpart = router.counterpart(of: tangent, on: link) else { continue }
            let color = Self.colors[index]
            lines[link.first.id]?.append(GuideLine(id: index, position: tangent - link.firstStart, color: color))
            lines[link.second.id]?.append(GuideLine(id: index, position: counterpart - link.secondStart, color: color))
        }
        var shown = Set<CGDirectDisplayID>()
        for display in displays {
            guard let guides = lines[display.id],
                  let screen = Overlay.screen(display.number) else { continue }
            shown.insert(display.number)
            let canvas = GuideCanvas(vertical: link.vertical, labelAtEnd: display.id == link.first.id, lines: guides)
            if let window = windows[display.number], let host = window.contentView as? NSHostingView<GuideCanvas> {
                host.rootView = canvas
                window.setFrame(screen.frame, display: true)
            } else {
                windows[display.number] = Overlay.window(on: screen, showing: canvas)
            }
        }
        for (number, window) in windows where !shown.contains(number) {
            window.orderOut(nil)
            windows[number] = nil
        }
    }

    func hide() {
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

}

/// Shared pieces of the click-through overlays (alignment guides, corner areas).
enum Overlay {
    static func screen(_ number: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == number
        }
    }

    /// A transparent window covering `screen` that never intercepts a click.
    static func window<Content: View>(on screen: NSScreen, showing content: Content) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        return window
    }

    /// A small readable label on any background.
    static func badge(_ text: String, color: Color, at point: CGPoint, anchor: UnitPoint = .center,
                      in context: inout GraphicsContext) {
        let resolved = context.resolve(Text(text).font(.system(size: 13, weight: .semibold)).foregroundColor(.white))
        let size = resolved.measure(in: CGSize(width: 400, height: 40))
        let box = CGRect(x: point.x - size.width * anchor.x - 6, y: point.y - size.height * anchor.y - 3,
                         width: size.width + 12, height: size.height + 6)
        context.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(color.opacity(0.9)))
        context.draw(resolved, in: box.insetBy(dx: 6, dy: 3))
    }
}
