import SwiftUI

/// A self-contained illustration. It has no access to the user's display settings.
struct CalibrationHelp: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var elapsed: TimeInterval = 0
    @State private var start: TimeInterval?
    private var playing: Bool { start != nil }

    private let steps = [
        (title: "help.drag", detail: "help.dragHint", still: 2.0),
        (title: "help.align", detail: "help.alignHint", still: 6.2),
        (title: "help.release", detail: "help.releaseHint", still: 10.0)
    ]
    private var step: Int { elapsed < 3 ? 0 : elapsed < 7 ? 1 : 2 }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(tr("help.title")).font(.headline)
                Spacer()
                if elapsed < 10 {
                    Button {
                        start = playing ? nil : ProcessInfo.processInfo.systemUptime - elapsed
                    } label: {
                        Label(tr(playing ? "help.pause" : "help.play"), systemImage: playing ? "pause.fill" : "play.fill")
                    }
                    .labelStyle(.iconOnly)
                }
                Button {
                    elapsed = 0
                    start = ProcessInfo.processInfo.systemUptime
                } label: {
                    Label(tr("help.replay"), systemImage: "arrow.counterclockwise")
                }
            }
            .controlSize(.small)

            Canvas { context, _ in
                CalibrationScene(time: elapsed).draw(in: &context)
            }
            .frame(width: 440, height: 318)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)

            Picker(tr("help.title"), selection: Binding(get: { step }, set: { index in
                start = nil
                elapsed = steps[index].still
            })) {
                ForEach(steps.indices, id: \.self) { index in
                    Text(tr(steps[index].title)).tag(index)
                }
            }
            .pickerStyle(.segmented).labelsHidden()

            Text(tr(steps[step].detail))
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 440)
        .padding(16)
        .onAppear {
            elapsed = reduceMotion ? steps[0].still : 0
            start = reduceMotion ? nil : ProcessInfo.processInfo.systemUptime
        }
        .onChange(of: reduceMotion) { reduced in
            if reduced { start = nil; elapsed = steps[step].still }
        }
        .task(id: start) {
            guard let origin = start else { return }
            while !Task.isCancelled && elapsed < 10 {
                do { try await Task.sleep(nanoseconds: 33_333_333) } catch { return }
                guard !Task.isCancelled else { return }
                elapsed = min(10, ProcessInfo.processInfo.systemUptime - origin)
            }
            if !Task.isCancelled { start = nil }
        }
    }
}

/// The upper displays stay on the desk. Moving the small display up in
/// Settings moves its numbered guides down on the real panel.
private struct CalibrationScene {
    let time: Double
    private let ink = Color(red: 0.09, green: 0.10, blue: 0.12)
    private let blue = Color(red: 0.19, green: 0.36, blue: 0.91)

    private func progress(_ start: Double, _ end: Double) -> CGFloat {
        let t = min(1, max(0, (time - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    func draw(in c: inout GraphicsContext) {
        let motion = progress(3.1, 5.6)
        let press = progress(1, 1.3) - progress(7.1, 7.4)
        let reveal = progress(1.2, 1.7) - progress(7.6, 8)
        // Only the model in Settings moves. Scale the same placement error in
        // opposite directions for the laptop's on-screen guides and its tile.
        let monitor = CGRect(x: 29, y: 43, width: 208, height: 107)
        let laptop = CGRect(x: 271, y: 15, width: 138, height: 101)
        let initialOffset: CGFloat = 44
        let error = initialOffset * (1 - motion)
        let scale: CGFloat = 0.65
        let mainTile = CGRect(x: 105, y: 223, width: monitor.width * scale, height: monitor.height * scale)
        let target = CGRect(x: mainTile.maxX + 6, y: mainTile.minY + (laptop.minY - monitor.minY) * scale,
                            width: laptop.width * scale, height: laptop.height * scale)
        let tile = target.offsetBy(dx: 0, dy: error * scale)
        let sky = Color(red: 0.67, green: 0.81, blue: 1)
        let gold = Color(red: 1, green: 0.86, blue: 0.46)
        let green = Color(red: 0.02, green: 0.63, blue: 0.39)

        func box(_ rect: CGRect, _ radius: CGFloat, _ color: Color, stroke: Color? = nil, width: CGFloat = 2) {
            let shape = Path(roundedRect: rect, cornerRadius: radius)
            c.fill(shape, with: .color(color))
            if let stroke { c.stroke(shape, with: .color(stroke), lineWidth: width) }
        }
        func line(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat, _ color: Color, _ width: CGFloat = 2) {
            var path = Path()
            path.move(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: endX, y: endY))
            c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        func symbol(_ name: String, x: CGFloat, y: CGFloat, color: Color, size: CGFloat) {
            c.draw(Text(Image(systemName: name)).font(.system(size: size, weight: .bold)).foregroundColor(color),
                   at: CGPoint(x: x, y: y))
        }
        func caption(_ key: String, icon: String, y: CGFloat, color: Color) {
            symbol(icon, x: 21, y: y, color: color, size: 12)
            c.draw(Text(tr(key)).font(.system(size: 12, weight: .semibold)).foregroundColor(color),
                   at: CGPoint(x: 34, y: y), anchor: .leading)
        }

        // Desk: the raised laptop and the monitor stay fixed throughout.
        box(CGRect(x: 0, y: 0, width: 440, height: 190), 0, Color(red: 0.99, green: 0.97, blue: 0.92))
        caption("help.desk", icon: "eye.fill", y: 18, color: ink.opacity(0.78))
        box(CGRect(x: 0, y: 176, width: 440, height: 14), 0, Color(red: 0.94, green: 0.79, blue: 0.61))
        line(0, 176, 440, 176, ink)
        line(24, 181, 84, 181, ink.opacity(0.32), 1)
        line(58, 185, 103, 185, ink.opacity(0.32), 1)
        line(350, 182, 407, 182, ink.opacity(0.32), 1)
        box(CGRect(x: 114, y: 152, width: 38, height: 18), 2, .white, stroke: ink)
        box(CGRect(x: 86, y: 169, width: 94, height: 7), 3, .white, stroke: ink)

        // Offset book spines and page edges make the height difference visible.
        box(CGRect(x: 269, y: 155, width: 139, height: 21), 5, Color(red: 1, green: 0.48, blue: 0.32), stroke: ink)
        box(CGRect(x: 280, y: 159, width: 127, height: 13), 2, .white, stroke: ink, width: 1.5)
        line(290, 164, 337, 164, ink.opacity(0.25), 1)
        line(312, 167, 390, 167, ink.opacity(0.25), 1)
        box(CGRect(x: 276, y: 134, width: 139, height: 21), 4, blue, stroke: ink)
        for x in [285.0, 290, 401, 406] { line(x, 136, x, 153, .white.opacity(0.85), 1.5) }
        line(317, 144, 368, 144, .white, 3)
        for screen in [monitor, laptop] {
            let bezel = screen.insetBy(dx: -7, dy: -7)
            box(bezel.offsetBy(dx: 3, dy: 2), 9, ink)
            box(bezel, 9, .white, stroke: ink, width: 2.6)
        }
        box(CGRect(x: 254, y: 124, width: 172, height: 10), 5, .white, stroke: ink, width: 2.5)
        line(327, 127, 353, 127, ink.opacity(0.5), 2)
        box(monitor, 4, sky)
        box(laptop, 4, gold)
        c.fill(Path(ellipseIn: CGRect(x: 356, y: 26, width: 25, height: 25)), with: .color(.white.opacity(0.85)))
        line(49, 58, 87, 58, .white.opacity(0.9), 6)
        line(61, 53, 74, 53, .white.opacity(0.9), 6)
        line(148, 65, 172, 65, .white.opacity(0.85), 5)
        for screen in [monitor, laptop] {
            var hill = Path()
            hill.move(to: CGPoint(x: screen.minX, y: screen.maxY - 21))
            hill.addCurve(to: CGPoint(x: screen.maxX, y: screen.maxY - 37),
                          control1: CGPoint(x: screen.midX, y: screen.maxY - 65),
                          control2: CGPoint(x: screen.midX, y: screen.maxY + 18))
            hill.addLine(to: CGPoint(x: screen.maxX, y: screen.maxY))
            hill.addLine(to: CGPoint(x: screen.minX, y: screen.maxY))
            var wallpaper = c
            wallpaper.clip(to: Path(roundedRect: screen, cornerRadius: 4))
            wallpaper.fill(hill, with: .color((screen == monitor ? blue : .orange).opacity(0.32)))
        }

        // Settings: flat tiles on a grid, with a dashed outline at the start of the drag.
        box(CGRect(x: 0, y: 190, width: 440, height: 128), 0, Color(red: 0.13, green: 0.16, blue: 0.22))
        var dots = Path()
        for y in stride(from: 204, to: 318, by: 14) {
            for x in stride(from: 10, to: 440, by: 14) where y > 222 || x > 100 {
                dots.addEllipse(in: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1.5, height: 1.5))
            }
        }
        c.fill(dots, with: .color(.white.opacity(0.15)))
        caption("help.settings", icon: "gearshape.fill", y: 209, color: .white.opacity(0.9))
        box(mainTile, 6, Color(red: 0.26, green: 0.31, blue: 0.4), stroke: sky, width: 1.5)
        line(mainTile.minX + 5, mainTile.minY + 5, mainTile.maxX - 5, mainTile.minY + 5, sky, 4)
        c.draw(Text(tr("corners.main")).font(.system(size: 12, weight: .medium)).foregroundColor(.white),
               at: CGPoint(x: mainTile.midX, y: mainTile.midY))
        if motion > 0 && press > 0 {
            let origin = target.offsetBy(dx: 0, dy: initialOffset * scale)
            c.stroke(Path(roundedRect: origin, cornerRadius: 6), with: .color(.white.opacity(0.45 * press)),
                     style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        }
        box(tile, 6, Color(red: 0.44, green: 0.36, blue: 0.21), stroke: gold, width: 1.5 + press)
        symbol("arrow.up.and.down", x: tile.minX + 20, y: tile.midY, color: gold, size: 15)
        if motion == 1 {
            symbol("checkmark.circle.fill", x: tile.maxX + 23, y: tile.midY, color: .mint, size: 21)
        } else {
            symbol("arrow.up", x: tile.maxX + 23, y: tile.midY, color: gold.opacity(1 - motion), size: 20)
        }

        if reveal > 0 {
            let colors = [Color.red, Color(red: 0.91, green: 0.46, blue: 0.02), green]
            for i in 0..<3 {
                let y = CGFloat(69 + i * 19)
                let otherY = y - error
                let color = colors[i].opacity(reveal)
                line(30, y, 236, y, color)
                line(272, otherY, 408, otherY, color)
                if motion == 1 {
                    for x in stride(from: 240, through: 268, by: 7) {
                        line(CGFloat(x), y, CGFloat(x + 3), y, color)
                    }
                }
                for point in [CGPoint(x: 220, y: y), CGPoint(x: 287, y: otherY)] {
                    box(CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18), 9, .white.opacity(reveal), stroke: color, width: 1.5)
                    c.draw(Text(String(i + 1)).font(.system(size: 12, weight: .bold)).foregroundColor(ink.opacity(reveal)), at: point)
                }
            }
        }

        let approach = progress(0, 1)
        let cross = progress(8.1, 9.8)
        let tip = time < 8 ? CGPoint(x: tile.midX + 95 * (1 - approach), y: tile.midY - 4 - 14 * (1 - approach))
                           : CGPoint(x: 106 + 248 * cross, y: 88)
        if time >= 8 {
            line(106, 88, tip.x, 88, blue, 2.5)
        } else if press > 0 {
            c.stroke(Path(ellipseIn: CGRect(x: tip.x - 11, y: tip.y - 11, width: 22, height: 22)),
                     with: .color(gold.opacity(press)), lineWidth: 2)
        }
        var pointer = c
        pointer.opacity = 1 - progress(7.5, 8) + progress(8, 8.1)
        pointer.translateBy(x: tip.x, y: tip.y)
        var path = Path()
        path.move(to: .zero)
        for p in [CGPoint(x: 1, y: 25), CGPoint(x: 7, y: 19), CGPoint(x: 12, y: 29),
                  CGPoint(x: 18, y: 26), CGPoint(x: 13, y: 16), CGPoint(x: 22, y: 15)] {
            path.addLine(to: p)
        }
        path.closeSubpath()
        pointer.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
        pointer.fill(path, with: .color(ink))
    }
}
