// Temporary, bounded live runner for the exact app engine. Does not launch at login.
import AppKit
import ApplicationServices
import BridgeCore
@main enum EngineHarness {
    static func main() {
        guard CommandLine.arguments.contains("--live-engine"), AXIsProcessTrusted() else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { exit(2) }
        let screens = ids.prefix(Int(count)).map { id -> ScreenNode in
            let size = CGDisplayScreenSize(id)
            return ScreenNode(id: String(id), bounds: CGDisplayBounds(id), size: .init(width: size.width, height: size.height))
        }
        var config = BridgeConfiguration(); config.corner = 48; config.correctCursor = CommandLine.arguments.contains("--correct")
        let engine = CursorEngine(); engine.router = ScreenRouter(screens: screens, configuration: config)
        engine.onFailure = { reason in print("FAILED: \(reason)"); engine.stop(); exit(1) }
        guard engine.start() else { print("Engine unavailable"); exit(2) }
        let main = CGDisplayBounds(CGMainDisplayID())
        guard let first = screens.first(where: { $0.bounds == main }),
              let second = screens.first(where: {
                  abs($0.bounds.minX - main.maxX) < 0.01 &&
                  $0.bounds.contains(CGPoint(x: main.maxX + 1, y: main.minY + main.height * 0.3))
              }) else { engine.stop(); print("Fixture requires a display to the right of the main display"); exit(2) }
        let facts: [String: Any] = ["ready": true, "correctCursor": config.correctCursor,
            "mainY": main.minY, "mainHeight": main.height, "mainHeightMM": first.size.height,
            "rightY": second.bounds.minY, "rightHeight": second.bounds.height, "rightHeightMM": second.size.height]
        print(String(decoding: try! JSONSerialization.data(withJSONObject: facts, options: .sortedKeys), as: UTF8.self))
        fflush(stdout)
        var stopping = false
        func finish() {
            guard !stopping else { return }; stopping = true
            let stoppedAt = Date()
            engine.stop()
            let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ScreenBridge/last-session.json")
            Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { timer in
                if let attrs = try? FileManager.default.attributesOfItem(atPath: log.path),
                   let modified = attrs[.modificationDate] as? Date, modified >= stoppedAt,
                   let data = try? Data(contentsOf: log),
                   let object = try? JSONSerialization.jsonObject(with: data),
                   let compact = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys) {
                    print("SESSION " + String(decoding: compact, as: UTF8.self)); fflush(stdout)
                    timer.invalidate(); exit(0)
                }
                if Date().timeIntervalSince(stoppedAt) > 2 { timer.invalidate(); exit(3) }
            }
        }
        signal(SIGTERM, SIG_IGN)
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termination.setEventHandler { finish() }; termination.resume()
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { finish() }
        withExtendedLifetime((engine, termination)) { app.run() }
    }
}
