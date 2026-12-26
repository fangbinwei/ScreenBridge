// Renders Resources/AppIcon.icns: two displays, one in front of the other, on the
// macOS icon grid (824 pt body on a 1024 pt canvas). The artwork is this project's own
// drawing; Apple's SF Symbols may not be used in an app icon.
// Run: swiftc scripts/make-icon.swift -o .build/make-icon && .build/make-icon
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let dev = CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--dev"
guard dev || CommandLine.arguments.count == 1 else { exit(2) }
let iconset = root.appendingPathComponent(".build/\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

func color(_ rgb: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(rgb >> 16) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

let ink = color(0x17191e)
let paper = color(0xfffaf0)

/// The same 46 × 40 drawing as the website's brandmark. Use a little more
/// of the tile for the two smallest sizes so their bezels stay legible.
func artwork(in body: CGRect, pixels: Int, context: CGContext) {
    let small = pixels <= 32
    let unit = body.width * (small ? 0.88 : 0.82) / 46
    context.saveGState()
    context.translateBy(x: body.midX - 23 * unit, y: body.midY + 20 * unit)
    context.scaleBy(x: unit, y: -unit)
    context.setLineWidth(pixels == 16 ? 3.8 : small ? 2.9 : 2.6)
    context.setStrokeColor(ink)
    context.setLineJoin(.round)
    context.setLineCap(.round)

    func display(_ frame: CGRect, radius: CGFloat, glass: CGColor, foot: CGFloat) {
        let base = frame.maxY + (pixels == 16 ? 5 : 4)
        context.move(to: CGPoint(x: frame.midX, y: frame.maxY))
        context.addLine(to: CGPoint(x: frame.midX, y: base))
        context.move(to: CGPoint(x: frame.midX - foot, y: base))
        context.addLine(to: CGPoint(x: frame.midX + foot, y: base))
        context.strokePath()
        context.setFillColor(glass)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.drawPath(using: .fillStroke)
    }
    display(CGRect(x: 2, y: 3, width: 31, height: 23), radius: 5, glass: color(0x315ce9), foot: 7)
    display(CGRect(x: 18, y: 14, width: 25, height: 19), radius: 4, glass: color(0xffcf4c), foot: 5.5)
    context.restoreGState()
}

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 1024
    let body = NSRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
    let context = NSGraphicsContext.current!.cgContext
    let shape = CGPath(roundedRect: body, cornerWidth: 185 * scale, cornerHeight: 185 * scale, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 15 * scale,
                      color: ink.copy(alpha: 0.17))
    context.setFillColor(paper)
    context.addPath(shape)
    context.fillPath()
    context.restoreGState()
    context.setStrokeColor(ink.copy(alpha: 0.08)!)
    context.setLineWidth(7 * scale)
    context.addPath(shape)
    context.strokePath()
    artwork(in: body, pixels: pixels, context: context)
    if dev {
        let small = pixels < 32
        let badge = NSRect(x: (small ? 570 : 424) * scale, y: 58 * scale,
                           width: (small ? 388 : 534) * scale, height: (small ? 368 : 285) * scale)
        context.addPath(CGPath(roundedRect: badge, cornerWidth: 85 * scale,
                               cornerHeight: 85 * scale, transform: nil))
        context.setFillColor(CGColor(srgbRed: 0.85, green: 0.20, blue: 0.13, alpha: 1))
        context.setStrokeColor(paper)
        context.setLineWidth(28 * scale)
        context.drawPath(using: .fillStroke)
        let label = NSAttributedString(string: small ? "D" : "DEV", attributes: [
            .font: NSFont.systemFont(ofSize: (small ? 292 : 201) * scale, weight: .black),
            .foregroundColor: NSColor.white
        ])
        label.draw(at: NSPoint(x: badge.midX - label.size().width / 2,
                               y: badge.midY - label.size().height / 2))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try render(points * factor).write(to: iconset.appendingPathComponent(name))
    }
}
let output = dev ? URL(fileURLWithPath: CommandLine.arguments[2])
                 : root.appendingPathComponent("Resources/AppIcon.icns")
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try process.run(); process.waitUntilExit()
guard process.terminationStatus == 0 else { exit(process.terminationStatus) }
print("Wrote \(output.path)")
