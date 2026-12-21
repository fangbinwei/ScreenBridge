import SwiftUI
import BridgeCore

// Settings follow HIG › Patterns › Settings (macOS): toolbar panes (see
// SettingsWindow), grouped forms, switches for the settings that govern a group,
// changes applied immediately, nothing critical at the bottom of the window.

private let paneWidth: CGFloat = 540

/// 通用: the master switch, permission, displays, menu bar icon.
struct GeneralPane: View {
    @ObservedObject var model: Model
    private var running: Binding<Bool> {
        Binding(get: { model.enabled || model.waitingForDisplays }, set: { _ in model.toggle() })
    }
    var body: some View {
        Form {
            Section {
                Toggle(isOn: running) {
                    Text("启用 ScreenBridge")
                    Text(model.status)
                }
                .toggleStyle(.switch)
                .disabled(!model.trusted || (!running.wrappedValue && model.validation != nil))
                if !model.trusted {
                    LabeledContent("需要辅助功能权限才能监听鼠标。") {
                        Button("授予权限…") { model.authorize() }
                    }
                }
                if let error = model.validation {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            Section("显示器") {
                ForEach(model.displays) { screen in
                    Label {
                        Text(model.displayLabel(screen.id))
                        Text("\(Int(screen.bounds.width))×\(Int(screen.bounds.height))")
                    } icon: {
                        Image(systemName: screen.bounds.height > screen.bounds.width ? "rectangle.portrait" : "display")
                    }
                }
            }
            Section {
                Toggle(isOn: $model.showMenuBarIcon) {
                    Text("在菜单栏显示图标")
                    Text("隐藏后可从 Spotlight 打开设置。")
                }.toggleStyle(.switch)
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth, height: 380)
    }
}

/// A numeric TextField publishes each valid prefix. Keep partial input local so
/// typing "120" cannot submit separate display moves for 1, 12 and 120 mm.
struct PositionDraft {
    var text: String?

    mutating func finish(center: Double, locale: Locale) -> Double? {
        defer { text = nil }
        guard let text else { return nil }
        let number = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard number.allSatisfy({ $0.isNumber || ".+-".contains($0) }),
              let value = Double(number), value.isFinite,
              !BridgeConfiguration.sameAsShown(value, center) else { return nil }
        return value
    }
}

private struct PositionField: View {
    let center: Double
    let drag: ArrangementDrag
    let focus: FocusState<String?>.Binding
    let apply: (Double) -> Void
    @Environment(\.locale) private var locale
    @State private var draft = PositionDraft()

    private func finish() {
        if let value = draft.finish(center: center, locale: locale) { apply(value) }
    }

    var body: some View {
        let formatted = center.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...1)))
        TextField("位置", text: Binding(get: { draft.text ?? formatted }, set: { draft.text = $0 }))
            .textFieldStyle(.roundedBorder).labelsHidden()
            .frame(width: 64).multilineTextAlignment(.trailing)
            .focused(focus, equals: drag.link)
            .onSubmit { finish() }
            .onChange(of: focus.wrappedValue) { if $0 != drag.link { finish() } }
            .onChange(of: drag) { _ in draft.text = nil }
            .onDisappear { draft.text = nil }
            .onExitCommand { draft.text = nil; focus.wrappedValue = nil }
            .help(drag.vertical ? "正数：这块屏的中心更靠右" : "正数：这块屏的中心更低")
    }
}

/// 跨屏: the correction switch with a to-scale picture of the displays, in which a
/// neighbor is dragged to where it sits on the desk, and one row per seam between
/// displays: where the neighbor is against its parent (or, for a display that cannot be
/// dragged, the seam's offset). Screen sizes are read from the displays; a size row
/// appears only for a display whose reading cannot be trusted, one already filled in by
/// hand, or on request from 如何校准. Explanations live behind 如何校准; the pane stays short.
struct CrossingPane: View {
    @ObservedObject var model: Model
    @State private var helpShown = false
    /// The seam whose row the pointer is over, or whose field has the keyboard.
    @State private var hovered: String?
    @FocusState private var editing: String?
    /// The seam whose last typed offset was refused.
    @State private var refused: String?
    /// The seam whose last typed position lay beyond what the arrangement allows.
    @State private var clamped: (link: String, position: Double)?
    @State private var restoreAsked = false
    /// This pane is the selected one (it stays so while its window is closed).
    @State private var shown = false
    /// The displays that can be dragged, by the seam each slides along.
    private var dragsByLink: [String: ArrangementDrag] {
        var result: [String: ArrangementDrag] = [:]
        for case .success(let drag) in model.drags.values { result[drag.link] = drag }
        return result
    }
    /// Which way the displays that can be dragged slide: beside the parent (up and
    /// down), stacked on it (left and right).
    private var slides: (beside: Bool, stacked: Bool) {
        let drags = dragsByLink.values
        return (drags.contains { !$0.vertical }, drags.contains(where: \.vertical))
    }
    /// Under the picture: what dragging does, said always, also paused or with
    /// correction off. Nil when nothing can be dragged.
    private var arrangeSentence: String? {
        switch slides {
        case (true, true): "把旁边的屏幕拖到和桌上一样的位置。松手会更改系统设置里的显示器排列（只沿屏缝滑动，不换位置）。"
        case (false, true): "把上下的屏幕拖到和桌上一样的左右位置。松手会更改系统设置里的显示器排列（只左右滑动，不换位置）。"
        case (true, false): "把旁边的屏幕拖到和桌上一样高。松手会更改系统设置里的显示器排列（只上下滑动，不换位置）。"
        case (false, false): nil
        }
    }
    private var hintText: String {
        switch slides {
        case (true, true): "先把屏幕摆得和桌上一样：拖动旁边的屏幕。"
        case (false, true): "先把屏幕摆得和桌上一样：左右拖动上下的屏幕。"
        default: "先把屏幕摆得和桌上一样：上下拖动旁边的屏幕。"
        }
    }
    /// What the picture cannot say by itself, one line each.
    private var arrangementNotes: [String] {
        var notes: [String] = []
        for display in model.displays {
            if case .failure(.loop)? = model.drags[display.id] {
                notes.append("\(display.name) 同时挨着几块屏，摆放请在系统设置的「排列」里调整。")
            }
        }
        // Keep one row per existing short edge throughout a drag. A newly short
        // edge borrows the instruction line below, so the window never resizes.
        for link in links where link.shortEdge {
            guard let drag = dragsByLink[link.id] else { continue }
            if let plan = model.candidate, plan.drag.link == link.id, !plan.shortEdge {
                notes.append("预览中，\(model.displayName(drag.screen)) 和 \(model.displayName(drag.parent)) 相接的边缘已加长。")
            } else {
                notes.append(shortEdgeMessage(drag))
            }
        }
        if model.displaysMirrored { notes.append("正在镜像显示，摆放功能已停用。") }
        return notes
    }
    private func shortEdgeMessage(_ drag: ArrangementDrag) -> String {
        "\(model.displayName(drag.screen)) 和 \(model.displayName(drag.parent)) 相接的边缘很短，指针可能不容易跨过去。"
    }
    private var newShortEdge: ArrangementDrag? {
        guard let plan = model.candidate, plan.shortEdge,
              let link = links.first(where: { $0.id == plan.drag.link }),
              !link.shortEdge else { return nil }
        return plan.drag
    }
    /// Only the foreground settings pane counts as seen.
    private var onScreen: Bool {
        shown && NSApp.windows.contains { $0.isKeyWindow && $0.contentViewController is SettingsTabs }
    }
    private var links: [ScreenLink] {
        model.links.sorted {
            $0.first.bounds.minX == $1.first.bounds.minX ? $0.first.bounds.minY < $1.first.bounds.minY
                                                         : $0.first.bounds.minX < $1.first.bounds.minX
        }
    }
    /// No size worth converting with (no data of its own, a stand-in, out of range, or
    /// the wrong shape), and none filled in.
    private func unreliable(_ display: Display) -> Bool {
        !display.sizeTrusted && model.config.sizes[display.id] == nil
    }
    /// Listed whether or not the sizes were asked for: unreliable, or filled in by hand.
    private func needsSizeRow(_ display: Display) -> Bool {
        unreliable(display) || model.config.sizes[display.id] != nil
    }
    /// The displays that get a size row. One display alone has nothing to convert.
    private var sizeDisplays: [Display] {
        guard !links.isEmpty else { return [] }
        return model.displays.filter { model.sizesRequested || needsSizeRow($0) }
    }
    /// The window follows the pane: as tall as its rows need, never taller than the screen.
    private var height: CGFloat {
        var rows: CGFloat = links.isEmpty ? 390 : 574
        // A position row always has its second line.
        for link in links { rows += dragsByLink[link.id] == nil ? 46 : 58 }
        // The lines above and under the picture.
        if model.needsArrangementHint && !links.isEmpty { rows += 30 }
        if model.arrangementNotice != nil { rows += 22 }
        if model.rehearsal { rows += 22 }
        rows += CGFloat(links.isEmpty ? (model.displaysMirrored ? 1 : 0) : arrangementNotes.count) * 22
        let sized = sizeDisplays
        if !sized.isEmpty { rows += 84 + CGFloat(sized.count) * 48 + (sized.contains(where: unreliable) ? 30 : 0) }
        return min(rows, (NSScreen.main?.visibleFrame.height ?? 900) - 110)
    }

    var body: some View {
        Form {
            Section {
                if !links.isEmpty {
                    Toggle(isOn: $model.config.correctCursor) {
                        Text("跨屏位置校正")
                        Text("按屏幕实际尺寸换算，跨过去后高度不变。")
                    }.toggleStyle(.switch)
                    Toggle(isOn: $model.config.crossBeyond) {
                        Text("超出邻屏范围时也能跨屏")
                        Text("从主屏出去要多推一下。")
                    }.toggleStyle(.switch)
                }
                if let main = model.mainID {
                    // One row: the picture with what belongs to it, no dividers between.
                    VStack(alignment: .leading, spacing: 6) {
                        if model.needsArrangementHint && !links.isEmpty {
                            HStack(alignment: .firstTextBaseline) {
                                Label(hintText, systemImage: "hand.draw")
                                Spacer()
                                Button("已经一样了") { model.confirmArrangement() }.controlSize(.small)
                            }
                        }
                        CrossingDiagramView(diagram: model.router.diagram(from: main), router: model.router, main: main,
                                            displays: model.displays, corrected: model.config.correctCursor,
                                            preview: !model.enabled, highlighted: hovered ?? editing,
                                            drags: model.drags, candidate: model.candidate,
                                            previewDiagram: model.previewRouter?.diagram(from: main),
                                            busy: model.arranging, hinting: model.needsArrangementHint,
                                            onPreview: model.preview, onApply: model.apply, onCancel: model.cancelArrangement,
                                            onCommitStep: model.commitPendingStep,
                                            onStep: model.step)
                        // What the last move came to when not as asked, and what kind of build this is.
                        if let notice = model.arrangementNotice {
                            Text(notice).font(.caption).foregroundStyle(.orange)
                        }
                        if model.rehearsal {
                            Text("模拟：松手不会改动系统排列，也不保存。").font(.caption).foregroundStyle(.orange)
                        }
                        if !links.isEmpty {
                            ForEach(arrangementNotes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                            if let drag = newShortEdge {
                                Text(shortEdgeMessage(drag)).font(.caption).foregroundStyle(.orange)
                            } else if let arrangeSentence {
                                Text(model.rehearsal ? "拖动旁边的屏幕预览位置，松手后回到原位。" : arrangeSentence)
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(model.enabled ? "拖动箭头看落点，可以拖过屏缝；线在屏缝两侧对齐，表示能直着过去。"
                                                   : "已暂停：图是预览，实际指针和屏幕上的对齐线按系统排列。")
                                    .font(.caption).foregroundStyle(model.enabled ? Color.secondary : Color.orange)
                            }
                        }
                    }
                }
                if links.isEmpty {
                    // One display, or several that share no edge in the system arrangement.
                    Label(model.displays.count < 2 ? "接上另一台显示器后可设置跨屏。触发角照常工作。"
                            : "这几块显示器在系统排列里没有挨着的边，无法跨屏。请在系统设置的「排列」里把它们靠在一起。触发角照常工作。",
                          systemImage: "display").foregroundStyle(.secondary)
                    // Two displays mirroring leave one, and nothing above says why.
                    if model.displaysMirrored {
                        Text("正在镜像显示，摆放功能已停用。").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    HStack {
                        Button("撤销本次摆放") { model.undoArrangement() }
                            .disabled(!model.canUndoArrangement || model.arranging)
                        // Offered only when it would change something.
                        if model.hasOriginalArrangement {
                            Menu {
                                Button("恢复最初的排列…") { restoreAsked = true }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .disabled(model.arranging)
                            .accessibilityLabel("更多摆放选项")
                        }
                        Spacer()
                        Button("如何校准…") { helpShown = true }
                            .popover(isPresented: $helpShown, arrowEdge: .bottom) { calibrationHelp }
                    }
                    .confirmationDialog("恢复 ScreenBridge 第一次调整之前的排列？会覆盖现在的排列。", isPresented: $restoreAsked) {
                        Button("恢复") { model.restoreOriginalArrangement() }
                        Button("取消", role: .cancel) {}
                    }
                    Toggle("在屏幕上显示对齐线", isOn: $model.showGuides).toggleStyle(.switch)
                }
            }
            if let main = model.mainID, !links.isEmpty {
                Section {
                    // A display that can be dragged: where it is. One that cannot (a loop):
                    // its seam's offset, as before.
                    ForEach(links) { link in
                        if !link.first.size.valid || !link.second.size.valid {
                            Text("\(model.displayName(link.first.id)) 与 \(model.displayName(link.second.id))：请先填写有效的屏幕尺寸，再调整位置。")
                                .foregroundStyle(.orange)
                        } else if let drag = dragsByLink[link.id] {
                            positionRow(drag, link: link)
                        } else {
                            offsetRow(link, main: main)
                        }
                    }
                    if !model.config.correctCursor && links.contains(where: {
                        dragsByLink[$0.id] == nil && model.calibration(for: $0.id).offset != 0
                    }) {
                        Text("校正关闭：偏移已保存，开启后生效。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !sizeDisplays.isEmpty {
                Section {
                    if sizeDisplays.contains(where: unreliable) {
                        Label("有显示器的尺寸读不准，请填它是几寸。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    ForEach(sizeDisplays) { display in sizeRows(display).disabled(model.arranging) }
                    Text("填屏幕对角线的英寸数，就是买屏幕时说的几寸。画面没铺满屏幕时，填画面本身的对角线。")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    HStack {
                        Text("屏幕尺寸")
                        Spacer()
                        // Asked for from 如何校准; displays that need a number stay listed.
                        // Offered only when it would take something away.
                        if model.sizesRequested, !model.displays.allSatisfy(needsSizeRow) {
                            Button("收起") { model.sizesRequested = false }.buttonStyle(.link)
                        }
                    }
                }
            }
        }
        // Leaving the pane ends a request for the size rows (closing the window does too,
        // in the window's own close handler: the pane outlives its window).
        .onDisappear { model.sizesRequested = false; shown = false }
        // Shown for these displays: they are not new any more. The pane outlives its
        // window and stays selected while it is closed, so appearing is not enough.
        .onAppear { shown = true; if onScreen { model.markArrangementSeen() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if shown, (note.object as? NSWindow)?.contentViewController is SettingsTabs { model.markArrangementSeen() }
        }
        .onChange(of: model.hasNewDisplays) { new in if new && onScreen { model.markArrangementSeen() } }
        .formStyle(.grouped)
        .frame(width: 720, height: height)
    }

    /// Everything the pane used to say in paragraphs, for when someone wants it.
    private var calibrationHelp: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("如何校准").font(.headline)
            Text("1. 在图里把旁边的屏幕拖到和桌上一样的位置。拖的时候屏幕上会出现对齐线，隔着屏缝看同号的线连直了再松手。")
            Text("2. 之后想再核对，打开「在屏幕上显示对齐线」。各条线朝同一边错开得差不多：再拖一点，或用下面的数字每次调 1 mm。")
            Text("3. 中间对齐、越往两头偏得越多：屏幕尺寸不准，填这块屏是几寸。")
            Button("手动填写屏幕尺寸…") { model.sizesRequested = true; helpShown = false }
            Divider()
            Text("● 黑点是基准点：两屏在系统排列里共用那段边的中点。")
            Text("图是按设置推算的，以屏幕上的对齐线为准。").foregroundStyle(.secondary)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 340, alignment: .leading)
        .padding(16)
    }

    /// One display that can be dragged: where it is against its parent, as the distance
    /// between their centers, positive = lower (further right for stacked displays).
    /// Typing, stepping and 对齐中心 do what dragging it there does.
    @ViewBuilder private func positionRow(_ drag: ArrangementDrag, link: ScreenLink) -> some View {
        let parent = model.displayName(drag.parent)
        // "+ 0" turns a negative zero into zero, which a field would show as "-0".
        let center = drag.centerOffset(at: model.position(of: drag)) + 0
        let centered = abs(center) < 0.05
        let toCenter = model.router.plan(drag, to: drag.snapPosition(.center))
        let estimated = model.displays.contains { ($0.id == drag.screen || $0.id == drag.parent) && unreliable($0) }
        LabeledContent {
            HStack(spacing: 6) {
                PositionField(center: center, drag: drag, focus: $editing) { typed in
                    let plan = model.router.plan(drag, to: drag.position(centerOffset: typed))
                    clamped = plan.clamped ? (link.id, plan.position) : nil
                    model.apply(plan)
                }
                Stepper("位置", onIncrement: { clamped = nil; model.step(drag, by: 1) },
                        onDecrement: { clamped = nil; model.step(drag, by: -1) }).labelsHidden()
                Text("mm").foregroundStyle(.secondary)
                Button("对齐中心") { clamped = nil; model.apply(toCenter) }
                    .disabled(centered || toCenter.clamped)
            }
            // A write is settling.
            .disabled(model.arranging)
        } label: {
            Text("\(model.displayName(drag.screen)) 相对 \(parent)")
            let place = centered ? "中心对齐" : "中心比 \(parent) \(drag.vertical ? (center > 0 ? "靠右" : "靠左") : (center > 0 ? "低" : "高")) \(abs(center).formatted(.number.precision(.fractionLength(0...1)))) mm"
            if let clamped, clamped.link == link.id, abs(model.position(of: drag) - clamped.position) < 0.05 {
                Text("已到能摆的边界").foregroundStyle(.orange)
            } else if estimated {
                // The position still says which way; the mark says how far to trust it.
                Text("\(place) · 尺寸是估算的").foregroundStyle(.orange)
            } else {
                Text(place)
            }
        }
        .onHover { inside in
            if inside { hovered = link.id } else if hovered == link.id { hovered = nil }
        }
    }

    /// One seam: how far the neighbor really sits from where the system arrangement has
    /// it. Shown and typed as the neighbor's own movement, positive = lower (further
    /// right for stacked displays); stored as "second display relative to first".
    @ViewBuilder private func offsetRow(_ link: ScreenLink, main: String) -> some View {
        let neighbor = link.second.id == main ? link.first.id : link.second.id
        let anchor = link.other(neighbor)
        let sign: Double = link.first.id == neighbor ? -1 : 1
        // "+ 0" turns a negative zero into zero, which a field would show as "-0".
        let shift = link.neighborShift(offset: model.calibration(for: link.id).offset, main: main) + 0
        let value = Binding(get: { shift }, set: { typed in
            refused = model.setOffset(typed * sign, link: link.id) ? nil : link.id
        })
        let direction = link.vertical ? (shift > 0 ? "靠右" : "靠左") : (shift > 0 ? "低" : "高")
        LabeledContent {
            HStack(spacing: 6) {
                // Type the amount directly; the stepper is for fine 1 mm touches.
                TextField("偏移", value: value, format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .frame(width: 64).multilineTextAlignment(.trailing)
                    .focused($editing, equals: link.id)
                    .help(link.vertical ? "正数：这块屏更靠右" : "正数：这块屏更低")
                Stepper("偏移", value: value, in: -3000...3000, step: 1).labelsHidden()
                Text("mm").foregroundStyle(.secondary)
                Button("归零") { model.resetPair(link.id); refused = nil }
                    .disabled(model.config.pairs[link.id] == nil)
            }
        } label: {
            Text("\(model.displayName(neighbor)) 相对 \(model.displayName(anchor))")
            if refused == link.id {
                Text("这个偏移会让两块屏没有等高的部分，未采用。").foregroundStyle(.orange)
            } else if abs(shift) >= 0.05 {
                Text("比系统排列\(direction) \(abs(shift).formatted(.number.precision(.fractionLength(0...1)))) mm")
            }
        }
        .onHover { inside in
            if inside { hovered = link.id } else if hovered == link.id { hovered = nil }
        }
    }

    private func sourceText(_ display: Display) -> String {
        model.config.sizes[display.id] != nil ? "手动填写"
            : display.sizeFromEDID ? "显示器自带信息"
            : display.sizeGuessed ? "读不到尺寸，暂按默认值"
            : !display.size.valid ? "系统读数超出合理范围"
            : display.sizePlausible ? "系统读数" : "系统估算，比例不对，可能不准"
    }

    /// The size people know a screen by: its diagonal in inches.
    @ViewBuilder private func sizeRows(_ display: Display) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                TextField("英寸", value: Binding(get: { model.size(for: display).diagonalInches },
                                                 set: { model.setDiagonal($0, display: display) }),
                          format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .frame(width: 64).multilineTextAlignment(.trailing)
                    .help("就是买屏幕时说的几寸")
                Text("英寸").foregroundStyle(.secondary)
                Button("恢复自动") { model.config.sizes.removeValue(forKey: display.id) }
                    .disabled(model.config.sizes[display.id] == nil)
            }
        } label: {
            Text(model.displayLabel(display.id))
            Text("\(sourceText(display)) · \(model.size(for: display).width.formatted(.number.precision(.fractionLength(0))))×\(model.size(for: display).height.formatted(.number.precision(.fractionLength(0)))) mm")
        }
    }
}

/// 触发角: the four corners around a screen, like System Settings' Hot Corners, plus
/// the protection band and trigger area with a live on-screen preview.
struct CornersPane: View {
    @ObservedObject var model: Model
    var body: some View {
        Form {
            Section {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading) {
                        CornerPicker(model: model, corner: .topLeft)
                        Spacer(minLength: 24)
                        CornerPicker(model: model, corner: .bottomLeft)
                    }
                    screen
                    VStack(alignment: .trailing) {
                        CornerPicker(model: model, corner: .topRight)
                        Spacer(minLength: 24)
                        CornerPicker(model: model, corner: .bottomRight)
                    }
                }
                .padding(.vertical, 6)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("被邻屏挡住的角同样能用，并自动加护栏。")
                    if !model.cornerConflicts.isEmpty {
                        // The orange mark sits under the corner's own pickers; here is the
                        // explanation and the way out, said once and without alarm.
                        Text("\(ScreenCorner.allCases.filter { model.cornerConflicts[$0] != nil }.map(\.label).joined(separator: "、"))角在系统设置里也设了，现在由系统触发，这里的设置暂不生效。")
                        HStack(alignment: .firstTextBaseline) {
                            Text("想用这里的设置，在系统设置的「触发角…」里把它改成「-」。")
                            Button("打开系统设置…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                    }
                }.font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                area("保护区域：", value: $model.config.corner, range: 0...200, fallback: 48,
                     help: "被邻屏挡住的角，在这段边缘往外推会被挡住，顺着边缘推到角尖。0 = 不加护栏。按住 Shift 可越过。")
                area("触发区域：", value: $model.config.trigger, range: 1...48, fallback: 4,
                     help: "指针进入角尖这个范围就执行动作。默认 4，与系统触发角一样大；调大更容易误触。")
                Toggle("持续显示区域", isOn: $model.showCornerZones).toggleStyle(.switch)
                HStack {
                    Spacer()
                    Button("恢复默认区域大小") { model.resetCornerAreas() }
                        .disabled(model.cornerDefaults)
                        .help("保护区域 48 pt，触发区域 4 pt")
                }
            } footer: {
                Text("拖动滑块时会在屏幕角落画出区域：半透明是保护区域，实心是触发区域。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth, height: model.cornerConflicts.isEmpty ? 490 : 510)
    }

    private var screen: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.accentColor.opacity(0.18))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.5)))
            .overlay(Text("主屏").font(.caption).foregroundStyle(.secondary))
            .frame(maxWidth: .infinity, minHeight: 110)
            .accessibilityHidden(true)
    }

    private func area(_ title: String, value raw: Binding<Double>, range: ClosedRange<Double>, fallback: Double,
                      help: String) -> some View {
        // A field accepts any number; only a value inside the range is ever stored.
        let value = Binding(get: { raw.wrappedValue },
                            set: { raw.wrappedValue = BridgeConfiguration.clamped($0, to: range, fallback: fallback) })
        return LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: 1) { editing in model.editingCornerZones = editing }
                TextField(title, value: value, format: .number).labelsHidden()
                    .frame(width: 48).multilineTextAlignment(.trailing)
                Text("pt").foregroundStyle(.secondary)
            }
        }.help(help)
    }
}

/// One corner: its action, its modifier key, and whether it has a protection band.
private struct CornerPicker: View {
    @ObservedObject var model: Model
    let corner: ScreenCorner
    private static let modifiers: [(String, UInt64)] = [
        ("无修饰键", 0), ("⌘ Command", 1 << 20), ("⌥ Option", 1 << 19), ("⌃ Control", 1 << 18), ("⇧ Shift", 1 << 17)
    ]
    var body: some View {
        let setting = model.cornerSetting(corner)
        // Centered like the pickers inside their fixed width, so the caption sits under them.
        VStack(spacing: 4) {
            Picker(corner.label, selection: Binding(get: { setting.action }, set: { model.setCorner(corner, action: $0) })) {
                Text("不使用").tag(0)
                ForEach(CornerActions.all, id: \.self) { Text(CornerActions.name($0) ?? "").tag($0) }
            }.labelsHidden().frame(width: 150)
            Picker("\(corner.label)修饰键", selection: Binding(get: { setting.modifiers }, set: { model.setCorner(corner, modifiers: $0) })) {
                ForEach(Self.modifiers, id: \.1) { Text($0.0).tag($0.1) }
                // A combination imported from System Settings: show it as it is.
                if !Self.modifiers.contains(where: { $0.1 == setting.modifiers }) {
                    Text(HotCornerTarget.modifierLabel(setting.modifiers)).tag(setting.modifiers)
                }
            }.labelsHidden().controlSize(.small).frame(width: 150).disabled(setting.action == 0)
            // One caption slot under the pickers: who fires this corner when it is not
            // simply this app. Left to the system, or covered and guarded by a barrier.
            Group {
                if let system = model.cornerConflicts[corner] {
                    Text("现由系统触发").foregroundStyle(.orange)
                        .help("系统设置里这个角也设了「\(system)」，由系统触发；这里的设置在这个角被邻屏挡住时才生效。")
                        .accessibilityLabel("\(corner.label)角现由系统触发，系统设置里设的是\(system)")
                } else if setting.action != 0 && model.isCovered(corner) && model.config.corner > 0 {
                    Text("被邻屏挡住 · 有护栏")
                } else {
                    // Keeps the row's height; nothing for VoiceOver to stop on.
                    Text(" ").accessibilityHidden(true)
                }
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }
}
