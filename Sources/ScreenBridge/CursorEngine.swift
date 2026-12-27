import AppKit
import ApplicationServices
import BridgeCore
import PointerTransport

/// All mutable event state lives on a dedicated run loop, away from SwiftUI.
final class CursorEngine {
    private var session: CursorSession?
    let diagnostics: DiagnosticLog

    init(diagnostics: DiagnosticLog = DiagnosticLog()) {
        self.diagnostics = diagnostics
    }

    /// Starting while paused records the next session too. The tap keeps running
    /// when the user starts or stops collecting counters.
    @discardableResult
    func beginDiagnostics() -> Bool {
        guard let recording = diagnostics.begin() else { return false }
        session?.setRecording(recording)
        return true
    }

    @discardableResult
    func finishDiagnostics() throws -> URL {
        let file = try diagnostics.finish()
        session?.setRecording(nil)
        return file
    }

    private var generation = UUID()
    // A synchronous refusal can end passthrough before a queued action runs.
    private(set) var cornerEpoch: UInt64 = 0
    func acceptsCorner(from epoch: UInt64) -> Bool {
        !passthrough && epoch == cornerEpoch
    }
    var onFailure: ((String) -> Void)?
    /// System Settings' hot corners as the model last read them, so the engine and the
    /// settings window always describe the same state. Set before `router`.
    var systemCorners: [ScreenCorner: CornerSetting] = [:]
    var router: ScreenRouter? {
        didSet {
            // Hand a running session its new configuration on its own thread instead
            // of tearing down the tap for every settings change. Paused: nothing to do.
            guard let session, let router else { return }
            let corners = HotCornerSupport.read(screens: router.screens, configuration: router.configuration, system: systemCorners)
            if !session.update(router: router, corners: corners) && !start() { onFailure?(tr("engine.restart")) }
        }
    }

    /// True while the display arrangement is being changed: pointer events pass untouched
    /// and corner actions already queued are dropped. Only proceed with a write if the event
    /// thread confirms that it has finished any placement in time.
    private(set) var passthrough = false
    func setPassthrough(_ on: Bool) -> Bool {
        guard passthrough != on else { return true }
        passthrough = on
        if on { cornerEpoch &+= 1 }
        return session?.passthrough(on, epoch: cornerEpoch) ?? true
    }

    func start() -> Bool {
        stop()
        guard let router else { return false }
        let token = generation
        let corners = HotCornerSupport.read(screens: router.screens, configuration: router.configuration, system: systemCorners)
        let next = CursorSession(router: router, corners: corners, passthrough: passthrough, epoch: cornerEpoch,
                                 recording: diagnostics.current,
                                 activateCorner: { [weak self] target, bounds, epoch in
            DispatchQueue.main.async {
                guard let self, self.generation == token, self.acceptsCorner(from: epoch) else { return }
                CornerActions.perform(target, in: bounds)
            }
        }) { [weak self] message in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.onFailure?(message)
            }
        }
        guard next.start() else {
            next.stop()
            diagnostics.current?.record { $0.failed = true; $0.failureReason = tr("status.failed") }
            return false
        }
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
    // Replaced only on the run-loop thread (see update).
    private var router: ScreenRouter
    private let failure: (String) -> Void
    private let activateCorner: (HotCornerTarget, CGRect, UInt64) -> Void
    private var cornerSupport: HotCornerSupport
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
    /// Every event passes untouched: the display arrangement is being changed.
    private var passing: Bool
    private var cornerEpoch: UInt64
    private var continuity = PointerContinuity()
    private let eventClock: PointerEventClock = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return PointerEventClock(numerator: timebase.numer, denominator: timebase.denom)
    }()
    private var recording: DiagnosticLog.Recording?
    private var failed = false
    private var edgeResistance = EdgeResistance()
    private var burstStart: UInt64 = 0
    private var burstCount = 0
    private var pressedButtons: UInt32 = 0
    private var timeoutTimes: [CFAbsoluteTime] = []

    /// `passthrough` is the starting state: the tap is enabled before `start()` returns,
    /// so a session started during a display write must never route an event.
    init(router: ScreenRouter, corners: HotCornerSupport, passthrough: Bool, epoch: UInt64,
         recording: DiagnosticLog.Recording?,
         activateCorner: @escaping (HotCornerTarget, CGRect, UInt64) -> Void, failure: @escaping (String) -> Void) {
        self.router = router
        self.recording = recording
        self.passing = passthrough
        self.cornerEpoch = epoch
        self.cornerSupport = corners
        self.hotCorners = HotCornerGate(bounds: corners.bounds, targets: corners.targets,
                                    radius: max(router.configuration.corner, router.configuration.trigger),
                                    reach: router.configuration.trigger)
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

    func setRecording(_ value: DiagnosticLog.Recording?) {
        lifecycle.lock(); defer { lifecycle.unlock() }
        guard let loop, !stopping else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            recording = value
            markTracking()
        }
        CFRunLoopWakeUp(loop)
    }

    private func markTracking() {
        recording?.record {
            $0.trackingSessions += 1
            $0.positionCorrection = router.configuration.correctCursor
        }
    }

    /// Apply a new configuration on the event thread. Returns false when the
    /// session is not running, so the caller can start a fresh one.
    func update(router: ScreenRouter, corners: HotCornerSupport) -> Bool {
        lifecycle.lock(); defer { lifecycle.unlock() }
        guard let loop, !stopping else { return false }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            guard !failed else { return }
            // Keep the one-activation latch and an active barrier when the corner
            // setup is unchanged (most settings edits), so a pointer resting in the
            // corner does not toggle Mission Control again.
            let sameCorners = corners.bounds == cornerSupport.bounds
                && corners.layout.covered == cornerSupport.layout.covered
                && corners.targets.map { "\($0.corner.rawValue):\($0.modifiers):\($0.action)" }
                    == cornerSupport.targets.map { "\($0.corner.rawValue):\($0.modifiers):\($0.action)" }
                && router.configuration.corner == self.router.configuration.corner
                && router.configuration.trigger == self.router.configuration.trigger
            // A barrier in use survives a change elsewhere (another corner handed to the
            // system, a display plugged in on the other side): same display, same band,
            // its own corner (held, or being let go of) still covered and set as it was.
            let before = cornerSupport.targets
            let keepBarrier = corners.bounds == cornerSupport.bounds
                && router.configuration.corner == self.router.configuration.corner
                && (cornerBarrier.engaged.map { engaged in
                    guard corners.layout.covered.contains(engaged),
                          let now = corners.targets.first(where: { $0.corner == engaged }),
                          let was = before.first(where: { $0.corner == engaged }) else { return false }
                    return now.modifiers == was.modifiers && now.action == was.action
                } ?? true)
            self.router = router
            cornerSupport = corners
            if !sameCorners {
                var gate = HotCornerGate(bounds: corners.bounds, targets: corners.targets,
                                         radius: max(router.configuration.corner, router.configuration.trigger),
                                         reach: router.configuration.trigger)
                // A corner the pointer rests in must not fire again because another one changed.
                gate.keepLatches(of: hotCorners)
                hotCorners = gate
                if !keepBarrier { cornerBarrier = CornerBarrier(bounds: corners.bounds, band: router.configuration.corner) }
            }
            resetMotionState()
            recording?.record {
                $0.configurationUpdates += 1
                $0.positionCorrection = router.configuration.correctCursor
            }
        }
        CFRunLoopWakeUp(loop)
        return true
    }

    /// Stop routing (true) or take it up again (false) on the event thread. Waits for
    /// the switch, half a second at most, so the caller knows no placement is under way.
    func passthrough(_ on: Bool, epoch: UInt64) -> Bool {
        let switched = DispatchSemaphore(value: 0)
        lifecycle.lock()
        guard let loop, !stopping else { lifecycle.unlock(); return false }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            passing = on
            cornerEpoch = epoch
            pendingPlacement = nil
            // A held corner must not pull the pointer back once the write is over. The
            // latches of corners that fired stay, so a resting pointer does not fire again.
            if on { cornerBarrier.clear() } else { resetMotionState() }
            switched.signal()
        }
        CFRunLoopWakeUp(loop)
        lifecycle.unlock()
        return switched.wait(timeout: .now() + 0.5) == .success
    }

    /// Forget a placement or burst that may describe a previous layout or a lost
    /// stretch of input. Restart from where the pointer really is, so the next
    /// move is still routed instead of passing through unchecked.
    private func resetMotionState() {
        continuity = PointerContinuity(previous: CGEvent(source: nil)?.location)
        pendingPlacement = nil
        burstCount = 0
        // A push counted against an edge of the old layout, or before lost input, is over.
        edgeResistance.reset()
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
        if shouldRun {
            markTracking()
            CFRunLoopRun()
        }
        // Unpublish first so stop() and update() never touch an invalidated port.
        lifecycle.lock(); tap = nil; loop = nil; lifecycle.unlock()
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        CFRunLoopRemoveSource(currentLoop, runSource, .commonModes)
    }

    /// A busy system can disable the tap once in a while; turn it back on. Give up
    /// only when it keeps happening. Wall-clock time keeps counting across sleep.
    private func recoverFromTimeout() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        // A backward clock step must not pin old entries in the window.
        timeoutTimes = timeoutTimes.filter { (0..<60).contains(now - $0) } + [now]
        guard timeoutTimes.count <= 3, let tap else { return false }
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { return false }
        // The notification's own location is not a real pointer position.
        resetMotionState()
        recording?.record { $0.timeoutRecoveries += 1 }
        return true
    }

    private func fail(_ message: String) {
        guard !failed else { return }
        failed = true
        recording?.record { $0.failed = true; $0.failureReason = message }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        failure(message)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let began = DispatchTime.now().uptimeNanoseconds
        defer {
            recording?.record {
                $0.maxCallbackMS = max($0.maxCallbackMS, Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
            }
        }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Explicitly stopping a tap can itself deliver a disabled notification.
            lifecycle.lock(); let isStopping = stopping; lifecycle.unlock()
            if !isStopping && !failed {
                if type == .tapDisabledByTimeout && recoverFromTimeout() { return Unmanaged.passUnretained(event) }
                fail(type == .tapDisabledByTimeout
                     ? tr("engine.timeout")
                     : tr("engine.stopped"))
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
        // The arrangement is moving under the pointer: nothing is routed, held or fired.
        if passing {
            continuity = PointerContinuity(previous: event.location)
            return Unmanaged.passUnretained(event)
        }
        // A button release can be missed (lock screen, sleep, device unplugged while
        // pressed). Moves without a drag type are rare while a button is down, so
        // re-check the real state only on this slow path to avoid a silent pause.
        if type == .mouseMoved && pressedButtons != 0 {
            for number in 0..<32 where pressedButtons & (UInt32(1) << number) != 0 {
                let down = CGMouseButton(rawValue: UInt32(number))
                    .map { CGEventSource.buttonState(.combinedSessionState, button: $0) } ?? false
                if !down {
                    pressedButtons &= ~(UInt32(1) << number)
                    recording?.record { $0.buttonResyncs += 1 }
                }
            }
        }
        // Dragging always belongs to macOS, including events queued during a crossing.
        guard type == .mouseMoved, pressedButtons == 0 else {
            cornerBarrier.clear()
            edgeResistance.reset()
            continuity = PointerContinuity(previous: event.location)
            return Unmanaged.passUnretained(event)
        }
        let timestamp = eventClock.normalize(event.timestamp, now: began)
        recording?.record {
            $0.mouseEvents += 1
            if let timestamp {
                if timestamp != event.timestamp { $0.convertedTimestamps += 1 }
            } else { $0.unknownTimestamps += 1 }
        }
        guard continuity.accepts(timestamp: timestamp ?? 0) else {
            recording?.record { $0.staleEvents += 1 }
            return nil
        }
        let previous = continuity.previous
        let point = event.location
        continuity.observe(point)
        guard let previous else { return Unmanaged.passUnretained(event) }
        let delta = CGPoint(x: event.getDoubleValueField(.mouseEventDeltaX),
                            y: event.getDoubleValueField(.mouseEventDeltaY))
        // Backing off from an edge being pushed starts its resistance over.
        edgeResistance.observe(delta: delta)
        // Shift escapes an active corner unless that corner itself requires Shift.
        // Letting go of the corner's other modifiers does not: pushing outward
        // after Mission Control opened must never release the barrier.
        let escape = event.flags.contains(.maskShift) && cornerBarrier.active.map { active in
            !(cornerSupport.targets.first { $0.corner == active }?.requiresShift ?? false)
        } ?? false
        let released = cornerBarrier.shouldBypass(point: point, delta: delta, escape: escape)
        if released {
            hotCorners.rearmIfAway(point: point)
            // A released corner skips the hold, not position correction. A native
            // crossing out of the main display here lands on the part of the neighbor
            // that has no physical counterpart, and the pointer then cannot move
            // straight back. Only a crossing that starts on the main display is routed:
            // a stale previous coordinate on the neighbor must not read as a return.
            guard router.configuration.correctCursor, cornerSupport.bounds.contains(previous),
                  !cornerSupport.bounds.contains(point) else { return Unmanaged.passUnretained(event) }
        }
        let result: Crossing
        if released {
            result = router.cross(previous: previous, proposed: point, delta: delta, protectedCorners: [])
            if case .none = result { return Unmanaged.passUnretained(event) }
            recording?.record { $0.releasedCrossings += 1 }
        } else if let held = cornerBarrier.constrain(point) {
            result = .hold(held)
            recording?.record { $0.cornerBarrierHolds += 1 }
        } else {
            result = router.cross(previous: previous, proposed: point, delta: delta,
                                  protectedCorners: cornerSupport.protectedCorners(previous: previous, flags: event.flags.rawValue))
        }
        let destination: CGPoint
        /// Activates the corner's own action (whatever the user set for it in System Settings).
        func enterCorner(at point: CGPoint) {
            guard let corner = hotCorners.activation(previous: previous, point: point, flags: event.flags.rawValue),
                  let target = cornerSupport.targets.first(where: { $0.corner == corner }) else { return }
            // Only a covered corner needs the barrier; an exposed one has no neighbor
            // to slide onto, and the edge beside it is an ordinary crossing.
            if cornerSupport.layout.covered.contains(corner) { cornerBarrier.arm(corner) }
            recording?.record { $0.cornerActivations += 1 }
            activateCorner(target, cornerSupport.bounds, cornerEpoch)
        }
        // Event coordinates and WindowServer's visible pointer are separate.
        // Synchronize the relative-input origin only when the pointer is kept on
        // the source; ordinary crossings in protection-only mode pass unchanged.
        func keep(at target: CGPoint) -> Unmanaged<CGEvent>? {
            recording?.record { $0.holds += 1 }
            // Ignore zero-delta positioning echoes to prevent a feedback loop.
            guard delta.x != 0 || delta.y != 0 else {
                continuity.observe(target)
                return nil
            }
            guard SBPointerPlace(pointerConnection, target.x, target.y) == 0 else {
                fail(tr("engine.cornerSync"))
                return Unmanaged.passUnretained(event)
            }
            // Same cutoff as a crossing: input queued before the placement still
            // describes the old origin and must not pull the pointer back out.
            let completed = DispatchTime.now().uptimeNanoseconds
            pendingPlacement = (target, completed)
            continuity.relocated(to: target, at: completed)
            recording?.record { $0.pointerPlacements += 1 }
            enterCorner(at: target)
            return nil
        }
        func rounded(_ point: CGPoint) -> CGPoint {
            guard let screen = router.screens.first(where: { $0.bounds.contains(point) }) else { return point }
            return PointerDestination.rounded(point, in: screen.bounds) ?? point
        }
        /// macOS has stopped the pointer at the main display's edge, in a corner's own
        /// area. That is the corner being used, not a crossing, whatever the routing
        /// makes of the push: "beyond the neighbor", or with correction an ordinary
        /// crossing when the neighbor physically reaches past the corner. Only the edge
        /// beside the corner is a crossing, and so is a pointer arriving from a neighbor.
        func usesCorner() -> Bool {
            switch cornerSupport.layout.push(previous: previous, point: point, flags: event.flags.rawValue,
                                             reach: router.configuration.trigger) {
            case .fires: enterCorner(at: point); return true
            case .leftToSystem: return true
            case nil: return false
            }
        }
        switch result {
        case .none:
            enterCorner(at: point)
            return Unmanaged.passUnretained(event)
        case .beyond(let target):
            if usesCorner() { return Unmanaged.passUnretained(event) }
            // Turned off: stop at the edge, as macOS does.
            guard router.configuration.crossBeyond else {
                recording?.record { $0.beyondDisabled += 1 }
                return Unmanaged.passUnretained(event)
            }
            // Beyond the neighbor's extent: macOS has stopped the pointer at the edge.
            // Leaving the main display there takes a deliberate push, so its edges and
            // corners stay put under a light touch; coming back to it never does.
            if cornerSupport.bounds.contains(previous) {
                // The edge comes from where the neighbor is, not from the entry point,
                // which can lie outside the main display's own range on the other axis.
                guard let neighbor = router.screens.first(where: { $0.bounds.contains(target) }),
                      let edge = ScreenEdge.between(cornerSupport.bounds, neighbor.bounds),
                      edgeResistance.passes(edge: edge, delta: delta, at: began) else {
                    recording?.record { $0.resistanceHolds += 1 }
                    return Unmanaged.passUnretained(event)
                }
            }
            guard let screen = router.screens.first(where: { $0.bounds.contains(target) }),
                  let rounded = PointerDestination.rounded(target, in: screen.bounds) else {
                fail(tr("engine.offscreen"))
                return Unmanaged.passUnretained(event)
            }
            destination = rounded
            hotCorners.rearmIfAway(point: destination)
        case .move(let target):
            if usesCorner() { return Unmanaged.passUnretained(event) }
            guard let screen = router.screens.first(where: { $0.bounds.contains(target) }),
                  let rounded = PointerDestination.rounded(target, in: screen.bounds) else {
                fail(tr("engine.offscreen"))
                return Unmanaged.passUnretained(event)
            }
            destination = rounded
            hotCorners.rearmIfAway(point: destination)
        case .hold(let boundary):
            // Protected corner: stop at the edge like an exposed corner, no inset.
            return keep(at: rounded(boundary))
        }
        guard abs(destination.x - point.x) > 0.01 || abs(destination.y - point.y) > 0.01 else {
            return Unmanaged.passUnretained(event)
        }
        if began - burstStart > 100_000_000 { burstStart = began; burstCount = 0 }
        burstCount += 1
        if burstCount > 32 {
            fail(tr("engine.loop"))
            return Unmanaged.passUnretained(event)
        }
        // Move the real cursor and its relative-input origin together. Do not
        // wait for a second CGEvent, which used to discard fresh hardware input.
        guard SBPointerPlace(pointerConnection, destination.x, destination.y) == 0 else {
            fail(tr("engine.sync"))
            return Unmanaged.passUnretained(event)
        }
        let completed = DispatchTime.now().uptimeNanoseconds
        pendingPlacement = (destination, completed)
        continuity.relocated(to: destination, at: completed)
        recording?.record { $0.pointerPlacements += 1; $0.corrections += 1 }
        return nil
    }
}
