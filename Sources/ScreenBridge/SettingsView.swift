import SwiftUI
import BridgeCore

/// Use the same leading edge and hierarchy for controls in all three panes.
private struct SettingLabel: View {
    let title: String
    let detail: String?
    let icon: String
    let tint: Color

    init(_ title: String, _ detail: String? = nil, icon: String, tint: Color = .accentColor) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 1)
    }
}

/// General settings for protection, permissions, the menu bar, updates and displays.
struct GeneralPane: View {
    @ObservedObject var model: Model
    @ObservedObject var updates: UpdateChecker
    @State private var showsAccessHelp = false

    private var updateMessage: String? {
        guard updates.canCheck else { return tr("updates.development") }
        switch updates.status {
        case .idle: return nil
        case .checking: return tr("updates.checking")
        case .current: return tr("updates.current")
        case .checkingGitHub: return tr("updates.checkingGitHub")
        case .failed(let cause), .gitHubHint(let cause, _): return tr(cause.messageKey)
        case .skipped: return tr("updates.skipped")
        case .installing: return tr("updates.installing")
        case .staged: return tr("updates.staged")
        case .installFailed: return tr("updates.installFailed")
        }
    }

    private var running: Binding<Bool> {
        Binding(get: { model.enabled || model.waitingForDisplays }, set: { _ in model.toggle() })
    }
    var body: some View {
        Form {
            Section {
                if model.trusted {
                    Toggle(isOn: running) {
                        SettingLabel(tr("general.enable", AppEdition.name), model.status, icon: "power",
                                     tint: model.enabled ? .green : .secondary)
                    }
                    .toggleStyle(.switch)
                    .disabled(!running.wrappedValue && model.validation != nil)
                } else {
                    LabeledContent {
                        Button(tr("general.grant")) { model.toggle() }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                    } label: {
                        SettingLabel(tr("general.enable", AppEdition.name), tr("status.access"),
                                     icon: "hand.raised", tint: .orange)
                    }
                    if model.needsAccessRecovery {
                        DisclosureGroup(tr("general.recoverTitle"), isExpanded: $showsAccessHelp) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(tr("general.recoverSteps", AppEdition.name))
                                    .font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if Bundle.main.bundleURL.pathExtension == "app" {
                                    Button {
                                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                                    } label: {
                                        Label(tr("general.reveal"), systemImage: "folder")
                                    }
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                if let error = model.validation {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Toggle(isOn: $model.showMenuBarIcon) {
                    SettingLabel(tr("general.icon"), tr("general.spotlight"), icon: "menubar.rectangle")
                }.toggleStyle(.switch)
            }
            Section {
                HStack {
                    SettingLabel(updates.installed.map { AppEdition.name + " " + $0.number } ?? AppEdition.name,
                                 updateMessage, icon: "shippingbox", tint: .indigo)
                    Spacer()
                    Button(tr("updates.check")) {
                        updates.checkNow(recording: model.diagnosticRecording)
                    }
                    .disabled(!updates.canCheck || updates.busy)
                }
                if let hint = updates.gitHubHint {
                    VStack(alignment: .leading, spacing: 3) {
                        Link(tr("updates.gitHubHint", hint.number), destination: hint.releaseURL)
                        if let cached = updates.available {
                            Text(tr("updates.cachedVersion", cached.number)).font(.callout).foregroundStyle(.secondary)
                        }
                        Text(tr("updates.gitHubHintDetail")).font(.callout).foregroundStyle(.secondary)
                    }
                } else if let version = updates.available {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(tr("updates.available", version.number), systemImage: "arrow.down.circle")
                            Link(tr("updates.release"), destination: version.releaseURL)
                                .font(.callout)
                        }
                        Spacer()
                        if updates.showingSkippedVersion {
                            Text(tr("updates.alreadySkipped")).foregroundStyle(.secondary)
                        } else {
                            Button(tr("updates.skip")) { updates.skip() }
                                .disabled(updates.busy)
                        }
                        if updates.supportsInstallation {
                            if updates.status == .installing {
                                Button(tr("updates.focus")) { updates.reviewUpdate() }
                            } else {
                                Button(tr("updates.review")) { updates.reviewUpdate() }
                                    .disabled(updates.busy || model.arranging || model.candidate != nil)
                            }
                        }
                    }
                }
                Toggle(isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic)) {
                    SettingLabel(tr("updates.automatic"), tr(model.showMenuBarIcon ? "updates.hint" : "updates.hintHidden"),
                                 icon: "arrow.triangle.2.circlepath", tint: .indigo)
                }
                .toggleStyle(.switch)
                .disabled(!updates.canCheck || updates.holdsUpdateFiles)
            }
            Section(tr("general.displays")) {
                ForEach(model.displays) { screen in
                    LabeledContent {
                        Text("\(Int(screen.bounds.width)) × \(Int(screen.bounds.height))")
                            .monospacedDigit().foregroundStyle(.secondary)
                    } label: {
                        Label(model.displayLabel(screen.id), systemImage:
                            screen.bounds.height > screen.bounds.width ? "rectangle.portrait" : "display")
                    }
                }
            }
            if !model.rehearsal {
                LocalDataSection(model: model, updates: updates)
            }
        }
        .formStyle(.grouped)
    }
}

/// One explicit, local recording. Keep the control reachable while the user
/// switches panes, closes Settings, or temporarily pauses pointer correction.
private struct LocalDataSection: View {
    @ObservedObject var model: Model
    @ObservedObject var updates: UpdateChecker
    @State private var confirmingUninstall = false
    @State private var hasLog = false
    @State private var errorKey: String?

    var body: some View {
        Section {
            HStack(spacing: 12) {
                SettingLabel(tr(model.recordingDiagnostics ? "debug.active" : "debug.title"),
                             tr(model.recordingDiagnostics ? (model.enabled ? "debug.recording" : "debug.paused") : "debug.hint"),
                             icon: model.recordingDiagnostics ? "record.circle.fill" : "waveform.path.ecg",
                             tint: model.recordingDiagnostics ? .red : .secondary)
                Spacer(minLength: 0)
                Button(tr(model.recordingDiagnostics ? "debug.stop" : "debug.start")) {
                    errorKey = nil
                    if model.recordingDiagnostics {
                        do {
                            let file = try model.saveDiagnostics()
                            hasLog = true
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        } catch {
                            errorKey = "debug.saveFailed"
                        }
                    } else if !model.startDiagnostics() {
                        errorKey = "debug.startFailed"
                    }
                }
                .fixedSize()
            }
            if let errorKey {
                Label(tr(errorKey), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if hasLog && !model.recordingDiagnostics {
                Button {
                    hasLog = FileManager.default.fileExists(atPath: model.diagnosticURL.path)
                    if hasLog { NSWorkspace.shared.activateFileViewerSelecting([model.diagnosticURL]) }
                } label: {
                    Label(tr("debug.show"), systemImage: "folder")
                }
                .buttonStyle(.link)
            }
        } footer: {
            if Bundle.main.bundleURL.pathExtension == "app" {
                Button(tr("uninstall.action", AppEdition.name)) { confirmingUninstall = true }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(!model.canClearLocalData || updates.holdsUpdateFiles)
                    .padding(.top, 8)
            }
        }
        .onAppear {
            hasLog = FileManager.default.fileExists(atPath: model.diagnosticURL.path)
        }
        .onChange(of: model.recordingDiagnostics) { recording in
            if !recording {
                hasLog = FileManager.default.fileExists(atPath: model.diagnosticURL.path)
                if errorKey == "debug.saveFailed" { errorKey = nil }
            }
        }
        .alert(tr("uninstall.question", AppEdition.name), isPresented: $confirmingUninstall) {
            Button(tr("button.cancel"), role: .cancel) {}
            Button(tr("uninstall.confirm"), role: .destructive) {
                do {
                    try model.clearLocalDataForExit(updates: updates)
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    NSApp.terminate(nil)
                } catch {
                    errorKey = "data.failed"
                }
            }
        } message: {
            Text(uninstallMessage)
        }
    }

    private var uninstallMessage: String {
        var details = tr(AppEdition.isDev ? "uninstall.dev" : "uninstall.release")
        if model.recordingDiagnostics { details += "\n" + tr("uninstall.recording") }
        return details + "\n\n" + tr("uninstall.finish", AppEdition.name)
    }
}

/// A numeric TextField publishes each valid prefix. Keep partial input local so
/// typing "120" cannot submit separate display moves for 1, 12 and 120 mm.
struct PositionDraft {
    var text: String?

    mutating func finish(center: Double, locale: Locale) -> Double? {
        defer { text = nil }
        guard let text else { return nil }
        // Editing a formatted negative value can leave the regional minus
        // sign in the field. Double accepts only an ASCII sign.
        let formatter = NumberFormatter()
        formatter.locale = locale
        let number = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: formatter.minusSign ?? "-", with: "-")
            .replacingOccurrences(of: "\u{2212}", with: "-")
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
        TextField(tr("position.field"), text: Binding(get: { draft.text ?? formatted }, set: { draft.text = $0 }))
            .textFieldStyle(.roundedBorder).labelsHidden()
            .frame(width: 54).multilineTextAlignment(.trailing)
            .focused(focus, equals: drag.link)
            .onSubmit { finish() }
            .onChange(of: focus.wrappedValue) { if $0 != drag.link { finish() } }
            .onChange(of: drag) { _ in draft.text = nil }
            .onChange(of: center) { _ in draft.text = nil }
            .onDisappear { draft.text = nil }
            .onExitCommand { draft.text = nil; focus.wrappedValue = nil }
            .help(drag.vertical ? tr("position.positiveRight") : tr("position.positiveDown"))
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
            notes.append(tr("layout.invalid"))
        }
        for display in model.displays {
            if case .failure(.loop)? = model.drags[display.id] {
                notes.append(tr("layout.multiple", display.name))
            }
        }
        // Keep one row per existing short edge throughout a drag. A newly short
        // edge borrows the instruction line so the diagram stays in place.
        for link in links where link.shortEdge {
            guard let drag = dragsByLink[link.id] else { continue }
            if let plan = model.candidate, plan.drag.link == link.id, !plan.shortEdge {
                notes.append(tr("layout.extended", model.displayName(drag.screen), model.displayName(drag.parent)))
            } else {
                notes.append(shortEdgeMessage(drag))
            }
        }
        if !model.arrangementAvailable && !model.displaysMirrored && !links.isEmpty {
            notes.append(tr("layout.unsynced"))
        }
        if model.displaysMirrored { notes.append(tr("layout.mirror")) }
        return notes
    }
    private func shortEdgeMessage(_ drag: ArrangementDrag) -> String {
        tr("layout.short", model.displayName(drag.screen), model.displayName(drag.parent))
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
    /// Always show the size editor for untrusted measurements and manual overrides.
    private func needsSizeRow(_ display: Display) -> Bool {
        unreliable(display) || model.config.sizes[display.id] != nil
    }
    /// The displays that get a size row. One display alone has nothing to convert.
    private var sizeDisplays: [Display] {
        guard !links.isEmpty else { return [] }
        return model.displays.filter { model.sizesRequested || needsSizeRow($0) }
    }
    private var showsIntroduction: Bool {
        model.needsArrangementHint && !model.rehearsal && !links.isEmpty
    }
    private var calibrationButton: some View {
        Button {
            helpShown = true
        } label: {
            Label(tr(showsIntroduction ? "help.watch" : "help.open"), systemImage: "play.circle")
                .labelStyle(.titleAndIcon)
        }
        .popover(isPresented: $helpShown, arrowEdge: .bottom) { CalibrationHelp() }
    }
    private var instruction: String {
        if let drag = newShortEdge { return shortEdgeMessage(drag) }
        if dragsByLink.isEmpty { return tr(model.enabled ? "layout.test" : "layout.paused") }
        if model.rehearsal { return tr("layout.preview") }
        if showsIntroduction && model.candidate == nil { return tr("layout.try") + " " + tr("layout.dragHint") }
        return tr("layout.instructions")
    }

    private var tools: some View {
        HStack(spacing: 12) {
            let adjusting = model.candidate != nil
            let corrected = model.config.correctCursor
            let status = adjusting ? "diagram.calibrating" : !model.enabled ? "diagram.paused"
                : corrected ? "diagram.aligned" : "diagram.unaligned"
            HStack(spacing: 6) {
                Circle()
                    .fill(adjusting ? Color.accentColor : !model.enabled ? .secondary : corrected ? .green : .orange)
                    .frame(width: 7, height: 7)
                Text(tr(status)).font(.callout.weight(.medium))
            }
            .help(tr(status))
            Spacer(minLength: 4)
            Button(action: model.undoArrangement) {
                Label(tr("layout.undo"), systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .help(tr("layout.undo"))
            .disabled(!model.canUndoArrangement || model.arranging)
            Button {
                model.beginRestoreConfirmation()
                restoreAsked = true
            } label: {
                Label(tr("layout.restore"), systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .help(tr("layout.restore"))
            .disabled(!model.canRestoreOpeningArrangement || model.arranging)
            .confirmationDialog(tr("layout.confirm"), isPresented: $restoreAsked) {
                Button(tr("button.restore")) { model.restoreOpeningArrangement() }
                Button(tr("button.cancel"), role: .cancel) {}
            }
            .onChange(of: restoreAsked) { open in
                if !open { model.endRestoreConfirmation() }
            }
            Divider().frame(height: 14)
            if let main = model.mainID, !offsetLinks.isEmpty, model.arrangementAvailable {
                Button(tr("offset.calibrate")) { model.showsOffsetCalibration.toggle() }
                    .disabled(model.arranging || model.rehearsal || model.candidate != nil)
                    .popover(isPresented: $model.showsOffsetCalibration) { offsetCalibration(main: main) }
            }
            if !model.displays.allSatisfy(needsSizeRow) {
                Button {
                    model.sizesRequested.toggle()
                } label: {
                    Label(tr(model.sizesRequested ? "size.collapse" : "size.title"), systemImage: "ruler")
                        .labelStyle(.titleAndIcon)
                }
            }
            calibrationButton
        }
        .buttonStyle(.borderless)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(minHeight: 24)
    }

    var body: some View {
        GeometryReader { viewport in
            // Leave room for the controls on short displays. Below this size the
            // form scrolls, so the diagram and its drag targets stay usable.
            content(pictureHeight: max(196, min(DiagramLayout.height, viewport.size.height - 334)))
        }
    }

    private func content(pictureHeight: CGFloat) -> some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if !links.isEmpty { tools }
                    if let main = model.mainID {
                        CrossingDiagramView(diagram: model.router.diagram(from: main), router: model.router, main: main,
                                            displays: model.displays, pictureHeight: pictureHeight, instruction: instruction,
                                            warning: newShortEdge != nil || (dragsByLink.isEmpty && !model.enabled),
                                            highlighted: hovered ?? editing,
                                            drags: model.drags, candidate: model.candidate,
                                            previewDiagram: model.previewRouter?.diagram(from: main),
                                            busy: model.arranging, hinting: model.needsArrangementHint,
                                            onPreview: model.preview, onApply: model.apply, onCancel: model.cancelArrangement,
                                            onCommitStep: model.commitPendingStep,
                                            onStep: model.step, position: model.position, editor: positionEditor)
                        if let notice = model.arrangementNotice {
                            Text(notice).font(.callout).foregroundStyle(.orange)
                        }
                        if model.rehearsal {
                            Text(tr("layout.rehearsal")).font(.callout).foregroundStyle(.orange)
                        }
                    }
                    if links.isEmpty {
                        Label(tr(model.displays.count < 2 ? "layout.single" : "layout.disjoint"),
                              systemImage: "display").foregroundStyle(.secondary)
                        if model.displaysMirrored {
                            Text(tr("layout.mirror")).font(.callout).foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(arrangementNotes, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
                    }
                }
            }
            if !sizeDisplays.isEmpty {
                Section {
                    if sizeDisplays.contains(where: unreliable) {
                        Label(tr("size.required"), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    ForEach(sizeDisplays) { display in sizeRows(display).disabled(model.arranging) }
                    Text(tr("size.explain")).font(.callout).foregroundStyle(.secondary)
                } header: {
                    Text(tr("size.title"))
                }
            }
            if !links.isEmpty {
                Section {
                    Toggle(isOn: $model.config.correctCursor) {
                        SettingLabel(tr("layout.align"), tr("layout.alignHint"), icon: "cursorarrow.rays")
                    }
                    Toggle(isOn: $model.config.crossBeyond) {
                        SettingLabel(tr("layout.nearest"), tr("layout.nearestHint"), icon: "arrow.left.and.right", tint: .teal)
                    }
                    Toggle(isOn: $model.showGuides) {
                        SettingLabel(tr("layout.guides"), icon: "ruler", tint: .orange)
                    }
                }
                .toggleStyle(.switch)
            }
        }
        .onDisappear {
            model.sizesRequested = false
            model.showsOffsetCalibration = false
        }
        .formStyle(.grouped)
    }

    private func offsetCalibration(main: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(offsetLinks) { link in
                if link.id != offsetLinks.first?.id { Divider() }
                offsetRow(link, main: main)
            }
            if !model.config.correctCursor && offsetLinks.contains(where: { model.calibration(for: $0.id).offset != 0 }) {
                Text(tr("offset.disabled")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 540, alignment: .leading)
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
        let title = tr("display.relative", model.displayName(drag.screen), model.displayName(drag.parent))
        let direction = drag.vertical ? (center < 0 ? "arrow.left" : "arrow.right") : (center < 0 ? "arrow.up" : "arrow.down")
        let sign = drag.vertical ? tr("position.horizontal") : tr("position.vertical")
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
        .help(boundary ? tr("position.limit") : tr(estimate ? "position.estimate" : "position.help", title, sign))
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
        let direction = link.vertical ? (shift > 0 ? "offset.right" : "offset.left") : (shift > 0 ? "offset.below" : "offset.above")
        LabeledContent {
            HStack(spacing: 6) {
                // Type the amount directly; the stepper is for fine 1 mm touches.
                TextField(tr("offset.field"), value: value, format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .frame(width: 64).multilineTextAlignment(.trailing)
                    .focused($editing, equals: link.id)
                    .help(link.vertical ? tr("offset.positiveRight") : tr("offset.positiveDown"))
                Stepper(tr("offset.field"), value: value, in: -3000...3000, step: 1).labelsHidden()
                Text("mm").foregroundStyle(.secondary)
                Button(tr("offset.zero")) { model.resetPair(link.id); refused = nil }
                    .disabled(model.config.pairs[link.id] == nil)
            }.fixedSize()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("display.relative", model.displayName(neighbor), model.displayName(anchor)))
                if refused == link.id {
                    Text(tr("offset.refused")).font(.caption).foregroundStyle(.orange)
                } else if abs(shift) >= 0.05 {
                    Text(tr(direction, abs(shift).formatted(.number.precision(.fractionLength(0...1)))))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onHover { inside in
            if inside { hovered = link.id } else if hovered == link.id { hovered = nil }
        }
    }

    private func sourceText(_ display: Display) -> String {
        model.config.sizes[display.id] != nil ? tr("size.manual")
            : display.sizeFromEDID ? tr("size.reported")
            : display.sizeGuessed ? tr("size.default")
            : !display.size.valid ? tr("size.invalid")
            : display.sizePlausible ? tr("size.system") : tr("size.estimate")
    }

    /// The size people know a screen by: its diagonal in inches.
    @ViewBuilder private func sizeRows(_ display: Display) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                TextField(tr("size.inches"), value: Binding(get: { model.size(for: display).diagonalInches },
                                                 set: { model.setDiagonal($0, display: display) }),
                          format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .frame(width: 64).multilineTextAlignment(.trailing)
                    .help(tr("size.diagonal"))
                Text(tr("size.unit")).foregroundStyle(.secondary)
                Button(tr("size.auto")) { model.config.sizes.removeValue(forKey: display.id) }
                    .disabled(model.config.sizes[display.id] == nil)
            }
        } label: {
            Text(model.displayLabel(display.id))
            let size = model.size(for: display)
            let format = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0))
            Text("\(sourceText(display)) · \(size.width.formatted(format))×\(size.height.formatted(format)) mm")
        }
    }
}

/// Hot corner controls with a live preview of the protection band and trigger area.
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
                .padding(.vertical, 16)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("corners.intro"))
                    if !model.cornerConflicts.isEmpty {
                        // The orange mark sits under the corner's own pickers; here is the
                        // explanation and the way out, said once and without alarm.
                        Text(tr("corners.conflict", ScreenCorner.allCases.filter { model.cornerConflicts[$0] != nil }.map(\.label).joined(separator: tr("list.separator"))))
                        Text(tr("corners.disable"))
                        Button(tr("corners.open")) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }.font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                area(tr("corners.guard"), icon: "shield", tint: .blue, value: $model.config.corner, range: 0...200, fallback: 48,
                     help: tr("corners.guardHelp"))
                area(tr("corners.trigger"), icon: "cursorarrow.click", tint: .orange, value: $model.config.trigger, range: 1...48, fallback: 4,
                     help: tr("corners.triggerHelp"))
                Toggle(isOn: $model.showCornerZones) {
                    SettingLabel(tr("corners.show"), icon: "eye", tint: .indigo)
                }.toggleStyle(.switch)
                HStack {
                    Spacer()
                    Button(tr("corners.reset")) { model.resetCornerAreas() }
                        .disabled(model.cornerDefaults)
                        .help(tr("corners.defaults"))
                }
            } footer: {
                Text(tr("corners.preview"))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }

    private func alignment(for corner: ScreenCorner) -> Alignment {
        switch corner {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }

    private var screen: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [.blue.opacity(0.18), .indigo.opacity(0.11)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.blue.opacity(0.4))
            VStack(spacing: 5) {
                Image(systemName: "display").font(.title)
                Text(tr("corners.main")).font(.callout.weight(.medium))
            }.foregroundStyle(.secondary)
            ForEach(ScreenCorner.allCases, id: \.self) { corner in
                let active = model.cornerSetting(corner).action != 0
                let color: Color = model.cornerConflicts[corner] != nil ? .orange : active ? .accentColor : .secondary
                Circle()
                    .fill(color.opacity(active ? 1 : 0.25))
                    .frame(width: 8, height: 8)
                    .padding(4)
                    .background(color.opacity(active ? 0.15 : 0), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(for: corner))
                    .padding(8)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 178)
        .accessibilityHidden(true)
    }

    private func area(_ title: String, icon: String, tint: Color, value raw: Binding<Double>,
                      range: ClosedRange<Double>, fallback: Double,
                      help: String) -> some View {
        // A field accepts any number; only a value inside the range is ever stored.
        let value = Binding(get: { raw.wrappedValue },
                            set: { raw.wrappedValue = BridgeConfiguration.clamped($0, to: range, fallback: fallback) })
        return LabeledContent {
            HStack {
                Slider(value: value, in: range, step: 1) { editing in model.editingCornerZones = editing }
                TextField(title, value: value, format: .number).labelsHidden()
                    .frame(width: 48).multilineTextAlignment(.trailing)
                Text("pt").foregroundStyle(.secondary)
            }
        } label: {
            SettingLabel(title, icon: icon, tint: tint)
        }
        .help(help)
    }
}

/// One corner: its action, its modifier key, and whether it has a protection band.
private struct CornerPicker: View {
    @ObservedObject var model: Model
    let corner: ScreenCorner
    private static let modifiers: [(String, UInt64)] = [
        (tr("corners.noKey"), 0), ("⌘ Command", 1 << 20), ("⌥ Option", 1 << 19), ("⌃ Control", 1 << 18), ("⇧ Shift", 1 << 17)
    ]
    var body: some View {
        let setting = model.cornerSetting(corner)
        // Centered like the pickers inside their fixed width, so the caption sits under them.
        VStack(spacing: 4) {
            Picker(corner.label, selection: Binding(get: { setting.action }, set: { model.setCorner(corner, action: $0) })) {
                Text(tr("corners.off")).tag(0)
                ForEach(CornerActions.all, id: \.self) { Text(CornerActions.name($0) ?? "").tag($0) }
            }.labelsHidden().frame(width: 175)
            Picker(tr("corners.modifier", corner.label), selection: Binding(get: { setting.modifiers }, set: { model.setCorner(corner, modifiers: $0) })) {
                ForEach(Self.modifiers, id: \.1) { Text($0.0).tag($0.1) }
                // A combination imported from System Settings: show it as it is.
                if !Self.modifiers.contains(where: { $0.1 == setting.modifiers }) {
                    Text(HotCornerTarget.modifierLabel(setting.modifiers)).tag(setting.modifiers)
                }
            }.labelsHidden().controlSize(.small).frame(width: 175).disabled(setting.action == 0)
            // One caption slot under the pickers: who fires this corner when it is not
            // simply this app. Left to the system, or covered and guarded by a barrier.
            Group {
                if let system = model.cornerConflicts[corner] {
                    Text(tr("corners.handledLabel")).foregroundStyle(.orange)
                        .help(tr("corners.system", system))
                        .accessibilityLabel(tr("corners.systemLabel", corner.label, system))
                } else if setting.action != 0 && model.isCovered(corner) && model.config.corner > 0 {
                    Text(tr("corners.guarded"))
                } else {
                    // Keeps the row's height; nothing for VoiceOver to stop on.
                    Text(" ").accessibilityHidden(true)
                }
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }
}
