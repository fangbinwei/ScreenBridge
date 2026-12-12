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

/// 跨屏: a to-scale picture of where the pointer lands, the correction switch, one
/// offset per seam between displays, and the screen sizes the correction relies on.
struct CrossingPane: View {
    @ObservedObject var model: Model
    @State private var sizesShown = false
    @State private var dimensionsShown = false
    /// The seam whose offset row the pointer is over; highlighted in the picture.
    @State private var hovered: String?
    private var links: [ScreenLink] {
        model.links.sorted {
            $0.first.bounds.minX == $1.first.bounds.minX ? $0.first.bounds.minY < $1.first.bounds.minY
                                                         : $0.first.bounds.minX < $1.first.bounds.minX
        }
    }
    private var unreliableSize: Bool {
        model.displays.contains { !$0.sizeFromEDID && !$0.sizePlausible && model.config.sizes[$0.id] == nil }
    }

    var body: some View {
        Form {
            Section {
                if let main = model.mainID {
                    CrossingDiagramView(diagram: model.router.diagram(from: main), router: model.router, main: main,
                                        displays: model.displays, corrected: model.config.correctCursor, highlighted: hovered)
                }
                if let waiting = model.router.crossingUnavailable {
                    Label(waiting, systemImage: "display").foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("线跨过屏缝是直的，指针横着过去就落在同样的高度；未校正时离基准点越远偏得越多。拖动主屏上的箭头，看指针从那里出去会落在哪（蓝色圆点是落点）。")
                        Text("● 基准点：偏移为 0 时，在系统设置的排列里对齐这一点，打开校正后就不用再调。")
                        Text("图是按设置推算的。实际是否对齐，打开「在屏幕上显示对齐线」跨过屏缝看：全部同向偏同样多，调偏移；中间直、两头越偏越多，查屏幕尺寸。")
                        if !model.enabled {
                            Text("ScreenBridge 未启用：图按当前设置演示，实际仍是系统原生落点。").foregroundStyle(.orange)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle(isOn: $model.config.correctCursor) {
                    Text("跨屏位置校正")
                    Text("按屏幕实际尺寸换算，指针跨过去后停在和原来一样高的地方。")
                }.toggleStyle(.switch)
                if let main = model.mainID {
                    ForEach(links) { link in offsetRow(link, main: main) }
                }
                if !links.isEmpty && !model.config.correctCursor {
                    Text("校正关闭时，偏移只改变图上的偏差，实际落点仍是系统原生。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !model.links.isEmpty {
                Section {
                    Toggle(isOn: $model.showGuides) {
                        Text("在屏幕上显示对齐线")
                        Text(model.correctionActive
                             ? "把图上的编号线画到真实屏幕上，用来核对：跨过屏幕缝隙应连成直线。"
                             : "\(model.enabled ? "位置校正已关闭" : "尚未启用")：屏幕上的线显示的是系统原生落点。")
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
                    if unreliableSize {
                        Label("有显示器的尺寸读数不可靠，请填写它的英寸数，否则校正可能不准。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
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
        .frame(width: 720, height: 800)
        .onAppear { if unreliableSize { sizesShown = true } }
    }

    /// One seam: how far the neighbor really sits from where the system arrangement
    /// has it. The stored offset is "second display relative to first"; the caption
    /// says it as the neighbor's movement in the picture.
    @ViewBuilder private func offsetRow(_ link: ScreenLink, main: String) -> some View {
        let offset = model.calibration(for: link.id).offset
        let value = Binding(get: { offset }, set: { model.setOffset($0, link: link.id) })
        let neighbor = link.second.id == main ? link.first.id : link.second.id
        let shift = link.neighborShift(offset: offset, main: main)
        let direction = link.vertical ? (shift > 0 ? "靠右" : "靠左") : (shift > 0 ? "低" : "高")
        LabeledContent {
            HStack(spacing: 6) {
                // Type the amount directly; the stepper is for fine 1 mm touches.
                TextField("偏移", value: value, format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .frame(width: 64).multilineTextAlignment(.trailing)
                Stepper("偏移", value: value, in: -3000...3000, step: 1).labelsHidden()
                Text("mm").foregroundStyle(.secondary)
                Button("恢复") { model.resetPair(link.id) }.disabled(model.config.pairs[link.id] == nil)
            }
        } label: {
            Text(model.title(for: link))
            Text(abs(shift) < 0.05 ? "偏移 0：与系统排列一致"
                 : "\(model.displayName(neighbor)) 实际比排列\(direction) \(abs(shift).formatted(.number.precision(.fractionLength(0...1)))) mm")
        }
        .onHover { inside in
            if inside { hovered = link.id } else if hovered == link.id { hovered = nil }
        }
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
