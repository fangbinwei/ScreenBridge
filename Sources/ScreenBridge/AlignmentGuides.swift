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
                  let screen = NSScreen.screens.first(where: { Self.number(of: $0) == display.number }) else { continue }
            shown.insert(display.number)
            let canvas = GuideCanvas(vertical: link.vertical, lines: guides)
            if let window = windows[display.number], let host = window.contentView as? NSHostingView<GuideCanvas> {
                host.rootView = canvas
                window.setFrame(screen.frame, display: true)
            } else {
                windows[display.number] = Self.window(on: screen, showing: canvas)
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

    private static func number(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private static func window(on screen: NSScreen, showing canvas: GuideCanvas) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true          // never intercept a click
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: canvas)
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        return window
    }
}
