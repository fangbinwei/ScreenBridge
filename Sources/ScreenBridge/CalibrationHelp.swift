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
            .frame(width: 440, height: 258)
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
        let laptopY = 221 - 13 * motion
        let sky = Color(red: 0.71, green: 0.84, blue: 1)
        let gold = Color(red: 1, green: 0.87, blue: 0.48)
        let green = Color(red: 0.04, green: 0.57, blue: 0.34)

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

        box(CGRect(x: 0, y: 0, width: 440, height: 258), 0, Color(red: 0.98, green: 0.97, blue: 0.94))
        // The same white bezels, black outlines and hard shadows as the website.
        line(0, 160, 440, 160, ink.opacity(0.3), 1)
        box(CGRect(x: 115, y: 141, width: 36, height: 18), 2, .white, stroke: ink)
        line(98, 159, 168, 159, ink, 3)
        for rect in [CGRect(x: 22, y: 16, width: 222, height: 128),
                     CGRect(x: 264, y: 39, width: 152, height: 106)] {
            box(rect.offsetBy(dx: 3, dy: 3), 9, ink)
            box(rect, 9, .white, stroke: ink, width: 2.6)
        }
        box(CGRect(x: 254, y: 146, width: 172, height: 10), 5, .white, stroke: ink, width: 2.5)
        box(CGRect(x: 29, y: 23, width: 208, height: 114), 4, sky)
        box(CGRect(x: 271, y: 46, width: 138, height: 92), 4, gold)
        c.fill(Path(ellipseIn: CGRect(x: 59, y: 36, width: 26, height: 26)), with: .color(.white.opacity(0.85)))
        for (x, y, width) in [(123.0, 45.0, 41.0), (170, 57, 22)] {
            line(x, y, x + width, y, .white.opacity(0.76), 5)
        }
        // The miniature arrangement has its own drag handle, separate from the actual screens.
        box(CGRect(x: 107, y: 171, width: 226, height: 78), 10, .white, stroke: ink.opacity(0.3), width: 1.4)
        box(CGRect(x: 120, y: 175, width: 104, height: 56), 5, sky, stroke: ink)
        box(CGRect(x: 232, y: laptopY - 22, width: 70, height: 44), 5, gold,
            stroke: press > 0 ? blue : ink, width: 2 + press)
        symbol("arrow.up.and.down", x: 249, y: laptopY, color: ink, size: 14)
        symbol("gearshape.fill", x: 172, y: 203, color: ink.opacity(0.55), size: 17)
        if motion == 1 {
            symbol("checkmark.circle.fill", x: 317, y: 208, color: green, size: 19)
        }

        if reveal > 0 {
            let colors = [Color.red, Color(red: 0.91, green: 0.46, blue: 0.02), green]
            for i in 0..<3 {
                let y = CGFloat(82 + i * 22)
                let otherY = y - 26 * (1 - motion)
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
        let tip = time < 8 ? CGPoint(x: 344 - 74 * approach, y: laptopY - 3 - 10 * (1 - approach))
                           : CGPoint(x: 106 + 248 * cross, y: 104)
        if time >= 8 {
            line(106, 104, tip.x, 104, blue, 2.5)
        } else if press > 0 {
            c.stroke(Path(ellipseIn: CGRect(x: tip.x - 11, y: tip.y - 11, width: 22, height: 22)),
                     with: .color(blue.opacity(press)), lineWidth: 2)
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
