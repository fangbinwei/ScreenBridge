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
                    Text("ScreenBridge")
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
                    Text("隐藏后，从「应用程序」或 Spotlight 打开 ScreenBridge 即可进入设置。")
                }.toggleStyle(.switch)
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth, height: 380)
    }
}

/// 跨屏: position correction and its calibration, crossing beyond a neighbor's extent.
struct CrossingPane: View {
    @ObservedObject var model: Model
    @State private var selectedLink = ""
    @State private var sizesShown = false
    @State private var dimensionsShown = false
    private var link: ScreenLink? { model.links.first { $0.id == selectedLink } ?? model.links.first }

    var body: some View {
        Form {
            if let waiting = model.router.crossingUnavailable {
                Section { Label(waiting, systemImage: "display").foregroundStyle(.secondary) }
            }
            Section {
                Toggle(isOn: $model.config.correctCursor) {
                    Text("跨屏位置校正")
                    Text("按屏幕实际尺寸换算落点，指针跨屏时停在物理上对应的高度。")
                }.toggleStyle(.switch)
                if model.config.correctCursor, let link { calibration(link) }
            }
            if !model.links.isEmpty {
                Section {
                    Toggle(isOn: $model.showGuides) {
                        Text("显示对齐线")
                        Text(model.correctionActive
                             ? "主屏上的编号线延续到每块邻屏，指针从主屏横着过去就落在同号线上。跨过屏幕缝隙应连成直线；不直时在系统排列里拖动屏幕，或调整那一对屏的偏移。"
                             : "\(model.enabled ? "位置校正已关闭" : "尚未启用")：线条显示的是系统原生落点。")
                    }.toggleStyle(.switch)
                }
            }
            Section {
                Toggle(isOn: $model.config.crossBeyond) {
                    Text("超出邻屏范围时也能跨屏")
                    Text("比旁边高或矮的那段边缘也能跨过去。回主屏一碰即过；从主屏出去要持续推一下。")
                }.toggleStyle(.switch)
            }
            Section {
                DisclosureGroup("屏幕尺寸", isExpanded: $sizesShown) {
                    ForEach(model.displays) { display in sizeRows(display) }
                    Text("一般不用改：优先读取显示器自带的尺寸信息。只有对齐线在中间对齐、越往两头越偏时才需要填写。")
                        .font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("高级：直接填宽高（mm）", isExpanded: $dimensionsShown) {
                        ForEach(model.displays) { display in dimensionRows(display) }
                        Text("用于拉伸显示或留黑边的屏幕：填画面可视区域的宽和高，不含边框。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth, height: 600)
    }

    @ViewBuilder private func calibration(_ link: ScreenLink) -> some View {
        if model.links.count > 1 {
            Picker("调整哪两块屏：", selection: Binding(get: { link.id }, set: { selectedLink = $0 })) {
                ForEach(model.links) { Text(model.title(for: $0)).tag($0.id) }
            }
        }
        Picker("对齐：", selection: Binding(get: { model.calibration(for: link.id).alignment },
                                        set: { model.setAlignment($0, link: link.id) })) {
            Text("自动（跟随系统排列）").tag("auto")
            Text(link.vertical ? "左边" : "顶边").tag("start")
            Text("中心").tag("center")
            Text(link.vertical ? "右边" : "底边").tag("end")
        }
        let offset = model.calibration(for: link.id).offset
        let value = Binding(get: { offset }, set: { model.setOffset($0, link: link.id) })
        LabeledContent(link.vertical ? "左右偏移：" : "上下偏移：") {
            HStack(spacing: 6) {
                // Type the amount directly; the stepper is for fine 1 mm touches.
                TextField("偏移", value: value, format: .number.precision(.fractionLength(0...1)))
                    .labelsHidden().frame(width: 64).multilineTextAlignment(.trailing)
                Stepper("偏移", value: value, in: -3000...3000, step: 1).labelsHidden()
                Text("mm").foregroundStyle(.secondary)
                Text(offset == 0 ? "" : offset > 0 ? (link.vertical ? "往左" : "往上") : (link.vertical ? "往右" : "往下"))
                    .foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
                Button("恢复") { model.resetPair(link.id) }.disabled(model.config.pairs[link.id] == nil)
            }
        }
        Text(link.vertical ? "正数往左、负数往右，可直接输入毫米数后按回车。" : "正数往上、负数往下，可直接输入毫米数后按回车。")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func sourceText(_ display: Display) -> String {
        model.config.sizes[display.id] != nil ? "手动填写"
            : display.sizeFromEDID ? "显示器自带信息" : display.sizePlausible ? "系统读数" : "系统估算，比例不对，可能不准"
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
                Button("自动") { model.config.sizes.removeValue(forKey: display.id) }
                    .disabled(model.config.sizes[display.id] == nil)
            }
        } label: {
            Text(model.displayLabel(display.id))
            Text("\(sourceText(display)) · \(model.size(for: display).width.formatted(.number.precision(.fractionLength(0))))×\(model.size(for: display).height.formatted(.number.precision(.fractionLength(0)))) mm")
        }
    }

    @ViewBuilder private func dimensionRows(_ display: Display) -> some View {
        LabeledContent(model.displayLabel(display.id)) {
            HStack(spacing: 6) {
                TextField("宽", value: Binding(get: { model.size(for: display).width },
                                               set: { model.setDimension($0, display: display, width: true) }),
                          format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .frame(width: 64).multilineTextAlignment(.trailing)
                Text("×")
                TextField("高", value: Binding(get: { model.size(for: display).height },
                                               set: { model.setDimension($0, display: display, width: false) }),
                          format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .frame(width: 64).multilineTextAlignment(.trailing)
                Text("mm").foregroundStyle(.secondary)
            }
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
                    Text("动作由 ScreenBridge 执行，被邻屏挡住的角同样能用，并自动加护栏。")
                    if !model.cornerConflicts.isEmpty {
                        HStack {
                            Label("系统设置里也设了\(model.cornerConflicts.keys.map(\.label).sorted().joined(separator: "、"))角，会触发两次。",
                                  systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                            Button("打开系统设置…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Section {
                area("保护区域：", value: $model.config.corner, range: 0...200, fallback: 48,
                     help: "被邻屏挡住的角，在这段边缘往外推会被挡住，顺着边缘推到角尖。0 = 不加护栏。按住 Shift 可越过。")
                area("触发区域：", value: $model.config.trigger, range: 1...48, fallback: 4,
                     help: "指针进入角尖这个范围就执行动作。默认 4，与系统触发角一样大；调大更容易误触。")
                Toggle("在屏幕上显示区域", isOn: $model.showCornerZones).toggleStyle(.switch)
                HStack {
                    Spacer()
                    Button("恢复默认") { model.resetCornerAreas() }
                        .disabled(model.cornerDefaults)
                        .help("保护区域 48 pt，触发区域 4 pt")
                }
            } footer: {
                Text("拖动滑块时，屏幕角落会实时画出区域：半透明为保护区域，实心为触发区域。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth, height: 490)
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
        let trailing = corner == .topRight || corner == .bottomRight
        VStack(alignment: trailing ? .trailing : .leading, spacing: 4) {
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
            HStack(spacing: 4) {
                if model.cornerConflicts[corner] != nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help("系统设置里这个角也设了「\(model.cornerConflicts[corner] ?? "")」，会触发两次。")
                }
                Text(model.isCovered(corner) ? "被邻屏挡住 · 有护栏" : " ")
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }
}
