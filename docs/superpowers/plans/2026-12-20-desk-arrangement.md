# Desk Arrangement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In the 跨屏 pane's to-scale picture, let the user drag each neighbor display to where it sits on the desk. On release ScreenBridge slides the system display arrangement to the nearest whole point and stores the sub-point remainder as that seam's offset. The move is previewed live, can be undone, and is introduced by a hint.

**Architecture:** Everything that decides lives in `BridgeCore` as pure code checked by `swift run MappingChecks`: who can be dragged and how far, the whole-point solve, snapping, the candidate arrangement, how a write's read-back is judged, undo state. The write sequence itself runs against an injected `DisplayArranger`, so checks drive it with a fake. The app layer adds the real CoreGraphics arranger, a `Model` flow that quiets the engine around a write, and the SwiftUI drag, keyboard and rows. One `ArrangementPlan` value feeds the picture, the on-screen preview lines and the commit.

**Tech Stack:** Swift 5.9 tools, macOS 13+, SwiftUI + AppKit, `ObservableObject` model. Checks are a plain executable: each file in `Tests/BridgeCoreTests` exposes `runXChecks() -> Int` using the local `check("name") { ... }`, `XCTFail`, `XCTAssertEqual(_:_:accuracy:)` helpers, summed in `MappingChecks.main` (`Tests/BridgeCoreTests/MappingTests.swift`). The app target has no test target: its tasks are verified by `swift build`, screenshots and Task 12.

**Spec:** `docs/superpowers/specs/2026-12-14-desk-arrangement-design.md`. The owner approved all six open points as recommended (2026-12-19). Section numbers below (§) refer to it.

## Global Constraints

- Branch `feat/desk-arrangement` (from `main` at 28fcf84). Merge to `main` only after the owner confirms. Never modify `~/.claude/CLAUDE.md`.
- **The owner's display arrangement must not change during development.** Until the owner consents in Task 12, the app is driven only when launched with `--dry-arrange` (Task 4: every system write is refused). Never release a drag, step or restore with the real arranger before that. Never run `Tests/LiveChecks` or `scripts/check-crossing.py`.
- Run `swift run MappingChecks 2>&1 | grep -E "FAIL|error:|checks"` after every task; expected last line `N mapping checks: PASS` (127 before Task 1). A new check must fail, or not compile, before its implementation exists.
- Build and install with `pkill -x ScreenBridge; sleep 1; ./scripts/build-app.sh --install --dry-arrange` (Task 4 makes the script pass arguments after `--install` on to the app it opens). `open -a /Applications/ScreenBridge.app` again, about 2 s later, shows the settings window.
- User-facing text is Chinese, plain wording; code comments English. No new dependencies.
- `BridgeConfiguration`'s saved format does not change: calibration stays `pairs[ScreenLink.id] = PairCalibration(alignment, offset)`, offset in millimeters, "second display relative to first", positive = second lower (further right when stacked). New state uses its own `UserDefaults` keys: `arrangement.journal`, `arrangement.original`, `arrangement.confirmed`, `arrangement.seen`.
- A system write is one `CGBeginDisplayConfiguration … CGCompleteDisplayConfiguration(.permanently)` in global points, never moves the main display, never changes which display is beside which, and happens only as the direct result of the user's own drag, step, typed value, undo or restore.
- The engine's crossing rules do not change.
- Final version `0.4.0`, `CFBundleVersion` `40` (`scripts/build-app.sh`), with a README release note.

## Decisions this plan adds to the spec

The owner should read these; each is a choice the spec left open or that later work changed.

1. **Arrow or display?** The spec predates the arrow that walks across displays. Rule: a press on the arrow drags the arrow, wherever it is; a press elsewhere on a display that can be dragged drags that display; a press elsewhere on the main display (or one that cannot be dragged) puts the arrow there, as today.
2. **Loops keep the offset row.** A seam whose display cannot be dragged (a loop such as 2×2) keeps today's 偏移 row unchanged, so nothing that works now is lost. Every other seam gets the new position row (§4).
3. **A move smaller than a point changes only the offset**: no system write, no settling.
4. **One debounce.** Arrow keys and the row's stepper preview at once and commit 0.5 s after the last step. A typed value and 「对齐中心」 commit at once. While a write settles (normally a fraction of a second, 4 s at most) the picture and rows take no input.
5. **"Only slightly different" = 2 points**; settled = the same arrangement read 3 times in a row 100 ms apart (10 times while nothing has moved yet, before it counts as a refusal).
6. **Keyboard:** a display is selected by clicking it; arrow keys then move it (macOS 14+, as for the arrow today). On macOS 13 the row's field and stepper do the same. VoiceOver gets one adjustable element per display on every version.
7. **`--dry-arrange`** launch argument for development: writes are refused, so the UI can be driven without touching the owner's arrangement.
8. The pause status loses 「· 系统排列保持不变」 (the app may now change the arrangement): it reads 「已暂停」.

## Review Focus

Inputs the spec implies and a person will meet; each has a check in the task named.

1. The neighbor is left of or above the main display (it is the seam's *first* display): dragging it down must move it down on the desk, in the picture and in the system. → Task 2.
2. A seam that still has an old offset or an old alignment mode, clicked without moving: nothing is written; the first real move folds it into the arrangement. → Task 2.
3. The system does not do as asked: it refuses, nudges other displays, puts the display elsewhere, or the result leaves displays apart. Never a large offset to paper over it; a broken result is rolled back once. → Task 3.
4. The arrangement changes under the plan (unplugged, lid closed, changed in System Settings) before the write or while it settles; a crash between the write and storing the offset. → Task 3.
5. A target outside what the arrangement allows, or exactly between two whole points: stop at the boundary with no leftover offset; stay put on a tie. → Task 2.
6. Stacked displays (the slide is horizontal) and a chain (the far display moves along and its own seam's landing does not change). → Tasks 1, 2.

---

## Part A: BridgeCore

### Task 1: Who can be dragged, and how far

**Files:** Create `Sources/BridgeCore/Arrangement.swift`, `Tests/BridgeCoreTests/ArrangementChecks.swift` (`func runArrangementChecks() -> Int`, with the `check` and `node` helpers of `DiagramChecks.swift`). Modify `Sources/BridgeCore/CrossingDiagram.swift` (`diagram(from:)` takes its placement order from `tree`), `Tests/BridgeCoreTests/MappingTests.swift` (add `+ runArrangementChecks()` to `total`).

**Interfaces — Produces:**
```swift
extension ScreenRouter {
    /// Each display reachable from `origin`, with the link it is placed across: breadth first,
    /// links in `links` order, the first path to reach a display wins (what `diagram` does
    /// today). The display at that link's other end is its parent.
    public func tree(from origin: String) -> [String: ScreenLink]
    public func arrangementDrag(of screen: String, main: String) -> Result<ArrangementDrag, ArrangementRefusal>
}
public enum ArrangementRefusal: Error, Equatable { case main, detached, loop }
public struct ArrangementDrag: Equatable {
    public let screen: String, parent: String
    public let link: String                // ScreenLink.id of the seam between them
    public let vertical: Bool              // the seam's: true = stacked, the display slides along x
    public let branch: [String]            // `screen` and every display that moves with it, sorted
    public let range: ClosedRange<Int>     // whole points the branch may move along the seam from where it is; contains 0
    public let parentLength: Double, childLength: Double    // millimeters along the seam
}
```
Rules the signatures do not fix:
- `.main` for the main display; `.detached` when `tree(from: main)[screen]` is nil; `.loop` when, with that tree link removed, `screen` still reaches `main` over the other links. `branch` is everything `screen` reaches then.
- A shift `s` is legal when, with every branch display moved `s` points along the seam (y, or x when `vertical`): (1) `Set(Topology.links(moved).map(\.id)) == Set(links.map(\.id))`; (2) no two displays' bounds intersect with positive width and height; (3) the dragged seam as `Topology.links(moved)` reports it still overlaps physically with no offset (`physicalOverlap(_:calibration: .init()) != nil`). `range` is the unbroken run of legal shifts around 0, found one point at a time each way, at most `parent span + child span` steps.

Fixtures, declared once in the check file and used by Tasks 1–3 and 7:
```swift
let desk  = [node("mac", -1512, 85, 1512, 982, 301, 196), node("main", 0, 0, 2048, 1152, 595, 335), node("dell", 2048, -384, 1080, 1920, 336, 597)]
let chain = [node("m", 0, 0, 2000, 1000, 500, 250), node("b", 2000, 100, 1600, 900, 400, 225), node("c", 3600, 300, 1200, 800, 300, 200)]
let grid  = [node("a", 0, 0, 1000, 800, 300, 240), node("b", 1000, 0, 1000, 800, 300, 240), node("c", 0, 800, 1000, 800, 300, 240),
             node("d", 1000, 800, 1000, 800, 300, 240), node("e", 2000, 100, 800, 600, 240, 180)]      // 2×2 with a tail on b
let split = [node("m", 0, 0, 2000, 1200, 500, 300), node("r1", 2000, 0, 1000, 500, 250, 125), node("r2", 2000, 600, 1000, 600, 250, 150)]
let stack = [node("top", 0, 0, 1600, 900, 400, 225), node("bottom", 100, 900, 1400, 800, 350, 200)]
```

- [ ] Write the checks:
  - "A neighbor of the main display can be dragged along its seam": on `desk` from `main`: `dell` → `parent "main"`, `link "h:main:dell"`, `vertical false`, `branch ["dell"]`, `range -1534...1534`, `parentLength 335`, `childLength 597`; `mac` → `link "h:mac:main"`, `range -1065...1065`; `main` → `.failure(.main)`.
  - "A display behind another moves with it": on `chain` from `m`: `b` → `branch ["b", "c"]`, `range -998...898`; `c` → `parent "b"`, `branch ["c"]`.
  - "A display in a loop cannot be dragged; a tail hanging off the loop can": on `grid` from `a`: `b`, `c`, `d` → `.failure(.loop)`; `e` → `parent "b"`, `branch ["e"]`, `range -698...101` (one point further it would touch `d`).
  - "Two neighbors on one edge stop short of each other": on `split` from `m`: `r1` → `range -498...98`.
  - "A display that only touches at a corner is not part of it": `[main, node("diagonal", 2048, 1152, 1080, 1920, 336, 597)]` → `.failure(.detached)`.
  - "Stacked displays slide sideways": on `stack` from `top`: `bottom` → `vertical true`, `link "v:top:bottom"`.
- [ ] Run: fails to compile (`arrangementDrag` undefined).
- [ ] Implement `tree`, `arrangementDrag`; replace the placement loop inside `diagram(from:)` with `tree` (same order, so the 127 existing checks still pass).
- [ ] Run: PASS. Commit `Which displays can be dragged along their seam, and how far`.

### Task 2: The plan: position, snapping, whole points and the remainder

**Files:** Modify `Sources/BridgeCore/Arrangement.swift`, `Tests/BridgeCoreTests/ArrangementChecks.swift`.

**Interfaces — Consumes:** Task 1. **Produces:**
```swift
public enum ArrangementSnap: Equatable { case start, center, end }   // tops (left edges) level, centers level, bottoms (right edges) level
public struct ArrangementPlan: Equatable {
    public let drag: ArrangementDrag
    public let shift: Int                  // whole points the branch moves; 0 leaves the system arrangement alone
    public let position: Double            // the display's start in its parent's millimeters, after snapping and clamping
    public let offset: Double              // the seam's stored offset afterwards (second relative to first)
    public let snap: ArrangementSnap?
    public let clamped: Bool               // the wish lay outside `drag.range`
    public let shortEdge: Bool             // under 100 points of shared edge left: a hint, never a refusal
    public let changesNothing: Bool
    public let origins: [String: CGPoint]  // new global origins of the branch; empty when shift == 0
    public var seamOrigin: Double { get }  // the seam's second display's start in the first's millimeters
}
extension ArrangementDrag {
    public func snapPosition(_ snap: ArrangementSnap) -> Double    // 0, (parentLength - childLength) / 2, parentLength - childLength
    public func centerOffset(at position: Double) -> Double        // position + (childLength - parentLength) / 2: how far its center is below (right of) the parent's
    public func position(centerOffset: Double) -> Double
}
extension ScreenRouter {
    public func position(of drag: ArrangementDrag) -> Double       // now, the stored calibration included; the seam is looked up in `links` by `drag.link`
    public func reach(_ drag: ArrangementDrag, shift: Int) -> Double   // where it would be, moved `shift` whole points, with no offset
    public func plan(_ drag: ArrangementDrag, to target: Double, snapping: Bool = false) -> ArrangementPlan
    public func applying(_ plan: ArrangementPlan) -> ScreenRouter  // the branch moved, the seam's pair = PairCalibration(alignment: "auto", offset: plan.offset); self when changesNothing
}
```
`plan`, in this order (σ = +1 when `drag.screen` is the seam's second display, −1 when its first):
1. `now = position(of: drag)` = σ × the seam's `secondOrigin` under its stored calibration.
2. `|target − now| < 0.005` → the unchanged plan (`shift 0`, `position now`, the stored offset, `origins [:]`, `changesNothing true`, no snap, not clamped).
3. With `snapping`: the nearest `snapPosition` within 3 mm of `target` replaces it (center wins a tie).
4. `reach(drag, shift: s)` = σ × `secondOrigin(calibration: .init(), branching: false)` of the seam with the branch moved `s` points (only that one link is rebuilt); it rises strictly with `s`. Clamp the wish into `reach(range.lowerBound)...reach(range.upperBound)`; `clamped` when that moved it by more than 1e-9, and the snap is then dropped.
5. `|wish − now| < 0.005` → the unchanged plan (snapped back to where it is).
6. `shift` = the `s` in `range` with the smallest `|reach(s) − wish|` (binary search, then compare the two neighbors). Errors within 1e-9 of each other: 0 wins, then the smaller `|s|`.
7. `position = wish`, `offset = σ × (wish − reach(shift))`, `seamOrigin = σ × position`, `shortEdge` = the moved seam's `sharedEnd − sharedStart < 100`.

- [ ] Write the checks (`on` = a router over the fixture with `correctCursor = true`; `drag(_:)` unwraps `arrangementDrag`):
  - "Where a display is": `desk`: `position(of: dell)` ≈ −131 and `position(of: mac)` ≈ 69.5 (accuracy 0.01); `centerOffset(at:)` of both ≈ 0; `position(centerOffset: centerOffset(at: 12.3)) == 12.3`.
  - "Every reachable position is hit exactly, a point at most from the arrangement": for `dell`, `lo = reach(range.lowerBound)`, `hi = reach(range.upperBound)`, for `target` in `stride(from: lo + 0.2, to: hi, by: 7.3)`: `plan.position == target` (1e-9), `!plan.clamped`, `abs(plan.offset) <= 0.5 * 597.0 / 1920 + 1e-9`, and with `moved = on.applying(plan)`: `moved.position(of: drag) == target` (1e-9) and `Set(moved.links.map(\.id)) == Set(on.links.map(\.id))`. For three of those targets also: the drag found again in `moved` has `range == (drag.range.lowerBound - plan.shift)...(drag.range.upperBound - plan.shift)` and `moved.plan(it, to: target).changesNothing`.
  - "The position rises with every point, without a jump": for `dell` and for `mac`, for every `s` in the range: `reach(s + 1) - reach(s)` is above 0 and at most the larger millimeters-per-point of the two displays `+ 1e-9` (`597.0 / 1920` for the DELL's seam, `335.0 / 1152` for the MacBook's): the three overlap cases meet without a gap.
  - "Centered means centered": `desk` with the DELL at `y = -300`: `plan(dell, to: snapPosition(.center))`: in `applying(plan).diagram(from: "main")` the two frames' `midY` are equal (0.01) and every line's `deviation` is 0 (0.01).
  - "The left neighbor moves the way it is dragged" (Review Focus 1): `plan(mac, to: now + 10)`: `shift > 0`, `origins["mac"] == CGPoint(x: -1512, y: 85 + shift)`, and in the applied diagram `mac`'s `frame.minY` is 10 more than before (1e-6); the applied configuration's pair for `"h:mac:main"` has `alignment "auto"`.
  - "A chain moves together and its far seam lands as before" (Focus 6): `plan(b in chain, to: now + 30)`: `origins["b"]!.y == 100 + shift`, `origins["c"]!.y == 300 + shift`, x unchanged; the link `"h:b:c"` of the applied router has the same `secondOrigin(calibration: .init(), branching: false)` as before (1e-9).
  - "Stacked displays change x only" (Focus 6): `plan(bottom in stack, to: now + 20)`: `origins["bottom"]!.y == 900`, x ≠ 100, applied `frame.minX` 20 more; with `bottom` as main, `plan(top, to: now - 15)`: `origins["top"]!.y == 0`, applied `frame.minX` 15 less.
  - "Outside what the arrangement allows it stops at the boundary, with nothing left over" (Focus 5): `plan(dell, to: 5000)`: `clamped`, `shift == 1534`, `abs(offset) < 1e-9`, `shortEdge`; `plan(dell, to: -5000)`: `shift == -1534`.
  - "Between two points it stays where it is" (Focus 5): `plan(dell, to: (reach(0) + reach(1)) / 2).shift == 0` and `plan(dell, to: (reach(-1) + reach(0)) / 2).shift == 0`, neither `changesNothing`; `plan(dell, to: reach(1)).shift == 1`.
  - "A seam that is already short can still be adjusted": `[node("m", 0, 0, 2000, 1000, 500, 250), node("s", 2000, 950, 1000, 800, 250, 200)]` (50 points shared): `arrangementDrag(of: "s")` succeeds; `plan(s, to: now - 5)`: `!clamped`, `shift < 0`, `shortEdge`.
  - "An old offset is left alone until the display is moved" (Focus 2): `desk` with `pairs["h:main:dell"] = PairCalibration(offset: 12)`: `plan(dell, to: position(of: dell)).changesNothing`, `shift == 0`, `origins.isEmpty`; `plan(dell, to: now + 1)`: `!changesNothing`, `abs(offset) <= 0.16`. With `PairCalibration(alignment: "start", offset: 0)`: `position(of: dell)` ≈ 0 (0.001); the unmoved plan changes nothing; a moved one applies as `"auto"`.
  - "Snapping": `plan(dell, to: 2.2, snapping: true)` → `snap == .start`, `position == 0`; `to: -260` → `.end`, `position == -262`; `to: -128.5` → `changesNothing` (snapped back to where it is: the fixture's −131 is exact); `to: 2.2, snapping: false` → `snap == nil`, `position == 2.2`; on `split`, `plan(r1, to: snapPosition(.end) + 1, snapping: true)` (bottoms level, 175 mm, is out of range) → `clamped`, `snap == nil`, `shift == 98`.
- [ ] Run: fails to compile. Implement. Run: PASS. Commit `Plan a display's move: nearest whole point, the remainder as the seam's offset`.

### Task 3: Judging a write: journal, transaction, undo state, display-set signature

**Files:** Create `Sources/BridgeCore/ArrangementTransaction.swift`. Modify `Tests/BridgeCoreTests/ArrangementChecks.swift`.

**Interfaces — Consumes:** `ArrangementPlan.origins`, `.seamOrigin`, `.drag.link`. **Produces:**
```swift
public struct ArrangedDisplay: Codable, Equatable {
    public var id: String        // display UUID
    public var bounds: CGRect    // global points
    public var main: Bool
    public var mirrored: Bool    // in a mirror set
    public var mode: String      // pixels, points and rotation; equal strings = the same mode
    public init(id: String, bounds: CGRect, main: Bool, mirrored: Bool = false, mode: String)
}
public protocol DisplayArranger: AnyObject {
    func read() -> [ArrangedDisplay]                    // every online display
    func write(_ origins: [String: CGPoint]) -> Bool    // one transaction; false = nothing was changed
}
public struct Calibrations: Codable, Equatable { public var links: [String]; public var pairs: [String: PairCalibration] }
public enum ArrangementResult: Equatable { case applied, refused, different, rolledBack, broken }
public struct ArrangementJournal: Codable, Equatable {
    public struct Seam: Codable, Equatable { public var link: String; public var origin: Double }
    public var baseline: [ArrangedDisplay]
    public var planned: [String: CGPoint]
    public var seam: Seam?                   // a drag: the seam ends up at `origin`
    public var calibrations: Calibrations?   // an undo or restore: exactly these
    public init(baseline: [ArrangedDisplay], planned: [String: CGPoint], seam: Seam? = nil, calibrations: Calibrations? = nil)
    public var moves: Bool { get }           // some planned origin differs from the baseline's
    public func outcome(after now: [ArrangedDisplay]) -> ArrangementResult     // never .rolledBack
    public func completing(_ configuration: BridgeConfiguration, screens: [ScreenNode]) -> BridgeConfiguration
}
public final class ArrangementTransaction {
    public init(journal: ArrangementJournal, arranger: DisplayArranger)
    public func begin() -> Bool                  // false: not the baseline any more, or the system refused; nothing was written
    public func poll() -> ArrangementResult?     // nil: still settling
    public func finish() -> ArrangementResult    // out of patience: judge the last read; writes nothing
}
public struct ArrangementSnapshot: Codable, Equatable {
    public var displays: [ArrangedDisplay]
    public var calibrations: Calibrations
    public func restorable(onto now: [ArrangedDisplay]) -> Bool
    public func journal(from now: [ArrangedDisplay]) -> ArrangementJournal    // planned = this snapshot's origins of the non-main displays
}
public struct ArrangementUndo {
    public init()
    public private(set) var snapshot: ArrangementSnapshot?
    public mutating func rebase(_ snapshot: ArrangementSnapshot)   // the window opened, or the arrangement changed from outside
    public mutating func wrote(_ now: [ArrangedDisplay])           // this app changed the arrangement or a calibration
    public func available(now: [ArrangedDisplay]) -> Bool
}
public enum ArrangementSet { public static func signature(_ displays: [ArrangedDisplay]) -> String }
```
Rules:
- Expected arrangement = `baseline` with `planned` origins. `outcome`, first match: `.broken` when the ids, the main display, any `mode` or any `mirrored` differ from the baseline; `.refused` when `moves` and every bounds equals the baseline's; `.broken` when two displays overlap or the seam ids (`Topology.links` over the bounds; sizes do not matter) differ from the expected arrangement's; `.applied` when every origin is within 2 points of expected in x and in y; else `.different`.
- `completing`: with `seam`, `pairs[link] = PairCalibration(alignment: "auto", offset: origin − secondOrigin(calibration: .init(), branching: false))` for that link as found in `screens` (configuration unchanged when it is not there); with `calibrations`, `pairs[id] = calibrations.pairs[id]` for each id in `links` (nil removes).
- `begin`: reads; unless that equals `baseline`, returns false without writing; then returns `arranger.write(planned)` (true without writing when `!moves`).
- `poll`: reads; nil until the same arrangement came 3 times in a row, or 10 times when `moves` and it still equals the baseline (the system may not have started). Then `outcome`. `.broken` on the first settle, when what was read still has the baseline's ids, main display and modes and nothing mirrored: write the baseline origins of every non-main display once and keep settling; the second settle is `.rolledBack` when every bounds equals the baseline's, else `.broken`.
- `restorable`: same ids, same main display, same modes, nothing mirrored on either side.
- `available(now:)`: `wrote` was called since the last `rebase`, and `now` equals what it recorded.
- `signature`: `""` for fewer than two displays or any mirrored; otherwise the ids sorted, each with its mode, plus the main display's id: the same for any input order and any bounds.

The check file gets `final class FakeArranger: DisplayArranger` with `var displays`, `var accept = true`, `var writes: [[String: CGPoint]]`, and `var react: ([String: CGPoint], [ArrangedDisplay]) -> [[ArrangedDisplay]]` (the arrangements successive reads return after a write, the last one repeating; default: the origins as asked). `arranged(_ nodes:)` turns a fixture into `[ArrangedDisplay]` (`main` first by name, `mode "m"`).

- [ ] Write the checks (journal for `desk`: `plan(dell, to: now + 30)` → `planned: plan.origins`, `seam: .init(link: "h:main:dell", origin: plan.seamOrigin)`):
  - "A write that lands as asked stores the remainder": `begin()` true; `poll()` is nil, nil, `.applied`; `completing` gives `pairs["h:main:dell"]!.offset == plan.offset` (1e-9); one write.
  - "A nudge by the system is absorbed, the display stays where the picture has it" (Focus 3): react moves `dell` 1 point further and `mac` 1 point: `.applied`; with the completed configuration over the read-back, `position(of: dell)` equals `plan.position` (1e-9).
  - "Displays still moving are waited for": react returns baseline, a midway arrangement twice, then as asked: `poll()` is nil five times, then `.applied`; one write.
  - "A refusal changes nothing" (Focus 3): `accept = false` → `begin()` false, no change; react returns the baseline → `poll()` is nil nine times, then `.refused`.
  - "Elsewhere but whole: shown as it is, nothing stored" (Focus 3): react puts `dell` 50 points from the plan (still beside `main`) → `.different`.
  - "A result that leaves displays apart is rolled back once" (Focus 3): react puts `dell` at `(2048, 3000)` on the first write and as asked on the second → nil…, `.rolledBack`, `writes.count == 2`, `writes[1]` holds the baseline origins of `mac` and `dell`; when the second write also leaves it there → `.broken`, still 2 writes.
  - "A plan made for another arrangement is not written" (Focus 4): the fake's `dell` 10 points from the journal's baseline → `begin()` false, `writes.isEmpty`.
  - "After a crash the journal decides without writing" (Focus 4): `outcome(after:)` of the planned arrangement is `.applied` and `completing` stores the offset; of the baseline `.refused`; of a third arrangement `.different`; a display missing → `.broken`. A restore whose target has other seams than the baseline, read back as the baseline → `.refused`, not `.broken`.
  - "An offset-only change needs no write": a journal with `planned` equal to the baseline origins: `moves == false`, `begin()` true, `writes.isEmpty`.
  - "Undo goes back to the snapshot, calibration included": `snapshot.journal(from: moved)` has `planned` = the snapshot's origins of `mac` and `dell`; `completing` with `Calibrations(links: ["h:main:dell"], pairs: [:])` removes that pair; with a pair in it, sets it.
  - "Undo is void once something else changed the arrangement" (Focus 4): after `rebase`, `available` is false; after `wrote(now)`, true for `now`, false for an arrangement 1 point off.
  - "A snapshot fits only the same displays in the same modes": `restorable` true for moved bounds; false with a `mode` changed, a display missing, the main display changed, or one `mirrored`.
  - "A display set is told apart by its displays, modes and main display": equal for shuffled input and moved bounds; different when a mode or the main display changes; `""` for one display and when one is mirrored.
- [ ] Run: fails to compile. Implement. Run: PASS. Commit `Judge a display write from what is read back; journal, rollback, undo state`.

## Part B: the app

### Task 4: The real arranger, a dry one, and a quiet engine

**Files:** Create `Sources/ScreenBridge/SystemArranger.swift`. Modify `Sources/ScreenBridge/CursorEngine.swift`, `Sources/ScreenBridge/App.swift` (`--diagnose`), `scripts/build-app.sh` (with `--install`, the arguments after it go to the app it opens, e.g. `open /Applications/ScreenBridge.app --args --dry-arrange`; with none it opens as today. The script runs under `set -u` on bash 3.2: do not expand an empty `"${@:2}"`).

**Interfaces — Consumes:** `DisplayArranger`, `ArrangedDisplay`. **Produces:**
```swift
final class SystemArranger: DisplayArranger
final class RefusingArranger: DisplayArranger     // reads like SystemArranger; write always returns false
// CursorEngine
var passthrough = false   // true: pointer events pass untouched and queued corner actions are dropped.
                          // The setter returns once the event thread is past any placement.
```
- `read`: `CGGetOnlineDisplayList`; `id` from `CGDisplayCreateUUIDFromDisplayID`; `bounds` `CGDisplayBounds`; `main` `CGDisplayIsMain`; `mirrored` `CGDisplayIsInMirrorSet`; `mode` = `"\(m.pixelWidth)x\(m.pixelHeight)/\(m.width)x\(m.height)/\(Int(CGDisplayRotation(id)))"` from `CGDisplayCopyDisplayMode`.
- `write`: resolve each id to its `CGDirectDisplayID` now; false when an id is unknown or is the main display. `CGBeginDisplayConfiguration`, `CGConfigureDisplayOrigin(config, id, Int32(x.rounded()), Int32(y.rounded()))` for each, `CGCompleteDisplayConfiguration(config, .permanently)`; any result other than `.success` → `CGCancelDisplayConfiguration` and false.
- `CursorSession.passthrough(_ on: Bool)`: a block on the session's run loop sets a flag used only on that thread, clears `pendingPlacement`, calls `resetMotionState()` when turning off, and signals; the caller waits for it (0.5 s at most). `handle` returns the event unchanged while the flag is set (after the tap-disabled handling), keeping `continuity` at the event's location. `CursorEngine`: the main-queue corner closure also requires `!passthrough`; `start()` puts a new session into passthrough when the engine is. The engine is never restarted for a write: the running session gets the new arrangement through the existing `update`, which keeps the corner latches (a corner that fired waits for the pointer to leave) and resets motion state.

- [ ] `--diagnose` prints, after the displays, one line per `SystemArranger().read()` entry: `Arrangement: <id> origin=(x, y) main=<bool> mirrored=<bool> mode=<mode>`.
- [ ] Implement the three types and `passthrough`.
- [ ] Run `swift build` (clean) and `swift run ScreenBridge --diagnose` (read only): every `Arrangement:` origin equals the origin in that display's `bounds=` line. Run the checks: PASS. Commit `Read and write the system display arrangement; let pointer events pass during a write`.

### Task 5: Model: preview, commit, recovery after a crash

**Files:** Modify `Sources/ScreenBridge/Model.swift`, `Sources/ScreenBridge/App.swift` (`Model(arranger:)`, `--dry-arrange`).

**Interfaces — Consumes:** Tasks 1–4. **Produces (on `Model`):**
```swift
init(arranger: DisplayArranger = SystemArranger())    // AppDelegate passes RefusingArranger() with --dry-arrange
@Published private(set) var candidate: ArrangementPlan?     // being dragged or stepped; nil otherwise
@Published private(set) var arranging = false               // a write is settling
@Published private(set) var arrangementNotice: String?      // what the last write came to, when not as asked
@Published private(set) var drags: [String: Result<ArrangementDrag, ArrangementRefusal>]   // by display id
@Published private(set) var arrangementAvailable = false   // a main display, at least one link, nothing mirrored (arranger.read())
var shownRouter: ScreenRouter { get }      // candidate.map(router.applying) ?? router
func position(of drag: ArrangementDrag) -> Double     // the candidate's when it is for this display, else router.position(of:)
func preview(_ plan: ArrangementPlan?)
func apply(_ plan: ArrangementPlan)
func step(_ drag: ArrangementDrag, by millimeters: Double)   // previews from the shown position; applies 0.5 s after the last step
func cancelArrangement()                   // drops the candidate and a pending step
```
`drags` and `arrangementAvailable` are recomputed in `saveAndApply()` and assigned only when changed; `drags` is empty when `!arrangementAvailable`. `preview`, `apply` and `step` do nothing while `arranging` or when `!arrangementAvailable`. `step` plans without snapping from `position(of:)`; `apply` and `cancelArrangement` stop a pending step. Previewing a plan clears `arrangementNotice`.

`apply(plan)`, in this order:
1. `plan.changesNothing` → `cancelArrangement()`, done. Clear `arrangementNotice`.
2. `now = arranger.read()`. Unless its unmirrored ids and bounds are exactly `displays`' → `cancelArrangement()`, notice 「排列刚刚变过，这次调整已取消。」, done.
3. `journal = ArrangementJournal(baseline: now, planned: plan.origins, seam: .init(link: plan.drag.link, origin: plan.seamOrigin))`.
4. `!journal.moves` → `config = journal.completing(config, screens: nodes)`, `candidate = nil`, done (Task 6 adds its bookkeeping here and in step 8).
5. Save the journal as JSON under `arrangement.journal` and `UserDefaults.standard.synchronize()`.
6. `arranging = true`; `engine.passthrough = true`.
7. `transaction.begin()`; false → finish with 「系统没有接受这次调整，排列没有变。」.
8. A `Timer` every 0.1 s in `.common` modes calls `poll()`; on a result, or after 40 polls `finish()`, finish:
   - remove `arrangement.journal`; `arranging = false`; `candidate = nil`; `displays = Display.all()`;
   - `.applied` → `config = journal.completing(config, screens: nodes)`;
   - `.refused` → 「系统没有接受这次调整，排列没有变。」; `.different` → 「系统把屏幕放到了别的位置，图上显示的是实际排列。」; `.rolledBack` → 「这次调整会让屏幕不再挨着，已恢复原来的排列。」; `.broken` → 「排列被系统改动了，请到系统设置的「排列」里检查。」;
   - `reloadDisplays()` (one publish of the final geometry and offsets to the engine), then `engine.passthrough = false`.

Around it:
- `reloadDisplays` returns at once while `arranging` (the notifications a write causes are folded into step 8's single reload).
- The `didChangeScreenParameters` observer also calls `cancelArrangement()` when not `arranging`.
- In `init`, after `reloadDisplays(initial: true)`: a stored `arrangement.journal` whose `outcome(after: arranger.read())` is `.applied` → `config = journal.completing(config, screens: nodes)`; remove the key either way. Nothing is written to the system.
- `pause(message:)`'s default becomes 「已暂停」, and the initial `status` too.

- [ ] Implement as above.
- [ ] Run `swift build` and the checks: PASS. Commit `Preview and commit a display's move; finish an interrupted one at launch`.

### Task 6: Model: undo, the first arrangement, and who has arranged

**Files:** Modify `Sources/ScreenBridge/Model.swift`, `Sources/ScreenBridge/App.swift` (`showSettings()` calls `model.settingsOpened()` before showing the window).

**Interfaces — Consumes:** `ArrangementUndo`, `ArrangementSnapshot`, `ArrangementSet.signature`, Task 5. **Produces (on `Model`):**
```swift
@Published private(set) var canUndoArrangement = false
@Published private(set) var hasOriginalArrangement = false    // a backup for these displays exists and is restorable now
@Published private(set) var needsArrangementHint = false      // signature not "", some display can be dragged, this signature not confirmed
@Published private(set) var hasNewDisplays = false            // needsArrangementHint, and this signature not seen
func settingsOpened()
func undoArrangement()                      // 撤销本次摆放
func restoreOriginalArrangement()           // 恢复最初的排列 (the view asks first)
func confirmArrangement()                   // 「已经一样了」
func markArrangementSeen()                  // the 跨屏 pane appeared
```
- The three flags are refreshed in `saveAndApply()` and wherever this task changes what they depend on, assigned only when changed.
- A snapshot is `ArrangementSnapshot(displays: arranger.read(), calibrations: Calibrations(links: links.map(\.id), pairs: config.pairs restricted to those ids))`.
- `settingsOpened()` rebases the undo state on a fresh snapshot. The display-change observer (when not `arranging`) rebases unless `undo.available(now: arranger.read())`. After either, `canUndoArrangement = false`.
- `apply`: before step 5's first system write for this display set (key: the sorted ids joined with `+`), store the snapshot in `arrangement.original` (a JSON dictionary by that key) unless one is there that is still `restorable`. After an applied move, or step 4's offset-only change: `undo.wrote(arranger.read())`, `canUndoArrangement = true`, and the signature joins `arrangement.confirmed`.
- `undoArrangement()` requires `undo.available(now:)`; `restoreOriginalArrangement()` requires `restorable(onto:)`. Both run `snapshot.journal(from: now)` through Task 5's steps 4–8. `.applied` for an undo: rebase on a fresh snapshot, `canUndoArrangement = false`. The original backup is kept whatever happens.
- `confirmArrangement()` adds the signature to `arrangement.confirmed`; `markArrangementSeen()` to `arrangement.seen`; both call `stateChanged?()`.

- [ ] Implement. Run `swift build` and the checks: PASS. Commit `Undo an arrangement, keep the first one, remember which display sets were arranged`.

### Task 7: The preview lines on the real screens

**Files:** Modify `Sources/BridgeCore/Arrangement.swift`, `Tests/BridgeCoreTests/ArrangementChecks.swift`, `Sources/ScreenBridge/AlignmentGuides.swift`, `Sources/ScreenBridge/Model.swift` (`refreshGuides`).

**Interfaces — Produces:**
```swift
extension ScreenRouter {
    /// `guides(from:count:)` with every position measured from its own display's top (left)
    /// edge in this router's arrangement: what an overlay window on that display draws.
    public func localGuides(from origin: String, count: Int = 5) -> [String: [GuideMark]]
}
```
- [ ] Check "Preview lines are drawn from the candidate's own edge, not shifted twice" (§1, §7): `desk`, correction on, `plan = plan(dell, to: now + 12.4)`, `moved = on.applying(plan)`: `moved.localGuides(from: "main")["dell"]` has 5 marks, each `position` in `0..<1920` and equal to the same mark of `moved.guides(from: "main")["dell"]` minus `(-384 + Double(plan.shift))`; for the unmoved router, `localGuides` equals `guides` minus each display's own `bounds.minY`.
- [ ] Run: fails to compile. Implement `localGuides`. Run: PASS.
- [ ] `AlignmentGuides.show(router:displays:main:)` takes its lines from `router.localGuides` (no subtraction of `display.bounds`); windows are still found by `display.number`.
- [ ] `Model.refreshGuides()`: while `candidate != nil`, show `shownRouter` with `correctCursor = true` whatever `showGuides`, the switch and the pause say (§1: the one exception, 校准预览); otherwise as today. `preview`, `cancelArrangement` and the end of `apply` call it.
- [ ] Run `swift build` and the checks: PASS. Commit `Show the candidate arrangement's alignment lines on the screens while a display is dragged`.

### Task 8: The picture's drawing moves out of the view (no behavior change)

**Files:** Create `Sources/ScreenBridge/CrossingDiagramPainter.swift`. Modify `Sources/ScreenBridge/CrossingDiagramView.swift`.

**Interfaces — Produces:**
```swift
struct DiagramLayout {            // was CrossingDiagramView.Layout
    let scale: CGFloat, origin: CGPoint, bounds: CGRect
    init?(_ diagram: CrossingDiagram, in size: CGSize)     // the view's layout(in:)
    func point(_ mm: CGPoint) -> CGPoint
    func rect(_ mm: CGRect) -> CGRect
}
struct DiagramPainter {           // everything `draw(in:layout:)` reads, as plain values
    let diagram: CrossingDiagram, layout: DiagramLayout
    let names: [String: String], highlighted: String?
    var pointer: (at: DiagramPointer, previews: [(edge: ScreenEdge, preview: PointerPreview)], focused: Bool, hint: Bool)?   // nil: not drawn
    func draw(in context: inout GraphicsContext)
}
```
- [ ] Move `draw`, `Layout`, the label helpers it uses and the size constants into the new file; the view builds a `DiagramPainter` in its `Canvas` and keeps state, gestures and accessibility.
- [ ] Run `swift build`. Install, start with `--dry-arrange`, and compare a screenshot of the 跨屏 pane with one taken before this task (three displays, correction on and off): identical. Commit `Move the diagram's drawing into DiagramPainter`.

### Task 9: Dragging displays in the picture

**Files:** Modify `Sources/ScreenBridge/CrossingDiagramView.swift`, `Sources/ScreenBridge/CrossingDiagramPainter.swift`, `Sources/ScreenBridge/SettingsView.swift` (the call site only).

**Interfaces — Consumes:** `Model.drags`, `.candidate`, `.arranging`, `.needsArrangementHint`, `.preview`, `.apply`, `.step`, `.cancelArrangement`; `router.plan`, `router.applying`. **Produces:** new inputs of `CrossingDiagramView`:
```swift
let drags: [String: Result<ArrangementDrag, ArrangementRefusal>]
let candidate: ArrangementPlan?
let busy: Bool, hinting: Bool
let onPreview: (ArrangementPlan?) -> Void, onApply: (ArrangementPlan) -> Void
let onStep: (ArrangementDrag, Double) -> Void, onCancel: () -> Void
```
and of `DiagramPainter`: `var arrangement: (branch: [String], label: String?, selected: String?, hints: [String: String])?`.

Behavior (`diagram` and `router` stay the real ones; they decide hit testing and planning):
- **Which drag** (decided at the press, in the layout of the real diagram): on the arrow (the rect from 8 points left and above its tip to 20 right and 26 below) → the arrow, as today. Else on a display whose `drags` entry is `.success`, and `!busy` → that display. Else on any display → the arrow is put there, as today.
- **A display drag** keeps `(drag, scale, start, from)` from the press: `scale` the layout's points per millimeter, `from = router.position(of: drag)`. Each change: `target = from + (drag.vertical ? Δx : Δy) / scale`, `onPreview(router.plan(drag, to: target, snapping: !NSEvent.modifierFlags.contains(.option)))`. Until the pointer has moved 2 points nothing is previewed; a press released before that selects the display.
- **Release:** `candidate` non-nil and `!changesNothing` → `onApply(candidate)`; otherwise `onCancel()`.
- **Cancel** (§1): ESC (a local key-down monitor installed while a display drag or a pending step is active, key code 53, swallowed), the existing `interrupt()` hooks (window closing, the app resigning active, the real `diagram.screens` changing) and `onDisappear` all call `onCancel()`; the rest of that press moves nothing (the existing `interrupted` guard).
- **While `candidate != nil`** the painter draws `router.applying(candidate).diagram(from: main)` in the layout of the *real* diagram (nothing rescales under the hand), strokes the branch in the accent color 2 points wide, shows the badge 「校准预览」 in place of 已校正/未校正/仅预览, and does not draw the arrow or its landings. Label beside the dragged display: `snap` → 「顶边对齐」/「中心对齐」/「底边对齐」 (stacked: 「左边对齐」/「中心对齐」/「右边对齐」); `clamped` → 「到边界了」.
- **Hint:** while `hinting`, each display that can be dragged carries 「↕ 上下拖动」 (stacked: 「↔ 左右拖动」).
- **Cursor:** an open hand over a display that can be dragged (not over the arrow, not while `busy`), a closed hand during a display drag; every push has its pop, also on `onDisappear` and `interrupt()`.
- **Keyboard** (macOS 14+, as `PointerKeys` today): with a display selected, the arrow keys along its seam call `onStep(drag, ±1)`, with ⇧ `±10`; other arrow keys do nothing; ESC or a press elsewhere clears the selection; the selected display gets the focus ring the arrow has today. With none selected the keys move the arrow.
- **VoiceOver:** the picture's elements come from `accessibilityChildren`: 「演示指针」 with today's value and actions, and one per display that can be dragged: label 「<屏名> 相对 <父屏名>」, value 「中心对齐」 or 「中心低 N 毫米」/「中心高 N 毫米」 (stacked: 「中心靠右」/「中心靠左」), adjustable with `onStep(drag, ±1)`.

- [ ] Implement.
- [ ] Run `swift build`. Install, start with `--dry-arrange`, and by screenshot through `mcp__cua-computer-use__*`: dragging the DELL down moves it in the picture, the lines stay level, colored lines appear on the real screens, the badge reads 校准预览; near the middle it snaps and says 中心对齐; dragged far it stops and says 到边界了; releasing shows the refusal notice (Task 10) and the picture returns; pressing the arrow still drags the arrow; ESC mid-drag returns the display. `--diagnose` afterwards shows the arrangement untouched. Commit `Drag a neighbor display in the picture to where it sits on the desk`.

### Task 10: The pane: position rows, the sentence, the hint, undo

**Files:** Modify `Sources/ScreenBridge/SettingsView.swift`.

**Interfaces — Consumes:** Tasks 5, 6, 9.

- **Rows** (§4): for each link, in today's order: when one of its displays has a `.success` drag whose `link` is this one → `positionRow(drag)`, else today's `offsetRow` unchanged.
  - Label 「<屏名> 相对 <父屏名>」. Second line: 「中心对齐」 when `|C| < 0.05`; else 「中心比<父屏名>低 N mm」/「高」 (stacked 「靠右」/「靠左」), N to one decimal; 「已到能摆的边界」 (orange) after a typed value was clamped; 「屏幕尺寸是估算的，位置可能不准」 (orange) when either display is `unreliable`.
  - Controls: a field (one decimal, positive = lower or further right, `.help` says so), a stepper, 「mm」, 「对齐中心」. `C = drag.centerOffset(at: model.position(of: drag))`.
  - Field: unless `sameAsShown(typed, C)`, `model.apply(router.plan(drag, to: drag.position(centerOffset: typed)))`. Stepper: `model.step(drag, by: ±1)`. 「对齐中心」: `model.apply(plan(drag, to: drag.snapPosition(.center)))`; disabled when `|C| < 0.05` or that plan is `clamped`. All disabled while `model.arranging`.
  - 「校正关闭：偏移已保存，开启后生效。」 stays only when an `offsetRow` is shown with a non-zero offset.
- **Sentence under the picture** (replaces both of today's): when something can be dragged, always, also paused or with correction off: 「把旁边的屏幕拖到和桌上一样高。松手会更改系统设置里的显示器排列（只上下滑动，不换位置）。」 Only stacked seams: 「把上下的屏幕拖到和桌上一样的左右位置。松手会更改系统设置里的显示器排列（只左右滑动，不换位置）。」 Both kinds: 「把旁边的屏幕拖到和桌上一样的位置。松手会更改系统设置里的显示器排列（只沿屏缝滑动，不换位置）。」 Nothing can be dragged: today's sentence about the arrow.
- **Notes** under it, one line each (caption): `model.arrangementNotice` (orange); a display refused as `.loop`: 「<屏名>同时挨着几块屏，摆放请在系统设置的「排列」里调整。」; a seam that can be dragged with under 100 points shared, now or in the candidate: 「<屏名>和<父屏名>挨着的部分很短，很多高度过不去。」; mirroring: 「正在镜像显示，摆放功能已停用。」
- **Hint above the picture** while `model.needsArrangementHint`: 「先把屏幕摆得和桌上一样：上下拖动旁边的屏幕。」 (stacked only: 「左右拖动上下的屏幕」; both: 「拖动旁边的屏幕」) with 「已经一样了」 → `model.confirmArrangement()`. `.onAppear { model.markArrangementSeen() }` on the pane.
- **Undo row** beside 「如何校准…」: 「撤销本次摆放」 (enabled by `model.canUndoArrangement && !model.arranging`) and, when `model.hasOriginalArrangement`, a `Menu` (`ellipsis.circle`) holding 「恢复最初的排列…」, which asks through `confirmationDialog`: 「恢复 ScreenBridge 第一次调整之前的排列？会覆盖现在的排列。」 with 「恢复」/「取消」.
- **如何校准** popover text: 「1. 在图里把旁边的屏幕拖到和桌上一样的位置。拖的时候屏幕上会出现对齐线，隔着屏缝看同号的线连直了再松手。」「2. 之后想再核对，打开「在屏幕上显示对齐线」。各条线朝同一边错开得差不多：再拖一点，或用下面的数字每次调 1 mm。」「3. 中间对齐、越往两头偏得越多：屏幕尺寸不准，填这块屏是几寸。」 then the button, the divider, 「● 黑点是基准点：两屏在系统排列里共用那段边的中点。」 and today's last line.
- **Call site:** `CrossingDiagramView` gets `model.drags`, `model.candidate`, `model.arranging`, `model.needsArrangementHint` and the four `model` methods. `height` grows by the undo row and, when shown, the hint and each note, so the pane still fits without scrolling.

- [ ] Implement.
- [ ] Run `swift build`. Install, start with `--dry-arrange`, screenshots: rows read 「中心对齐」 for the owner's centered desk; the stepper moves the picture and after 0.5 s shows the refusal notice; 「对齐中心」 is dimmed; the hint shows and 「已经一样了」 removes it; the pane is not cut off with the size rows open. Commit `Position rows, the arrangement hint and undo in the 跨屏 pane`.

### Task 11: Menu entry, wording, version

**Files:** Modify `Sources/ScreenBridge/App.swift`, `README.md`, `site/index.html`, `scripts/build-app.sh`.

- [ ] `refreshMenu()`: while `model.hasNewDisplays`, an item 「摆放新接的显示器…」 after 「设置…」 that calls `showSettings()` and selects the 跨屏 pane (`SettingsTabs.selectedTabViewItemIndex = 1`). No window opens by itself (§6).
- [ ] README: the opening line becomes 「只在你拖动摆放屏幕时改系统的显示器排列：沿屏缝滑动，不换位置，可以恢复。不改分辨率和触发角设置。」; 快速使用 step 3, the 校准 section's offset bullets and 「与系统排列及触发角的关系」 describe dragging, the position rows, undo and 恢复最初的排列; a `0.4.0` release note says what was and was not verified. `site/index.html`: the 「跟随系统排列」 card says the same as the README's opening line.
- [ ] `scripts/build-app.sh`: `0.4.0`, `40`.
- [ ] Run `swift build` and the checks: PASS. Commit `0.4.0: arrange displays by dragging them in the picture`.

### Task 12: Verification, then the owner's go-ahead for the real thing

- [ ] `swift run MappingChecks` (PASS, count noted) and `swift build` clean; install; with `--dry-arrange`, repeat the screenshots of Tasks 9 and 10 on the final build and confirm `--diagnose` shows the arrangement untouched.
- [ ] **Stop and ask the owner** before anything below: it changes their display arrangement. Say what will be done and that it will be put back.
- [ ] With consent: save `--diagnose` output (the arrangement before). Start without `--dry-arrange`. Check, each by screenshot and `--diagnose`:
  1. Drag the DELL about 20 mm down and release: its origin in `--diagnose` moved by the plan's whole points, the picture matches, on-screen lines are level across the seam, the pointer lands level.
  2. 「撤销本次摆放」: the origin is exactly as before.
  3. Drag the MacBook (left of main) down: it moves down, not up.
  4. Arrow key and stepper: 1 mm, committed after half a second; 「对齐中心」.
  5. Drag to the boundary: stops, and after release the two displays still share an edge.
  6. Quit and reopen: the position is kept; with protection running throughout, no corner fired and the pointer was not misplaced during a write.
  7. 「恢复最初的排列…」.
- [ ] Put the arrangement back (undo or 恢复最初的排列), and compare `--diagnose` with the saved output; if it differs, tell the owner the saved origins.
- [ ] Report to the owner what was verified, and what was not: a crash between the write and storing the offset (checks only), a full-screen app during a write, sleep or unplugging during a write, loops and mirroring on real hardware, dark appearance, VoiceOver, an Intel Mac.
