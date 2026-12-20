import ApplicationServices
import BridgeCore

/// Every online display Quartz can name, asleep or not. One without a UUID is left out.
private func onlineDisplays() -> [(number: CGDirectDisplayID, id: String)] {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
    var numbers = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetOnlineDisplayList(count, &numbers, &count) == .success else { return [] }
    return numbers.prefix(Int(count)).compactMap { number in
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
        return (number, CFUUIDCreateString(nil, uuid)! as String)
    }
}

private func readArrangement() -> [ArrangedDisplay] {
    onlineDisplays().map { display in
        let mode = CGDisplayCopyDisplayMode(display.number).map {
            "\($0.pixelWidth)x\($0.pixelHeight)/\($0.width)x\($0.height)/\(Int(CGDisplayRotation(display.number)))"
        } ?? "?"
        return ArrangedDisplay(id: display.id, bounds: CGDisplayBounds(display.number),
                               main: CGDisplayIsMain(display.number) != 0,
                               mirrored: CGDisplayIsInMirrorSet(display.number) != 0, mode: mode)
    }.sorted { $0.id < $1.id }
}

/// The system's display arrangement: what System Settings' 排列 shows and changes.
final class SystemArranger: DisplayArranger {
    func read() -> [ArrangedDisplay] { readArrangement() }

    /// Moves displays in one transaction that the system keeps (as dragging them in
    /// System Settings does). The main display is never moved: it stays at the origin,
    /// and no other display is sent there.
    func write(_ origins: [String: CGPoint]) -> Bool {
        // Nothing to move: no transaction, so the system has nothing to react to.
        guard let points = ArrangementOrigins.whole(origins), !points.isEmpty else { return false }
        let online = onlineDisplays()
        // Moving a mirrored display's origin can take the mirror set apart.
        guard !online.contains(where: { CGDisplayIsInMirrorSet($0.number) != 0 }) else { return false }
        var targets: [(number: CGDirectDisplayID, x: Int32, y: Int32)] = []
        for (id, point) in points {
            guard let number = online.first(where: { $0.id == id })?.number, CGDisplayIsMain(number) == 0 else { return false }
            targets.append((number, point.x, point.y))
        }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        for target in targets {
            guard CGConfigureDisplayOrigin(config, target.number, target.x, target.y) == .success else {
                CGCancelDisplayConfiguration(config)
                return false
            }
        }
        // The configuration is no longer valid once this returns, whether it failed or
        // not. Cancelling it afterwards would free it a second time.
        return CGCompleteDisplayConfiguration(config, .permanently) == .success
    }
}

/// Reads the arrangement and never changes it: a rehearsal, where letting go of a
/// display shows what would happen and leaves the system alone.
final class RefusingArranger: DisplayArranger {
    func read() -> [ArrangedDisplay] { readArrangement() }
    func write(_ origins: [String: CGPoint]) -> Bool { false }
}
