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
              let value = Double(number), value.isFinite else { return nil }
        // Only a draft the user entered reaches this point. Compare against
        // the actual displayed tenth, so a deliberate edit to zero survives.
        let shown = center.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...1)))
        guard value != Double(shown), value != center else { return nil }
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
            .frame(width: 54).multilineTextAlignment(.trailing)
            .focused(focus, equals: drag.link)
            .onSubmit { finish() }
            .onChange(of: focus.wrappedValue) { if $0 != drag.link { finish() } }
            .onChange(of: drag) { _ in draft.text = nil }
            .onChange(of: center) { _ in draft.text = nil }
            .onDisappear { draft.text = nil }
            .onExitCommand { draft.text = nil; focus.wrappedValue = nil }
            .help(drag.vertical ? "正数：这块屏的中心更靠右" : "正数：这块屏的中心更低")
    }
}

/// Drag a display or edit its position directly on the diagram.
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
    /// The displays that can be dragged, by the seam each slides along.
    private var dragsByLink: [String: ArrangementDrag] {
        var result: [String: ArrangementDrag] = [:]
        for case .success(let drag) in model.drags.values { result[drag.link] = drag }
        return result
    }
    private var adjustableLinks: [ScreenLink] {
        links.filter { $0.first.size.valid && $0.second.size.valid }
    }
    private var offsetLinks: [ScreenLink] {
        adjustableLinks.filter { dragsByLink[$0.id] == nil }
    }
    /// What the picture cannot say by itself, one line each.
    private var arrangementNotes: [String] {
        var notes: [String] = []
        if adjustableLinks.count < links.count {
            notes.append("部分屏幕尺寸无效，请先在下方填写尺寸再调整位置。")
        }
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
        if !model.arrangementAvailable && !model.displaysMirrored && !links.isEmpty {
            notes.append("显示器状态尚未同步，暂时无法摆放。请确认所有屏幕都已唤醒。")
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
        if !links.isEmpty { rows += DiagramLayout.editorHeight }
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
                if let main = model.mainID {
                    // One row: the picture with what belongs to it, no dividers between.
                    VStack(alignment: .leading, spacing: 6) {
                        if model.needsArrangementHint && !links.isEmpty {
                            HStack(alignment: .firstTextBaseline) {
                                Label("先试着把指针移到另一块屏幕。落点合适就不用调整。", systemImage: "cursorarrow")
                                Spacer()
                                Button("无需调整") { model.confirmArrangement() }.controlSize(.small)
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
                                            onStep: model.step, position: model.position, editor: positionEditor)
                        // What the last move came to when not as asked, and what kind of build this is.
                        if let notice = model.arrangementNotice {
                            Text(notice).font(.caption).foregroundStyle(.orange)
                        }
                        if model.rehearsal {
                            Text("模拟模式下不会更改系统排列，设置也不会带到正常模式。").font(.caption).foregroundStyle(.orange)
                        }
                        if !links.isEmpty {
                            ForEach(arrangementNotes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                            if let drag = newShortEdge {
                                Text(shortEdgeMessage(drag)).font(.caption).foregroundStyle(.orange)
                            } else if !dragsByLink.isEmpty {
                                Text(model.rehearsal ? "拖动图中的屏幕预览位置，松手后回到原位。"
                                     : "拖动屏幕，让同号的对齐线连成直线。松手会更改系统排列。点一下屏幕可输入毫米数。")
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
                        Button(action: model.undoArrangement) {
                            Label("撤销上一步", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                        }
                        .help("撤销上一步")
                        .disabled(!model.canUndoArrangement || model.arranging)
                        Button {
                            model.beginRestoreConfirmation()
                            restoreAsked = true
                        } label: {
                            Label("恢复到打开设置时", systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly)
                        }
                        .help("恢复到打开设置时")
                        .disabled(!model.canRestoreOpeningArrangement || model.arranging)
                        Spacer()
                        if let main = model.mainID, !offsetLinks.isEmpty, model.arrangementAvailable {
                            Button("偏移校准…") { model.showsOffsetCalibration.toggle() }
                                .disabled(model.arranging || model.rehearsal || model.candidate != nil)
                                .popover(isPresented: $model.showsOffsetCalibration) {
                                    offsetCalibration(main: main)
                                }
                        }
                        Button("如何校准…") { helpShown = true }
                            .popover(isPresented: $helpShown, arrowEdge: .bottom) { calibrationHelp }
                    }
                    .confirmationDialog("恢复到本次打开设置时的屏幕排列和校准？", isPresented: $restoreAsked) {
                        Button("恢复") { model.restoreOpeningArrangement() }
                        Button("取消", role: .cancel) {}
                    }
                    .onChange(of: restoreAsked) { open in
                        if !open { model.endRestoreConfirmation() }
                    }
                    Toggle("在屏幕上显示对齐线", isOn: $model.showGuides).toggleStyle(.switch)
                    Toggle(isOn: $model.config.correctCursor) {
                        Text("跨屏位置校正")
                        Text("按屏幕实际尺寸换算，减少指针跨屏时的跳动。")
                    }.toggleStyle(.switch)
                    Toggle(isOn: $model.config.crossBeyond) {
                        Text("超出邻屏范围时也能跨屏")
                        Text("从主屏出去要多推一下。")
                    }.toggleStyle(.switch)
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
        .onDisappear {
            model.sizesRequested = false
            model.showsOffsetCalibration = false
        }
        .formStyle(.grouped)
        .frame(width: 720, height: height)
    }

    /// Everything the pane used to say in paragraphs, for when someone wants it.
    private var calibrationHelp: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("如何校准").font(.headline)
            Text("1. 在图里把旁边的屏幕拖到和桌上一样的位置。拖的时候屏幕上会出现对齐线，隔着屏缝看同号的线连直了再松手。")
            Text("2. 之后想再核对，打开「在屏幕上显示对齐线」。各条线朝同一边错开得差不多：再拖一点，或点一下图里的屏幕，直接改下方的毫米数。正数表示中心更低（上下排列时更靠右），0 表示中心对齐。")
            Text("3. 中间对齐、越往两头偏得越多：屏幕尺寸不准，填这块屏是几寸。")
            Button("手动填写屏幕尺寸…") { model.sizesRequested = true; helpShown = false }
            Divider()
            Text("默认校正以两屏在系统排列中相接那段边的中点为基准点，按实际尺寸换算指针落点。无需手动调整基准点。")
            Text("图是按设置推算的，以屏幕上的对齐线为准。").foregroundStyle(.secondary)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 340, alignment: .leading)
        .padding(16)
    }

    private func offsetCalibration(main: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(offsetLinks) { link in
                if link.id != offsetLinks.first?.id { Divider() }
                offsetRow(link, main: main)
            }
            if !model.config.correctCursor && offsetLinks.contains(where: { model.calibration(for: $0.id).offset != 0 }) {
                Text("校正关闭，偏移已保存，开启后生效。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 430, alignment: .leading)
        .padding(16)
        .onDisappear { hovered = nil; editing = nil }
    }

    /// One display that can be dragged: where it is against its parent, as the distance
    /// between their centers, positive = lower (further right for stacked displays).
    /// Typing and stepping do what dragging it there does.
    private func positionEditor(_ drag: ArrangementDrag) -> some View {
        let center = drag.centerOffset(at: model.position(of: drag)) + 0
        let active = model.candidate?.drag.link == drag.link || editing == drag.link
        let boundary = clamped.map { $0.link == drag.link && abs(model.position(of: drag) - $0.position) < 0.05 } ?? false
        let title = "\(model.displayName(drag.screen)) 相对 \(model.displayName(drag.parent))"
        let direction = drag.vertical ? (center < 0 ? "arrow.left" : "arrow.right") : (center < 0 ? "arrow.up" : "arrow.down")
        let sign = drag.vertical ? "正数向右，负数向左" : "正数向下，负数向上"
        let estimate = model.displays.contains { ($0.id == drag.screen || $0.id == drag.parent) && unreliable($0) }
        return HStack(spacing: 3) {
            Image(systemName: boundary ? "exclamationmark.triangle" : abs(center) < 0.05 ? "equal" : direction)
                .frame(width: 12)
                .foregroundColor(boundary || estimate ? .orange : active ? .accentColor : .secondary)
                .accessibilityHidden(true)
            PositionField(center: center, drag: drag, focus: $editing) { typed in
                let plan = model.router.plan(drag, to: drag.position(centerOffset: typed))
                clamped = plan.clamped ? (drag.link, plan.position) : nil
                model.apply(plan)
            }
            .accessibilityLabel(title)
            .disabled(model.arranging)
            Stepper(title, onIncrement: { clamped = nil; model.step(drag, by: 1) },
                    onDecrement: { clamped = nil; model.step(drag, by: -1) })
                .labelsHidden().controlSize(.regular).frame(width: 14)
                .disabled(!model.canStep(drag))
            Text("mm").foregroundStyle(.secondary)
        }
        .formStyle(.automatic)
        .controlSize(.small)
        .font(.caption.monospacedDigit())
        .frame(width: DiagramLayout.editorWidth, height: DiagramLayout.editorHeight)
        .help(boundary ? "已到能摆的边界" : "\(title)\(estimate ? "（尺寸是估算的）" : "")，\(sign)，0 表示中心对齐")
        .onHover { inside in
            if inside { hovered = drag.link } else if hovered == drag.link { hovered = nil }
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
                Spacer(minLength: 0)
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
