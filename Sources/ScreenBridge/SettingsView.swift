import SwiftUI
import BridgeCore

// Settings follow HIG › Patterns › Settings (macOS): toolbar panes (see
// SettingsWindow), grouped forms, switches for the settings that govern a group,
// changes applied immediately, nothing critical at the bottom of the window.

private let paneWidth: CGFloat = 540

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
        case .failed: return tr("updates.failed")
        case .skipped: return tr("updates.skipped")
        case .installing: return tr("updates.installing")
        case .staged: return tr("updates.staged")
        case .installFailed: return tr("updates.installFailed")
        }
    }

    private var height: CGFloat {
        let rows = CGFloat(model.displays.count) * 42
        let extra: CGFloat = (model.trusted ? 0 : 18) + (updates.available == nil ? 0 : 48)
            + (model.validation == nil ? 0 : 48)
            + (model.needsAccessRecovery ? (showsAccessHelp ? 146 : 32) : 0)
            + (model.rehearsal ? 0 : 136)
        return min(372 + rows + extra, (NSScreen.main?.visibleFrame.height ?? 900) - 110)
    }
    private var running: Binding<Bool> {
        Binding(get: { model.enabled || model.waitingForDisplays }, set: { _ in model.toggle() })
    }
    var body: some View {
        Form {
            Section {
                if model.trusted {
                    Toggle(isOn: running) {
                        Text(tr("general.enable", AppEdition.name))
                        Text(model.status)
                    }
                    .toggleStyle(.switch)
                    .disabled(!running.wrappedValue && model.validation != nil)
                } else {
                    LabeledContent {
                        Button(tr("general.grant")) { model.toggle() }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                    } label: {
                        Text(tr("general.enable", AppEdition.name))
                        Text(tr("status.access"))
                            .fixedSize(horizontal: false, vertical: true)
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
            }
            Section {
                Toggle(isOn: $model.showMenuBarIcon) {
                    Text(tr("general.icon"))
                    Text(tr("general.spotlight"))
                }.toggleStyle(.switch)
            }
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(updates.installed.map { AppEdition.name + " " + $0.number } ?? AppEdition.name)
                        if let message = updateMessage {
                            Text(message).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 34, alignment: .leading)
                    Spacer()
                    Button(tr("updates.check")) { updates.checkNow() }
                        .disabled(!updates.canCheck || updates.busy)
                }
                if let version = updates.available {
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
                    Text(tr("updates.automatic"))
                    Text(tr(model.showMenuBarIcon ? "updates.hint" : "updates.hintHidden"))
                }
                .toggleStyle(.switch)
                .disabled(!updates.canCheck || updates.holdsUpdateFiles)
            }
            Section(tr("general.displays")) {
                ForEach(model.displays) { screen in
                    Label {
                        Text(model.displayLabel(screen.id))
                        Text("\(Int(screen.bounds.width))×\(Int(screen.bounds.height))")
                    } icon: {
                        Image(systemName: screen.bounds.height > screen.bounds.width ? "rectangle.portrait" : "display")
                    }
                }
            }
            if !model.rehearsal {
                LocalDataSection(model: model, updates: updates)
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth, height: height)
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
                VStack(alignment: .leading, spacing: 4) {
                    if model.recordingDiagnostics {
                        Label(tr("debug.active"), systemImage: "record.circle.fill")
                            .foregroundStyle(.red)
                    } else {
                        Text(tr("debug.title"))
                    }
                    Text(tr(model.recordingDiagnostics
                            ? (model.enabled ? "debug.recording" : "debug.paused") : "debug.hint"))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
        // edge borrows the instruction line below, so the window never resizes.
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
    /// The window follows the pane: as tall as its rows need, never taller than the screen.
    private var height: CGFloat {
        var rows: CGFloat = links.isEmpty ? 390 : 574
        if !links.isEmpty { rows += DiagramLayout.editorHeight }
        if links.count > 1 { rows += 16 } // Second line reserved for crossing hints.
        // The lines above and under the picture.
        if showsIntroduction { rows += 24 }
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
                        CrossingDiagramView(diagram: model.router.diagram(from: main), router: model.router, main: main,
                                            displays: model.displays, corrected: model.config.correctCursor,
                                            paused: !model.enabled, highlighted: hovered ?? editing,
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
                            Text(tr("layout.rehearsal")).font(.caption).foregroundStyle(.orange)
                        }
                        if !links.isEmpty {
                            ForEach(arrangementNotes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                            if showsIntroduction {
                                HStack(spacing: 12) {
                                    Text(tr("layout.try")).fontWeight(.medium)
                                    calibrationButton.buttonStyle(.link)
                                }
                            }
                            if let drag = newShortEdge {
                                Text(shortEdgeMessage(drag)).font(.caption).foregroundStyle(.orange)
                            } else if !dragsByLink.isEmpty {
                                Text(showsIntroduction && model.candidate == nil ? tr("layout.dragHint")
                                     : model.rehearsal ? tr("layout.preview")
                                     : tr("layout.instructions"))
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(model.enabled ? tr("layout.test")
                                                   : tr("layout.paused"))
                                    .font(.caption).foregroundStyle(model.enabled ? Color.secondary : Color.orange)
                            }
                        }
                    }
                }
                if links.isEmpty {
                    // One display, or several that share no edge in the system arrangement.
                    Label(model.displays.count < 2 ? tr("layout.single")
                            : tr("layout.disjoint"),
                          systemImage: "display").foregroundStyle(.secondary)
                    // Two displays mirroring leave one, and nothing above says why.
                    if model.displaysMirrored {
                        Text(tr("layout.mirror")).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    HStack {
                        Button(action: model.undoArrangement) {
                            Label(tr("layout.undo"), systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                        }
                        .help(tr("layout.undo"))
                        .disabled(!model.canUndoArrangement || model.arranging)
                        Button {
                            model.beginRestoreConfirmation()
                            restoreAsked = true
                        } label: {
                            Label(tr("layout.restore"), systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly)
                        }
                        .help(tr("layout.restore"))
                        .disabled(!model.canRestoreOpeningArrangement || model.arranging)
                        Spacer()
                        if let main = model.mainID, !offsetLinks.isEmpty, model.arrangementAvailable {
                            Button(tr("offset.calibrate")) { model.showsOffsetCalibration.toggle() }
                                .disabled(model.arranging || model.rehearsal || model.candidate != nil)
                                .popover(isPresented: $model.showsOffsetCalibration) {
                                    offsetCalibration(main: main)
                                }
                        }
                        if !model.displays.allSatisfy(needsSizeRow) {
                            Button(tr(model.sizesRequested ? "size.collapse" : "size.title")) {
                                model.sizesRequested.toggle()
                            }
                        }
                        if !showsIntroduction { calibrationButton }
                    }
                    .confirmationDialog(tr("layout.confirm"), isPresented: $restoreAsked) {
                        Button(tr("button.restore")) { model.restoreOpeningArrangement() }
                        Button(tr("button.cancel"), role: .cancel) {}
                    }
                    .onChange(of: restoreAsked) { open in
                        if !open { model.endRestoreConfirmation() }
                    }
                    Toggle(isOn: $model.config.correctCursor) {
                        Text(tr("layout.align"))
                        Text(tr("layout.alignHint"))
                    }.toggleStyle(.switch)
                    Toggle(isOn: $model.config.crossBeyond) {
                        Text(tr("layout.nearest"))
                        Text(tr("layout.nearestHint"))
                    }.toggleStyle(.switch)
                    Toggle(tr("layout.guides"), isOn: $model.showGuides).toggleStyle(.switch)
                }
            }
            if !sizeDisplays.isEmpty {
                Section {
                    if sizeDisplays.contains(where: unreliable) {
                        Label(tr("size.required"), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    ForEach(sizeDisplays) { display in sizeRows(display).disabled(model.arranging) }
                    Text(tr("size.explain"))
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text(tr("size.title"))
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
                .padding(.vertical, 6)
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
                area(tr("corners.guard"), value: $model.config.corner, range: 0...200, fallback: 48,
                     help: tr("corners.guardHelp"))
                area(tr("corners.trigger"), value: $model.config.trigger, range: 1...48, fallback: 4,
                     help: tr("corners.triggerHelp"))
                Toggle(tr("corners.show"), isOn: $model.showCornerZones).toggleStyle(.switch)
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
        .frame(width: paneWidth, height: model.cornerConflicts.isEmpty ? 490 : 580)
    }

    private var screen: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.accentColor.opacity(0.18))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.5)))
            .overlay(Text(tr("corners.main")).font(.caption).foregroundStyle(.secondary))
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
