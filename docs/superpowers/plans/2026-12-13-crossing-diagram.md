# Crossing Diagram and Calibration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the confirmed review bugs, then put a to-scale diagram of the displays at the top of the 跨屏 settings pane that shows where the pointer lands with and without correction and doubles as the place to calibrate.

**Architecture:** All geometry lives in `BridgeCore` (pure, checked by `swift run MappingChecks`): guide lines with seam identity, physical placement of displays, pointer preview through the real `ScreenRouter.cross`. The app layer (`Sources/ScreenBridge`) only draws that data (SwiftUI `Canvas`) and edits `BridgeConfiguration`. The engine's crossing rules do not change except for the listed bug fixes.

**Tech Stack:** Swift 5.9 tools, macOS 13+, SwiftUI + AppKit, `ObservableObject` model. Checks are a plain executable: each file in `Tests/BridgeCoreTests` exposes `runXChecks() -> Int` using the local `check("name") { ... }`, `XCTFail`, `XCTAssertEqual(_:_:accuracy:)` helpers, summed in `MappingChecks.main` (`Tests/BridgeCoreTests/MappingTests.swift`).

**Spec:** `docs/superpowers/specs/2026-12-13-crossing-diagram-design.md` (read it before any task from Task 6 on). Review findings: `/tmp/screenbridge-review-d82d34a.n8wnx5lc/ScreenBridge-review-zh.md` (numbers below refer to it).

## Global Constraints

- Branch `fix/review-findings`; never merge to `main`. Never change macOS settings (Dock prefs etc.). Never modify `~/.claude/CLAUDE.md`.
- Run `swift run MappingChecks 2>&1 | grep -E "FAIL|error:|checks"` after every task; expected last line `N mapping checks: PASS`. A new check must fail (or not compile) before its implementation exists.
- Build and install with `pkill -x ScreenBridge; ./scripts/build-app.sh --install` (the script refuses while the app runs). Do not run anything in `Tests/LiveChecks` or `scripts/check-crossing.py`.
- User-facing text is Chinese, plain wording; code comments English. No new dependencies.
- `BridgeConfiguration` must keep decoding every earlier saved format; a missing `correctCursor` still decodes as `false`.
- Stored calibration stays `pairs[ScreenLink.id] = PairCalibration(alignment, offset)`; offset is millimeters, "second display relative to first", positive = second display lower (or further right for stacked displays).
- Final version: `0.3.0`, `CFBundleVersion` `38` (in `scripts/build-app.sh`), with a README release note.

## Review Focus

1. A value typed into any numeric field that is huge, negative, zero, or cleared (offset, inches, width/height, 保护区域, 触发区域): the app must not crash and must not persist an invalid configuration. → Tasks 1, 7, 8.
2. A saved start/center/end alignment for a pair whose displays are not connected at upgrade: kept as is, converted when they reconnect, and converting twice changes nothing. → Task 7.
3. One display only, or displays unplugged while settings are open: the diagram shows what is connected with no crossing lines, nothing crashes, the four corners keep working. → Tasks 6, 11.
4. Stacked (top/bottom) displays: lines are columns, offsets read 往左/往右, the diagram places the lower display by the same rule. → Tasks 9, 10.
5. A very large offset (thousands of mm) or a looped arrangement: the diagram still fits its frame and marks the inconsistent seam instead of drawing a false straight line. → Tasks 10, 11.

---

## Part A: confirmed bugs

### Task 1: Area inputs cannot hold an invalid number (finding 1)

**Files:** Modify `Sources/BridgeCore/Routing.swift`, `Sources/ScreenBridge/SettingsView.swift` (`CornersPane.area`), `Sources/ScreenBridge/CornerZones.swift`; Test `Tests/BridgeCoreTests/DisplayChecks.swift`.

**Interfaces — Produces:** `public static func BridgeConfiguration.clamped(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double` (non-finite → `fallback`; otherwise clamped and rounded to a whole number).

- [ ] Check "Area values are clamped": `clamped(1e20, to: 1...48, fallback: 4) == 48`, `clamped(-5, to: 0...200, fallback: 48) == 0`, `clamped(.nan, to: 1...48, fallback: 4) == 4`, `clamped(12.4, to: 1...48, fallback: 4) == 12`. Run, see it fail to compile.
- [ ] Implement `clamped`. In `CornersPane.area`, wrap the binding so every write goes through `clamped` (ranges `0...200` fallback `48`, `1...48` fallback `4`). In `CornerZonesCanvas` replace every `Int(x.rounded())` with a helper that formats a finite value and never traps.
- [ ] Run checks (PASS), commit `Clamp corner area inputs`.

### Task 2: Only covered corners guard an edge (finding 3)

**Files:** Modify `Sources/BridgeCore/HotCorners.swift`, `Sources/ScreenBridge/HotCornerSupport.swift`, `Sources/ScreenBridge/CursorEngine.swift`; Test `Tests/BridgeCoreTests/HotCornerChecks.swift`.

**Interfaces — Produces:**
```swift
public struct HotCornerLayout {
    public let bounds: CGRect                 // the main display
    public let targets: [HotCornerTarget]
    public let covered: Set<ScreenCorner>     // corners a neighbor touches (ScreenCorner.isCovered)
    public init(bounds: CGRect, targets: [HotCornerTarget], neighbors: [CGRect])
    /// Corners that hold a crossing: configured, modifiers match, and covered.
    public func protectedCorners(previous: CGPoint, flags: UInt64) -> Set<ScreenCorner>
}
```
`HotCornerSupport` keeps `bounds`/`targets`/`summary` and gains `let layout: HotCornerLayout`; its `protectedCorners` forwards to it. In `CursorSession.enterCorner`, `cornerBarrier.arm(corner)` runs only when `cornerSupport.layout.covered.contains(corner)`. The action still fires for every configured corner.

- [ ] Check "An exposed corner triggers but does not hold a crossing": main `0,0,2048,1152`; right display `2048,20,1080,1920` (top 20 pt lower); top-right configured. `layout.covered` is empty; `protectedCorners(previous: (2045,30), flags: 0)` is empty; `ScreenRouter.cross(previous: (2046,30), proposed: (2050,30), delta: (4,0), protectedCorners: layout.protectedCorners(...))` is not `.hold`. With the right display at `y: -384` the corner is covered and the same call returns `.hold`. Run, fail.
- [ ] Implement, run checks (PASS), commit `Exposed corners trigger without guarding the edge`.

### Task 3: Edge resistance counts only outward push on one edge (finding 5)

**Files:** Modify `Sources/BridgeCore/Mapping.swift`, `Sources/ScreenBridge/CursorEngine.swift` (`.beyond` case and the top of event handling); Test `Tests/BridgeCoreTests/ReviewChecks.swift` (update the existing resistance checks to the new API).

**Interfaces — Produces:**
```swift
public enum ScreenEdge: Equatable { case left, right, top, bottom
    /// The edge of `bounds` a pointer leaves to reach `target` (a point outside it); nil if inside.
    public static func leaving(_ bounds: CGRect, toward target: CGPoint) -> ScreenEdge?
    /// The component of `delta` pointing out through this edge (negative = inward).
    public func outward(_ delta: CGPoint) -> Double
}
public struct EdgeResistance {   // distance 36, window 400 ms unchanged
    public mutating func passes(edge: ScreenEdge, delta: CGPoint, at time: UInt64) -> Bool
    /// Any other pointer event: inward motion relative to the edge being pushed starts over.
    public mutating func observe(delta: CGPoint)
    public mutating func reset()
}
```
`passes` adds `max(0, edge.outward(delta))`; a different edge than the last call, an inward component, or a pause over the window resets first. The engine calls `passes(edge: ScreenEdge.leaving(cornerSupport.bounds, toward: target) ...)` in the `.beyond` case and `observe(delta:)` for every event that does not reach that case.

- [ ] Checks: (a) 1 pt outward with 40 pt along the edge does not pass; (b) 20 outward, `observe(delta:)` 5 inward, 16 outward does not pass; (c) nine 4 pt outward pushes within the window pass on the ninth; (d) 20 on `.right` then 20 on `.bottom` does not pass; (e) tangential-only `observe` between outward pushes does not reset. Run, fail.
- [ ] Implement, run checks (PASS), commit `Edge resistance counts outward push on one edge`.

### Task 4: A damaged setting no longer wipes the rest (finding 9)

**Files:** Modify `Sources/BridgeCore/Routing.swift` (`BridgeConfiguration.init(from:)`, `load`), `Sources/ScreenBridge/Model.swift` (init); Test `Tests/BridgeCoreTests/ReviewChecks.swift`.

**Interfaces — Produces:** `public static func BridgeConfiguration.load(_ data: Data?) -> BridgeConfiguration` unchanged in signature; decoding becomes per field and per dictionary entry (an unreadable entry is dropped, an unreadable scalar takes its default). `public static func BridgeConfiguration.readable(_ data: Data) -> Bool` (true when the data is a JSON object in the current or legacy format).

- [ ] Check "One unreadable entry keeps the others": JSON with `sizes` for two displays, `pairs` with one valid pair and one whose `offset` is the string `"x"`, `corner: 48`, `corners: {"tr": {"action": 2, "modifiers": 0}}`, `correctCursor: true` → loaded config has both sizes, the valid pair, the corner setting, `correctCursor == true`, and lacks the bad pair. Check `readable(Data("garbage".utf8)) == false`. Run, fail.
- [ ] Implement lossy decoding. In `Model.init`: when stored data exists and `readable` is false, copy it to the UserDefaults key `configuration.unreadable` before anything is saved.
- [ ] Run checks (PASS), commit `Keep readable settings when one entry is damaged`.

### Task 5: Small fixes (findings 6, 11, 12)

**Files:** Modify `Sources/BridgeCore/EDID.swift`, `Sources/BridgeCore/HotCorners.swift`, `Sources/ScreenBridge/DisplayEDID.swift`, `Sources/ScreenBridge/SettingsView.swift` (`CornerPicker`), `Sources/ScreenBridge/Model.swift`, `Sources/ScreenBridge/CornerActions.swift`; Test `Tests/BridgeCoreTests/DisplayChecks.swift`.

**Interfaces — Produces:**
- `public static func EDIDInfo.match(vendor: UInt32, product: UInt32, serial: UInt32, in all: [EDIDInfo]) -> EDIDInfo?`: same vendor and product; an equal non-zero serial wins; otherwise the only candidate, and only if either serial is 0; two different non-zero serials never match. `DisplayEDID.info` calls it.
- `public static func HotCornerTarget.modifierLabel(_ flags: UInt64) -> String`: `"无修饰键"` for 0, otherwise the held keys in the order ⌃⌥⇧⌘ (bits 18, 19, 17, 20), e.g. `"⌥⌘"`. `CornerPicker` lists none + the four single keys, plus the current value when it is a combination.
- `ScreenSaverHold.shared.release()` is called from `Model.pause()` and from `Model.saveAndApply()` when no configured corner has action 6.

- [ ] Checks: serial 22 vs a single candidate with serial 11 → nil; serial 0 vs single candidate → match; two candidates, one equal serial → that one. `modifierLabel((1<<20)|(1<<19)) == "⌥⌘"`, `modifierLabel(0) == "无修饰键"`. Run, fail.
- [ ] Implement, run checks (PASS), commit `EDID serial match, combined modifier labels, release the screen saver hold`.

### Task 6: One display: the four corners keep working (owner decision 2)

**Files:** Modify `Sources/BridgeCore/Routing.swift` (`ScreenRouter.validation`), `Sources/ScreenBridge/Model.swift` (`resume`, `toggle`, `saveAndApply`, `reloadDisplays`, `runningStatus`), `Sources/ScreenBridge/SettingsView.swift` (CrossingPane note); Test `Tests/BridgeCoreTests/RoutingChecks.swift`.

**Interfaces — Produces:**
- `ScreenRouter.validation: String?` — configuration errors only (areas; with correction on and at least one link: sizes, offsets finite, overlap). No error for fewer than two displays or no shared edge. The `abs(offset) <= 3000` limit is dropped (finite only; Task 7 needs it).
- `ScreenRouter.crossingUnavailable: String?` — `"只连接了一块显示器，跨屏功能等待外接显示器。"` for one display, `"未发现可跨越的共享边缘，请检查系统显示器排列。"` for no links, else nil.
- `Model.runningStatus`: `"单屏：只执行触发角"` when `router.crossingUnavailable != nil`. Zero displays keeps the existing wait-for-displays path (guard on `displays.isEmpty`).

- [ ] Checks: a one-display router has `validation == nil`, non-nil `crossingUnavailable`, and `cross(...)` returns `.none`; two displays with a shared edge have `crossingUnavailable == nil`; an offset of 5000 with overlapping areas is not a validation error. Run, fail.
- [ ] Implement; in CrossingPane show `crossingUnavailable` as a note above the controls.
- [ ] Run checks (PASS), commit `Single display: corners keep working, crossing waits`.

---

## Part B: the diagram (spec sections 设计 and 所有者的决定)

### Task 7: Auto alignment only: convert saved modes to offsets (decision 4)

**Files:** Modify `Sources/BridgeCore/Routing.swift`, `Sources/ScreenBridge/Model.swift` (init after the first `reloadDisplays`, and `reloadDisplays`); Test `Tests/BridgeCoreTests/ReviewChecks.swift`.

**Interfaces — Produces:**
- `public func BridgeConfiguration.convertingAlignments(for links: [ScreenLink]) -> BridgeConfiguration`: for each given link whose saved alignment is not `"auto"`, `offset = link.secondOrigin(calibration: saved, branching: false) − link.secondOrigin(calibration: PairCalibration(alignment: "auto", offset: 0), branching: false)`, alignment `"auto"`; pairs for other links untouched; no clamping. Idempotent.
- `public func ScreenLink.neighborShift(offset: Double, main: String) -> Double`: movement of the non-main display in the diagram, positive = down (or right for stacked): `offset` when the neighbor is `second`, `−offset` when it is `first`; when neither is main the neighbor is `second`.
- `ScreenLink.secondOrigin` keeps reading legacy modes (existing checks rely on `"center"`).
- `Model` applies `convertingAlignments(for: links)` whenever displays load; `setAlignment` and the alignment picker are removed in Task 11.

- [ ] Checks: for the main/dell fixture in ReviewChecks with `"center"` and offset 3, the converted config has alignment `"auto"` and `counterpart(of: y, on: link)` equal before and after for y in 100, 576, 1000 (accuracy 0.001); converting twice equals converting once; a pair whose link is not in `links` is unchanged; `neighborShift(offset: 5, main: link.first.id) == 5` and `== -5` with `main: link.second.id`. Run, fail.
- [ ] Implement, run checks (PASS), commit `Convert saved alignment modes to an automatic offset`.

### Task 8: Sizes by diagonal inches; new installs correct by default (decisions 3, 5)

**Files:** Modify `Sources/BridgeCore/Routing.swift`, `Sources/ScreenBridge/Model.swift`, `Sources/ScreenBridge/SettingsView.swift` (size rows only; pane layout is Task 11); Test `Tests/BridgeCoreTests/DisplayChecks.swift`.

**Interfaces — Produces:**
- `public init?(diagonalInches: Double, pixelWidth: Double, pixelHeight: Double)` on `PhysicalSize` (nil unless inches is finite and in `3...200` and the result is `valid`; `landscape` set from the pixels, nil when square) and `public var diagonalInches: Double`.
- `Model.setDiagonal(_ inches: Double, display: Display)`: ignored when within 0.05 of the current diagonal or invalid; otherwise stores the size (same "back to the reported size = automatic" rule as `setDimension`).
- `Model.init`: when UserDefaults has no `configuration` data at all, after displays are enumerated and before the first save, `config.correctCursor = displays.allSatisfy { $0.sizeFromEDID || $0.sizePlausible }`.
- Size row UI: display name with source caption; one bordered field `[ 27 ] 英寸` with help text `就是买屏幕时说的几寸`; `自动` button; a nested DisclosureGroup `高级：直接填宽高（mm）` holding today's width/height fields. The 屏幕尺寸 section shows whether or not correction is on.

- [ ] Checks: `PhysicalSize(diagonalInches: 27, pixelWidth: 5120, pixelHeight: 2880)` → width 597.7, height 336.2 (accuracy 0.1), landscape true; portrait pixels 2160×3840 → width 336.2, height 597.7; inches 0, −1, 1e9, NaN → nil; `PhysicalSize(width: 595, height: 335).diagonalInches` ≈ 26.88 (accuracy 0.01). Run, fail.
- [ ] Implement, run checks (PASS), commit `Screen size by diagonal inches; new installs correct by default`.

### Task 9: Guide lines carry their seam; every seam gets lines (spec 布局规则; finding 10)

**Files:** Modify `Sources/BridgeCore/Routing.swift` (`GuideMark`, `guides`, extract segment selection from `cross`), `Sources/ScreenBridge/AlignmentGuides.swift`; Test `Tests/BridgeCoreTests/DisplayChecks.swift`.

**Interfaces — Produces:**
```swift
public struct GuideMark: Equatable {
    public let index: Int          // 0..<count; same index and group = one continuing line
    public let vertical: Bool      // false: a row; true: a column
    public let position: Double    // global points along the seam direction
    public let seam: String?       // ScreenLink.id the line crossed to get here; nil where it starts
    public let source: String      // display id the line came from across `seam` (own id where it starts)
    public let secondary: Bool     // started from a seam the main display's lines cannot reach
}
public func guides(from origin: String, count: Int = 5) -> [String: [GuideMark]]
/// Whether a row/column at `tangent` on `source` crosses `link` (rather than a
/// competing link on the same edge): the rule `cross` uses for split edges.
func routes(_ tangent: Double, over link: ScreenLink, from source: String) -> Bool
```
Rules: main-display lines propagate as today but only over links where `routes` is true. Then every link no mark crossed gets its own `count` lines starting on `link.first` (`secondary: true`): at the fifths of `link.first`'s span; if none of those has a counterpart, at the same fractions of the shared segment `[sharedStart, sharedEnd]`. `AlignmentGuides` draws secondary lines at 55% opacity and keeps the numbering.

- [ ] Checks: (a) fork fixture (`tall` 0,0,1000,1000 at 300 mm high; `upper` 1000,0,800,500 at 300 mm high; `lower` 1000,500,800,500 at 150 mm high; correction on; the tall–upper pair `"start"`, so the row at y≈667 has a physical counterpart on `upper` at y≈333): that row's mark exists on `lower` and not on `upper`; (b) L layout main + B right + C below B: C has marks with `secondary == true`, `vertical == true`, `seam == key(B,C,vertical:true)`; (c) a neighbor sharing only 40 pt of a 1152 pt edge still gets at least 3 marks; (d) the existing three guide checks still pass. Run, fail.
- [ ] Implement, run checks (PASS), commit `Guides carry their seam and cover every seam`.

### Task 10: Diagram model and pointer preview

**Files:** Create `Sources/BridgeCore/CrossingDiagram.swift`; Test: create `Tests/BridgeCoreTests/DiagramChecks.swift` (`runDiagramChecks()`, added to `MappingChecks.main`).

**Interfaces — Consumes:** `guides`, `routes`, `ScreenLink.secondOrigin`, `ScreenRouter.cross`, `ScreenEdge`.
**Produces:**
```swift
public struct CrossingDiagram {
    public struct Screen: Equatable { public let id: String; public let frame: CGRect }   // mm; origin = main display's top-left
    public struct Line: Equatable {      // one guide on one display
        public let index: Int, screen: String, seam: String?, vertical: Bool, secondary: Bool
        public let position: Double      // mm, diagram coordinates (y for rows, x for columns)
        public let deviation: Double     // mm from level with the same line on `GuideMark.source`; 0 where it starts
    }
    public struct Seam: Equatable {
        public let id: String, first: String, second: String, vertical: Bool
        public let anchorFirst: CGPoint, anchorSecond: CGPoint   // mm: middle of the shared segment on each side
        public let conflicting: Bool     // a loop placed this pair by another path and this seam disagrees (> 0.5 mm)
    }
    public let screens: [Screen], lines: [Line], seams: [Seam]
    public var bounds: CGRect            // union of screen frames
    /// A global point on some display, in diagram millimeters.
    public func point(_ global: CGPoint, on screens: [ScreenNode]) -> (screen: String, point: CGPoint)?
}
public enum PointerPreview: Equatable {
    case lands(screen: String, at: CGPoint, deviation: Double)   // ordinary crossing (mm)
    case nearestEnd(screen: String, at: CGPoint)                 // candidate entry, crossBeyond on
    case leftToSystem                                            // beyond the neighbor, crossBeyond off
    case noNeighbor
}
extension ScreenRouter {
    public func diagram(from origin: String, count: Int = 5, gap: Double = 24) -> CrossingDiagram
    public func pointerPreview(from origin: String, at tangent: Double, toward edge: ScreenEdge,
                               in diagram: CrossingDiagram) -> PointerPreview
}
```
Placement: breadth-first from `origin` at (0,0). Across a left/right link the second display's top is `first.top + secondOrigin(...)` (mm) and it sits `gap` mm to the right; going from second to first negate. Stacked links likewise with x and y exchanged. Placement ignores `configuration.correctCursor`. `pointerPreview` synthesizes one event at the edge (previous 2 pt inside, proposed on the neighbor when a display contains the point 1 pt outside, otherwise clamped 1 pt inside with an outward delta of 4) and maps the result of `cross(previous:proposed:delta:protectedCorners: [])`: `.move` → `.lands`; `.beyond` → `.nearestEnd` when `crossBeyond`, else `.leftToSystem`; `.none` → `.lands` on the same global row when a neighbor contains it, `.leftToSystem` when a link exists on that edge, else `.noNeighbor`.

- [ ] Checks, fixture: main `0,0,2048,1152` 595×335 mm; mac `-1512,85,1512,982` 301×196; dell `2048,-384,1080,1920` 336×597; no saved pairs.
  - Correction off (deviation positive = lands lower than level): mac line 2 (index 1) is +17.5 and line 4 is −17.5; dell line 1 is −7.7 and line 5 is +7.7 (accuracy 0.6); line 3 is 0 on both.
  - Correction on: every deviation is 0 (accuracy 0.01); mac has 3 lines (1 and 5 fall outside its 196 mm); dell 5.
  - Screen frames are identical with correction on and off; anchors identical in both modes with offset 0.
  - Offset +10 on main↔dell moves the dell frame down 10 mm and its lines stay level with correction on.
  - Stacked fixture (top `0,0,1600,900`, bottom `100,900,1400,800`): lines are `vertical`, bottom is placed below by `gap`.
  - Loop fixture (2×2 grid of equal displays, one seam given offset 20): exactly one seam is `conflicting`.
  - `pointerPreview` on main toward `.right` at y 576 → `.lands` on dell, deviation 0 with correction on; toward `.left` at y 20 with `crossBeyond` on → `.nearestEnd` on mac, off → `.leftToSystem`; toward `.top` → `.noNeighbor`.
  - Offset 5000 on a pair: `diagram.bounds` is finite and all frames are finite.
  Run, fail.
- [ ] Implement, run checks (PASS), commit `Crossing diagram model and pointer preview`.

### Task 11: The 跨屏 pane: diagram on top, one offset row per seam

**Files:** Create `Sources/ScreenBridge/CrossingDiagramView.swift`; Modify `Sources/ScreenBridge/SettingsView.swift` (`CrossingPane`), `Sources/ScreenBridge/Model.swift` (remove `setAlignment`, `nudge`; add `diagram`, `mainID`), `Sources/ScreenBridge/AlignmentGuides.swift` (share the line colors), `Sources/ScreenBridge/App.swift` only if the window does not follow the pane width.

**Interfaces — Consumes:** Task 10 types; `ScreenLink.neighborShift`; `Model.setOffset`, `resetPair`, `setDiagonal`.
**Produces:** `struct CrossingDiagramView: View { let diagram: CrossingDiagram; let router: ScreenRouter; let main: String; let displays: [Display]; let corrected: Bool; let highlighted: String? }` with `@State` for the pointer's fraction of the main display (default 0.5).

Behavior and copy (exact strings):
- Pane width 720; the diagram scales `diagram.bounds` to fit 688×260 with 12 pt padding; at most 4× magnification so one small display does not fill the pane.
- Screens: rounded rectangles, name and `宽×高 mm` below. Lines: numbered, colors shared with the on-screen guides, dashed connector across each seam, label at the neighbor end: `0 mm`, or `高 X mm` / `低 X mm` (one decimal; for columns `左` / `右`). Secondary lines at 55% opacity. Anchors: two dots per seam with help `基准点：偏移为 0 时，在系统设置的排列里对齐这一点，打开校正后就不用再调。` A conflicting seam shows `这条缝的校准与其他缝不一致` and no deviation labels.
- Mode badge: `已校正` / `未校正`.
- Pointer: a draggable marker on the main display (drag along the seam direction; up/down or left/right arrow keys move it 1% when focused; accessibility label `演示指针`). For each side with a link: `.lands` → a dot on the neighbor with the deviation; `.nearestEnd` → a hollow dot with `满足条件时从这里进入（从主屏出去要持续推一下）`; `.leftToSystem` → `交给 macOS：可能在原来那一行过去，或停在边缘`; `.noNeighbor` → nothing.
- Under the diagram: `线跨过屏缝是直的，指针横着过去就落在同样的高度。未校正时离基准点越远偏得越多，这是系统按「点」对齐的结果。` and `图是按设置推算的。实际是否对齐，打开下面的「在屏幕上显示对齐线」，跨过屏缝看是否连直：全部同向偏同样多，调偏移；中间直、两头越偏越多，查屏幕尺寸。` When `!model.enabled`: `ScreenBridge 未启用：图按当前设置演示，实际仍是系统原生落点。`
- Controls below, in this order: the switch `跨屏位置校正` with subtitle `按屏幕实际尺寸换算，指针跨过去后停在和原来一样高的地方。`; one row per `model.links` (sorted by `first.bounds.minX`, then `minY`) titled `A ↔ B` with the offset field (bordered, mm), stepper (1 mm, range −3000...3000 for new input only), direction text from `neighborShift` (`<邻屏名> 往下 X mm` / `往上`; stacked: `往右` / `往左`; empty at 0) and `恢复`; hovering a row sets `highlighted` to its link id; rows stay enabled with correction off, with the caption `校正关闭时，偏移只改变图上的偏差，实际落点仍是系统原生。`; then `在屏幕上显示对齐线`, `超出邻屏范围时也能跨屏`, and the 屏幕尺寸 section from Task 8. The `调整哪两块屏` and `对齐` pickers are gone.
- One display or no links: the diagram shows the connected displays, no lines, and `model.router.crossingUnavailable`.
- When a display's size is neither from the EDID, nor manual, nor plausible (`!sizeFromEDID && !sizePlausible`), the 屏幕尺寸 section starts expanded with the line `有显示器的尺寸读数不可靠，请填写它的英寸数，否则校正可能不准。`

- [ ] Implement the view and the pane. `swift build` must succeed and checks stay PASS.
- [ ] Install; open 设置 › 跨屏 with the computer-use tools; capture the pane with correction on and off, and with an offset of 10 on one seam (restore to 0 afterwards). Verify against the list above: lines straight and `0 mm` when on; bent with millimeter labels when off; the dell frame moves with the offset; hover highlight; window is 720 wide and other panes still 540; light and dark appearance both legible.
- [ ] Turn on 在屏幕上显示对齐线 and capture all displays: numbers and colors match the diagram.
- [ ] Commit `Crossing pane: to-scale diagram with per-seam offsets`.

### Task 12: Release notes, version, final verification

**Files:** Modify `README.md`, `scripts/build-app.sh`.

- [ ] README: replace the calibration rules (the lines about 对齐线, 屏幕尺寸, 微调) with the new behavior (diagram, per-seam offset, inches, single display, default on for new installs); add a `0.3.0` note listing the fixes of Part A by behavior; update the check count.
- [ ] Set version `0.3.0`, build `38`; `swift run MappingChecks` PASS; `./scripts/build-app.sh --install`.
- [ ] Live: confirm the Accessibility grant survived (`菜单栏状态` shows enabled, not a permission request), the saved configuration still loads (corners `tr`/`tl` intact via `defaults export local.screenbridge.app -`), and the top-right corner still opens Mission Control (ask the owner to confirm by hand; do not drive the real pointer).
- [ ] Commit `ScreenBridge 0.3.0`.

## Not in this plan

Findings 2 (resistance when macOS already moved the pointer across), 4 (diagonal misroute in an L layout with correction off), 7 (stale live-check script), 8 (private actions failing silently), 13 (README first page beyond the calibration rules), the three unverified risks, and the architecture refactors. They stay on the list for a follow-up plan.
