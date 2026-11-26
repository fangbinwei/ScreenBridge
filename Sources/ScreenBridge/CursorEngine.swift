import AppKit
import ApplicationServices
import BridgeCore
import PointerTransport

/// All mutable event state lives on a dedicated run loop, away from SwiftUI.
final class CursorEngine {
    private var session: CursorSession?
    private var generation = UUID()
    var onFailure: ((String) -> Void)?
    var router: ScreenRouter? {
        didSet {
            if session != nil && !start() { onFailure?("无法重新启用鼠标监听。") }
        }
    }

    func start() -> Bool {
        stop()
        guard let router else { return false }
        let token = generation
        let corners = HotCornerSupport.read(screens: router.screens, cornerProtection: router.configuration.corner)
        let next = CursorSession(router: router, corners: corners, activateCorner: { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                HotCornerSupport.openMissionControl()
            }
        }) { [weak self] message in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.onFailure?(message)
            }
        }
        guard next.start() else { next.stop(); return false }
        session = next
        return true
    }

    func stop() {
        generation = UUID()
        session?.stop()
        session = nil
    }
}

private final class CursorSession {
    private let router: ScreenRouter
    private let failure: (String) -> Void
    private let activateCorner: () -> Void
    private let cornerSupport: HotCornerSupport
    private var hotCorners: HotCornerGate
    private var cornerBarrier: CornerBarrier
    private let lifecycle = NSLock()
    private var loop: CFRunLoop?
    private var tap: CFMachPort?
    private var stopping = false
    private var started = false
    // The fields below are used only on this session's run-loop thread.
    private var pointerConnection: UInt32 = 0
    private var pendingPlacement: (point: CGPoint, time: UInt64)?
    private var continuity = PointerContinuity()
    private let eventClock: PointerEventClock = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return PointerEventClock(numerator: timebase.numer, denominator: timebase.denom)
    }()
    private var convertedTimestamps = 0, unknownTimestamps = 0
    private var failed = false
    private var failureReason: String?
    private var barrierHolds = 0
    private var pointerPlacements = 0
    private var moves = 0, corrections = 0, holds = 0, discarded = 0
    private var maxCallbackMS = 0.0
    private var burstStart: UInt64 = 0
    private var burstCount = 0
    private var pressedButtons: UInt32 = 0

    init(router: ScreenRouter, corners: HotCornerSupport, activateCorner: @escaping () -> Void,
         failure: @escaping (String) -> Void) {
        self.router = router
        self.cornerSupport = corners
        self.hotCorners = HotCornerGate(bounds: corners.bounds, targets: corners.targets, radius: router.configuration.corner)
        self.cornerBarrier = CornerBarrier(bounds: corners.bounds, band: router.configuration.corner)
        self.activateCorner = activateCorner
        self.failure = failure
    }

    func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { self.run(ready: ready) }
        thread.name = "ScreenBridge pointer events"
        thread.qualityOfService = .userInteractive
        thread.start()
        guard ready.wait(timeout: .now() + 1) == .success else { stop(); return false }
        lifecycle.lock(); defer { lifecycle.unlock() }
        return started
    }

    func stop() {
        lifecycle.lock()
        stopping = true
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let loop {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { CFRunLoopStop(loop) }
            CFRunLoopWakeUp(loop)
        }
        lifecycle.unlock()
    }

    private func run(ready: DispatchSemaphore) {
        pointerConnection = SBPointerOpen()
        guard pointerConnection != 0 else { ready.signal(); return }
        defer { SBPointerClose(pointerConnection); pointerConnection = 0 }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<CursorSession>.fromOpaque(context).takeUnretainedValue().handle(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let runSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            ready.signal(); return
        }
        let currentLoop = CFRunLoopGetCurrent()!
        CFRunLoopAddSource(currentLoop, runSource, .commonModes)
        continuity = PointerContinuity(previous: CGEvent(source: nil)?.location)
        for number in 0..<32 {
            if let button = CGMouseButton(rawValue: UInt32(number)),
               CGEventSource.buttonState(.combinedSessionState, button: button) {
                pressedButtons |= UInt32(1) << number
            }
        }
        lifecycle.lock()
        tap = port; loop = currentLoop
        started = !stopping
        if started { CGEvent.tapEnable(tap: port, enable: true) }
        let shouldRun = started
        lifecycle.unlock()
        ready.signal()
        if shouldRun { CFRunLoopRun() }
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        CFRunLoopRemoveSource(currentLoop, runSource, .commonModes)
        lifecycle.lock(); tap = nil; loop = nil; lifecycle.unlock()
        saveDiagnostics()
    }

    private func fail(_ message: String) {
        guard !failed else { return }
        failed = true
        failureReason = message
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        failure(message)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let began = DispatchTime.now().uptimeNanoseconds
        defer { maxCallbackMS = max(maxCallbackMS, Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Explicitly stopping a tap can itself deliver a disabled notification.
            lifecycle.lock(); let isStopping = stopping; lifecycle.unlock()
            if !isStopping {
                fail(type == .tapDisabledByTimeout
                     ? "鼠标监听超时，已恢复正常鼠标移动。"
                     : "系统已停用鼠标监听，已恢复正常鼠标移动。")
            }
            return Unmanaged.passUnretained(event)
        }
        guard !failed else { return Unmanaged.passUnretained(event) }
        if let pending = pendingPlacement {
            if began - pending.time > 100_000_000 {
                pendingPlacement = nil
            } else if type == .mouseMoved,
                      abs(event.location.x - pending.point.x) < 0.5,
                      abs(event.location.y - pending.point.y) < 0.5 {
                pendingPlacement = nil
                continuity.observe(event.location)
                return Unmanaged.passUnretained(event)
            }
        }
        // Track buttons from the stream instead of querying WindowServer several
        // times on every high-frequency mouse movement.
        switch type {
        case .leftMouseDown: pressedButtons |= 1
        case .leftMouseUp: pressedButtons &= ~1
        case .rightMouseDown: pressedButtons |= 2
        case .rightMouseUp: pressedButtons &= ~2
        case .otherMouseDown, .otherMouseUp:
            let number = event.getIntegerValueField(.mouseEventButtonNumber)
            if (0..<32).contains(number) {
                let bit = UInt32(1) << number
                if type == .otherMouseDown { pressedButtons |= bit } else { pressedButtons &= ~bit }
            }
        default: break
        }
        // Dragging always belongs to macOS, including events queued during a crossing.
        guard type == .mouseMoved, pressedButtons == 0 else {
            cornerBarrier.clear()
            continuity = PointerContinuity(previous: event.location)
            return Unmanaged.passUnretained(event)
        }
        moves += 1
        let timestamp = eventClock.normalize(event.timestamp, now: began)
        if let timestamp {
            if timestamp != event.timestamp { convertedTimestamps += 1 }
        } else { unknownTimestamps += 1 }
        guard continuity.accepts(timestamp: timestamp ?? 0) else {
            discarded += 1
            return nil
        }
        let previous = continuity.previous
        let point = event.location
        continuity.observe(point)
        guard let previous else { return Unmanaged.passUnretained(event) }
        let delta = CGPoint(x: event.getDoubleValueField(.mouseEventDeltaX),
                            y: event.getDoubleValueField(.mouseEventDeltaY))
        if cornerBarrier.shouldBypass(point: point, delta: delta, escape: event.flags.contains(.maskShift)) {
            hotCorners.rearmIfAway(point: point)
            return Unmanaged.passUnretained(event)
        }
        let result: Crossing
        if let held = cornerBarrier.constrain(point) {
            result = .hold(held)
            barrierHolds += 1
        } else {
            result = router.cross(previous: previous, proposed: point, delta: delta,
                                  protectedCorners: cornerSupport.protectedCorners(previous: previous, flags: event.flags.rawValue))
        }
        let destination: CGPoint
        func enteredCorner(at point: CGPoint, pushed: Bool) -> Bool {
            if let corner = hotCorners.activation(previous: previous, point: point, flags: event.flags.rawValue, pushed: pushed) {
                cornerBarrier.arm(corner)
                return true
            }
            return false
        }
        switch result {
        case .none:
            if enteredCorner(at: point, pushed: false) { activateCorner() }
            return Unmanaged.passUnretained(event)
        case .move(let target):
            guard let screen = router.screens.first(where: { $0.bounds.contains(target) }),
                  let rounded = PointerDestination.rounded(target, in: screen.bounds) else {
                fail("跨屏落点不在目标屏内，已自动暂停。")
                return Unmanaged.passUnretained(event)
            }
            destination = rounded
            hotCorners.rearmIfAway(point: destination)
        case .hold(let boundary):
            let target = router.screens.first(where: { $0.bounds.contains(boundary) })
                .map { CornerStop.point(boundary, in: $0.bounds, clearance: min(24, router.configuration.corner / 2)) } ?? boundary
            holds += 1
            // Event coordinates and WindowServer's visible pointer are separate.
            // Synchronize the relative-input origin only for protected corners.
            // Ordinary crossings in protection-only mode pass through unchanged.
            // Ignore zero-delta positioning echoes to prevent a feedback loop.
            guard delta.x != 0 || delta.y != 0 else {
                continuity.observe(target)
                return nil
            }
            pendingPlacement = (target, began)
            guard SBPointerPlace(pointerConnection, target.x, target.y) == 0 else {
                fail("无法同步触发角指针位置，保护已暂停。")
                return Unmanaged.passUnretained(event)
            }
            pointerPlacements += 1
            continuity.observe(target)
            if enteredCorner(at: target, pushed: true) { activateCorner() }
            return nil

        }
        guard abs(destination.x - point.x) > 0.01 || abs(destination.y - point.y) > 0.01 else {
            return Unmanaged.passUnretained(event)
        }
        if began - burstStart > 100_000_000 { burstStart = began; burstCount = 0 }
        burstCount += 1
        if burstCount > 32 {
            fail("检测到连续反复跨屏，已自动暂停以恢复正常移动。")
            return Unmanaged.passUnretained(event)
        }
        // Move the real cursor and its relative-input origin together. Do not
        // wait for a second CGEvent, which used to discard fresh hardware input.
        guard SBPointerPlace(pointerConnection, destination.x, destination.y) == 0 else {
            fail("无法同步跨屏指针位置，已自动暂停。")
            return Unmanaged.passUnretained(event)
        }
        let completed = DispatchTime.now().uptimeNanoseconds
        pendingPlacement = (destination, completed)
        continuity.relocated(to: destination, at: completed)
        pointerPlacements += 1
        corrections += 1
        return nil
    }

    private func saveDiagnostics() {
        // Summary counts only; never record pointer coordinates or other input.
        let values: [String: Any] = ["version": "0.2.12", "mouseEvents": moves,
            "convertedTimestamps": convertedTimestamps, "unknownTimestamps": unknownTimestamps,
            "pointerPlacements": pointerPlacements,
            "tapLocation": "hid", "positionCorrection": router.configuration.correctCursor,
            "corrections": corrections, "holds": holds, "staleEvents": discarded,
            "maxCallbackMS": maxCallbackMS, "failed": failed,
            "cornerBarrierHolds": barrierHolds, "failureReason": failureReason ?? "",
            "endedAt": ISO8601DateFormatter().string(from: Date())]
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ScreenBridge")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: folder.appendingPathComponent("last-session.json"), options: .atomic)
        } catch { /* Diagnostics must never prevent stopping the event tap. */ }
    }
}
