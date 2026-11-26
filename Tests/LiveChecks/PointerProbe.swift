// Explicitly invoked integration check. Moves the real cursor; never clicks or types.
// Run only with user authorization, while ScreenBridge is enabled.
import AppKit
import ApplicationServices

let args = CommandLine.arguments
let perform = args.contains("--move-pointer")
guard perform else {
    print("Pass --move-pointer only after obtaining permission to move the real pointer.")
    exit(2)
}
guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .privateState),
      let original = CGEvent(source: nil)?.location else {
    print("Cannot test without Accessibility and a readable cursor.")
    exit(2)
}
source.localEventsSuppressionInterval = 0
source.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
let main = CGDisplayBounds(CGMainDisplayID())
func actual() -> CGPoint { CGEvent(source: nil)!.location }
func move(_ destination: CGPoint) {
    let previous = actual()
    let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: destination, mouseButton: .left)!
    event.flags = []
    event.setDoubleValueField(.mouseEventDeltaX, value: destination.x - previous.x)
    event.setDoubleValueField(.mouseEventDeltaY, value: destination.y - previous.y)
    event.post(tap: .cghidEventTap)
}
func settle(_ milliseconds: Double) { Thread.sleep(forTimeInterval: milliseconds / 1000) }
// Start outside the protected square, then enter its interior to trigger Mission Control.
move(CGPoint(x: main.maxX - 120, y: main.minY + 120)); settle(150)
move(CGPoint(x: main.maxX - 24, y: main.minY + 24)); settle(900)
var escapes = 0
var maxOutside = 0.0
for _ in 0..<40 {
    let p = actual()
    move(CGPoint(x: p.x + 12, y: main.minY + 24))
    settle(25)
    let observed = actual()
    if !main.contains(observed) { escapes += 1 }
    maxOutside = max(maxOutside, observed.x - main.maxX)
}
let heldPosition = actual()
// Release by moving inward. Confirm ordinary cross-screen movement still works.
move(CGPoint(x: main.maxX - 120, y: main.minY + 120)); settle(100)
move(CGPoint(x: main.maxX - 12, y: main.midY)); settle(100)
move(CGPoint(x: main.maxX + 24, y: main.midY)); settle(100)
let normalCrossing = actual().x >= main.maxX
move(CGPoint(x: main.maxX - 120, y: main.midY)); settle(100)
move(original); settle(100)
let result: [String: Any] = ["samples": 40, "escapedSamples": escapes,
    "maxOutsidePoints": maxOutside, "heldX": heldPosition.x, "heldY": heldPosition.y,
    "mainRightEdge": main.maxX, "normalCrossingAllowed": normalCrossing,
    "passed": escapes == 0 && normalCrossing,
    "testInput": "synthetic mouse movements; physical-device latency is not measured"]
let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
exit(escapes == 0 && normalCrossing ? 0 : 1)
