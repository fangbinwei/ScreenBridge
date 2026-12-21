import AppKit
import SwiftUI
import BridgeCore

/// One guide drawn across a display: a row (or, for top/bottom neighbors, a column)
/// at a display-local coordinate.
struct GuideLine {
    let id: Int
    let vertical: Bool
    let position: Double
    /// A line of a seam the main display's lines cannot reach: drawn lighter.
    var secondary = false
    var color: Color { AlignmentGuides.colors[id % AlignmentGuides.colors.count] }
}

struct GuideCanvas: View {
    let lines: [GuideLine]
    var body: some View {
        Canvas { context, size in
            var badges: [CGRect] = []
            for line in lines {
                var path = Path()
                if line.vertical {
                    path.move(to: CGPoint(x: line.position, y: 0))
                    path.addLine(to: CGPoint(x: line.position, y: size.height))
                } else {
                    path.move(to: CGPoint(x: 0, y: line.position))
                    path.addLine(to: CGPoint(x: size.width, y: line.position))
                }
                // A dark halo keeps the line visible on light and dark content alike.
                context.opacity = line.secondary ? 0.55 : 1
                context.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 4)
                context.stroke(path, with: .color(line.color), lineWidth: 2)
                // Number both ends, next to whichever edge a neighbor is on: color
                // alone is not enough.
                let length = line.vertical ? size.height : size.width
                for along in [16, length - 16] {
                    // A very short seam crowds the guides against the corner.
                    let label = line.vertical
                        ? CGPoint(x: min(line.position + 12, size.width - 12), y: along)
                        : CGPoint(x: along, y: max(line.position - 12, 12))
                    let box = CGRect(x: label.x - 12, y: label.y - 12, width: 24, height: 24)
                    guard !badges.contains(where: { $0.intersects(box) }) else { continue }
                    badges.append(box)
                    Overlay.badge("\(line.id + 1)", color: line.color, at: label, in: &context)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Click-through overlay windows showing, across the whole arrangement, where rows of
/// the main display continue on every other display under the current settings. Where
/// a line looks straight across a gap, the landing there is right; adjust with the
/// offset or by moving a display in System Settings > Displays > Arrange.
final class AlignmentGuides {
    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    static let colors: [Color] = [.red, .orange, .green, .blue, .purple]

    func show(router: ScreenRouter, displays: [Display], main: String) {
        // Measured from each display's own edge in the router's arrangement, which may
        // be a candidate the displays have not moved to yet.
        let marks = router.localGuides(from: main, count: Self.colors.count)
        var shown = Set<CGDirectDisplayID>()
        for display in displays {
            guard let own = marks[display.id], !own.isEmpty, let screen = Overlay.screen(display.number) else { continue }
            let lines = own.map { mark in
                GuideLine(id: mark.index, vertical: mark.vertical, position: mark.position, secondary: mark.secondary)
            }
            shown.insert(display.number)
            let canvas = GuideCanvas(lines: lines)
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
