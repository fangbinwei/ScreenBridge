// Renders Resources/AppIcon.icns: two displays, one in front of the other, on the
// macOS icon grid (824 pt body on a 1024 pt canvas). The artwork is this project's own
// drawing; Apple's SF Symbols may not be used in an app icon.
// Run: swiftc scripts/make-icon.swift -o .build/make-icon && .build/make-icon
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent(".build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
/// The artwork in a 100×100 box (y down), scaled into `rect`. At small pixel sizes the
/// frames get thicker, so they survive being a pixel or two wide.
func artwork(in rect: NSRect, pixels: Int) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let small = pixels <= 64
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: rect.width / 100, y: -rect.height / 100)
    context.setLineJoin(.round)
    func fill(_ path: CGPath, _ color: CGColor) {
        context.setFillColor(color); context.addPath(path); context.fillPath()
    }
    /// A display: a light frame around a blue picture; the one in front has a stand.
    func display(_ frame: CGRect, rim: CGFloat, shell: CGColor, glass: CGColor, stand: Bool) {
        if stand {
            fill(CGPath(rect: CGRect(x: frame.midX - 3.5, y: frame.maxY - 1, width: 7, height: 6), transform: nil), shell)
            fill(rounded(CGRect(x: frame.midX - 9, y: frame.maxY + 4, width: 18, height: small ? 5 : 4), 2), shell)
        }
        fill(rounded(frame, 5), shell)
        fill(rounded(frame.insetBy(dx: rim, dy: rim), max(1.5, 5 - rim)), glass)
    }
    display(CGRect(x: 6, y: 15, width: 56, height: 37), rim: small ? 4.5 : 3,
            shell: CGColor(gray: 1, alpha: 0.72), glass: CGColor(red: 0.36, green: 0.58, blue: 0.86, alpha: 1), stand: false)
    display(CGRect(x: 35, y: 38, width: 60, height: 40), rim: small ? 5 : 3.5,
            shell: .white, glass: CGColor(red: 0.18, green: 0.38, blue: 0.73, alpha: 1), stand: true)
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
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * scale, yRadius: 185 * scale)
    NSGradient(starting: NSColor(srgbRed: 0.26, green: 0.52, blue: 0.86, alpha: 1),
               ending: NSColor(srgbRed: 0.14, green: 0.24, blue: 0.65, alpha: 1))!.draw(in: shape, angle: -90)
    shape.addClip()
    artwork(in: body.insetBy(dx: 90 * scale, dy: 90 * scale), pixels: pixels)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try render(points * factor).write(to: iconset.appendingPathComponent(name))
    }
}
let output = root.appendingPathComponent("Resources/AppIcon.icns")
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try process.run(); process.waitUntilExit()
print(process.terminationStatus == 0 ? "Wrote \(output.path)" : "iconutil failed")
