import SwiftUI
import BridgeCore

struct SettingsView: View {
    @ObservedObject var model: Model
    let closeSettings: () -> Void
    @State private var tuning = false
    @State private var advanced = false
    @State private var selectedLink = ""
    @State private var selectedDisplay = ""
    private var link: ScreenLink? { model.links.first { $0.id == selectedLink } ?? model.links.first }
    private var display: Display? { model.displays.first { $0.id == selectedDisplay } ?? model.displays.first }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range, step: 1) { editing in model.editingCornerZones = editing }
            Text("\(Int(value.wrappedValue.rounded())) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }
    private func number(_ title: String, value: Binding<Double>, unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 85)
            Text(unit).foregroundStyle(.secondary).frame(width: 24)
        }
    }
    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "display.2").font(.system(size: 32)).foregroundStyle(.blue)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("ScreenBridge").font(.title2.bold())
                Text("保护触发角，自由跨屏").foregroundStyle(.secondary)
            }
            Spacer()
            Text(model.enabled ? "运行中" : model.waitingForDisplays ? "等待显示器" : "已暂停").font(.caption.bold())
                .padding(7).background(model.enabled ? Color.green.opacity(0.15) : Color.gray.opacity(0.12))
                .clipShape(Capsule())
        }
    }
    private var screens: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 16) {
                Text("已识别 \(model.displays.count) 块屏幕 · \(model.links.count) 处跨屏连接").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190))], alignment: .leading, spacing: 16) {
                    ForEach(model.displays) { screen in
                        HStack(spacing: 10) {
                            Image(systemName: screen.bounds.height > screen.bounds.width ? "rectangle.portrait" : "display")
                                .font(.title2).foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.displayLabel(screen.id)).font(.callout.weight(.medium)).lineLimit(2)
                                Text(model.links.contains { $0.contains(screen.id) } ? "自动加入保护" : "暂无共享边缘")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text("左右、上下跨屏均自动识别，无需切换屏幕组合。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(10)
        }
    }
    private var pairTuning: some View {
        DisclosureGroup(isExpanded: $tuning) {
            VStack(alignment: .leading, spacing: 12) {
                if let link {
                    Picker("微调对象", selection: Binding(get: { self.link?.id ?? "" }, set: { id in
                        selectedLink = id
                        if model.guideLink != nil { model.guideLink = id }
                    })) {
                        ForEach(model.links) { Text(model.title(for: $0)).tag($0.id) }
                    }
                    Text(link.vertical ? "从上屏进入下屏，调整下屏的鼠标落点：" : "从左屏进入右屏，调整右屏的鼠标落点：")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button { model.nudge(1, link: link.id) } label: {
                            Label(link.vertical ? "往左一点" : "往上一点", systemImage: link.vertical ? "arrow.left" : "arrow.up")
                        }
                        Button { model.nudge(-1, link: link.id) } label: {
                            Label(link.vertical ? "往右一点" : "往下一点", systemImage: link.vertical ? "arrow.right" : "arrow.down")
                        }
                        Spacer()
                        let offset = model.calibration(for: link.id).offset
                        if offset != 0 {
                            Text("已微调 \(offset > 0 ? (link.vertical ? "往左" : "往上") : (link.vertical ? "往右" : "往下")) \(abs(offset).formatted(.number.precision(.fractionLength(0...1)))) mm")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("恢复自动") { model.resetPair(link.id) }
                            .disabled(model.config.pairs[link.id] == nil)
                    }
                    Picker("实际对齐", selection: Binding(get: { model.calibration(for: link.id).alignment },
                                                           set: { model.setAlignment($0, link: link.id) })) {
                        Text("自动").tag("auto")
                        Text(link.vertical ? "左边" : "顶边").tag("start")
                        Text("中心").tag("center")
                        Text(link.vertical ? "右边" : "底边").tag("end")
                    }.pickerStyle(.segmented)
                    Text("对齐方式是基准，「往上 / 往下一点」在基准上再加偏移，两者叠加。自动：跟随系统设置里的屏幕排列，并按实际尺寸换算。双向同时生效；切换微调对象不会停用其他连接。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                } else {
                    Text("连接至少两块具有共享边缘的扩展显示器后，可在这里微调。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.top, 12)
        } label: { sectionTitle("某次跨屏有偏差？", isExpanded: $tuning) }.font(.callout)
    }
    private func guidesToggle(_ link: ScreenLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("显示对齐线", isOn: Binding(get: { model.guideLink != nil },
                                            set: { model.guideLink = $0 ? link.id : nil }))
            Text(model.correctionActive
                 ? "\(model.title(for: link))：线条位置就是当前校正后的落点，三条线跨过两块屏后应连成直线。不直时，在「系统设置 › 显示器 › 排列」里上下拖动屏幕（自动对齐会跟随），或展开下方微调，每次 1 mm。"
                 : "\(model.title(for: link))：\(model.enabled ? "位置校正已关闭" : "尚未启用")，线条显示的是系统原生落点。不直时，在「系统设置 › 显示器 › 排列」里上下拖动屏幕\(model.config.correctCursor ? "；微调在启用后生效" : "")。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private static let modifierChoices: [(String, UInt64)] = [
        ("无修饰键", 0), ("⌘ Command", 1 << 20), ("⌥ Option", 1 << 19), ("⌃ Control", 1 << 18), ("⇧ Shift", 1 << 17)
    ]
    private var cornersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("触发角").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(ScreenCorner.allCases, id: \.self) { corner in
                    GridRow {
                        Text(corner.label)
                        Picker(corner.label, selection: Binding(get: { model.cornerSetting(corner).action },
                                                                set: { model.setCorner(corner, action: $0) })) {
                            Text("不使用").tag(0)
                            ForEach(CornerActions.all, id: \.self) { Text(CornerActions.name($0) ?? "").tag($0) }
                        }.labelsHidden().frame(width: 160)
                        Picker("\(corner.label)修饰键", selection: Binding(get: { model.cornerSetting(corner).modifiers },
                                                                       set: { model.setCorner(corner, modifiers: $0) })) {
                            ForEach(Self.modifierChoices, id: \.1) { Text($0.0).tag($0.1) }
                        }.labelsHidden().frame(width: 120).disabled(model.cornerSetting(corner).action == 0)
                        Text(model.isCovered(corner) ? "被邻屏挡住 · 有护栏" : "")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let system = model.cornerConflicts[corner] {
                        GridRow {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            HStack {
                                Text("⚠ 系统设置里这个角也设了「\(system)」，会触发两次。")
                                    .font(.caption).foregroundStyle(.orange)
                                Button("打开系统设置") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }.controlSize(.small)
                            }.gridCellColumns(3)
                        }
                    }
                }
            }
            Text("动作由 ScreenBridge 执行，不需要在系统设置里配置；被邻屏挡住的角同样能用。在系统的「触发角」里把这些角设为「无」，避免重复触发。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var advancedSettings: some View {
        DisclosureGroup(isExpanded: $advanced) {
            VStack(alignment: .leading, spacing: 12) {
                if model.config.correctCursor, let display {
                    Picker("屏幕尺寸", selection: Binding(get: { self.display?.id ?? "" }, set: { selectedDisplay = $0 })) {
                        ForEach(model.displays) { Text(model.displayLabel($0.id)).tag($0.id) }
                    }
                    number("可视区域宽度", value: Binding(get: { model.size(for: display).width },
                                                      set: { model.setDimension($0, display: display, width: true) }), unit: "mm")
                    number("可视区域高度", value: Binding(get: { model.size(for: display).height },
                                                      set: { model.setDimension($0, display: display, width: false) }), unit: "mm")
                    Button("恢复自动读取尺寸") { model.config.sizes.removeValue(forKey: display.id) }
                        .disabled(model.config.sizes[display.id] == nil)
                    Text("越靠近边缘偏差越大时，才需要测量并修改尺寸；不含边框。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                slider("保护区域", value: $model.config.corner, range: 0...200)
                Text("被邻屏挡住的触发角：在这段边缘往外推会被挡住，不会滑到邻屏，顺着边缘就能推到角尖。默认 48，设为 0 不加护栏。按住 Shift 可随时越过。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                slider("触发区域", value: $model.config.trigger, range: 1...48)
                Text("指针进入角尖这个范围就执行该角的动作。默认 4，与系统触发角一样大；调大更容易触发，也更容易在角落附近点按钮时误触。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Toggle("在屏幕上显示触发角区域", isOn: $model.showCornerZones)
                    Spacer()
                    Button("恢复默认") { model.resetCornerAreas() }
                        .disabled(model.cornerDefaults)
                        .help("保护区域 48 pt，触发区域 4 pt")
                }
                Text("拖动滑块时也会临时显示。被邻屏挡住的角画出保护区域和触发区域，其他角只画触发区域。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 12)
        } label: { sectionTitle("高级设置", isExpanded: $advanced) }.font(.callout)
    }
    /// On macOS a DisclosureGroup toggles only from its arrow; make the whole title row a button.
    private func sectionTitle(_ title: String, isExpanded: Binding<Bool>) -> some View {
        Button { withAnimation { isExpanded.wrappedValue.toggle() } } label: {
            Text(title).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = model.validation { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack {
                Text(model.status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if model.trusted {
                    Button(model.enabled || model.waitingForDisplays ? "暂停" : "启用") { model.toggle() }
                        .buttonStyle(.borderedProminent).disabled(!model.enabled && !model.waitingForDisplays && model.validation != nil)
                } else {
                    Button("授予辅助功能权限") { model.authorize() }.buttonStyle(.borderedProminent)
                }
                Button("关闭设置", action: closeSettings)
                    .keyboardShortcut("w", modifiers: .command)
                    .help("关闭窗口，ScreenBridge 继续在菜单栏运行")
            }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    screens
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("跨屏位置校正", isOn: $model.config.correctCursor)
                        Text(model.config.correctCursor
                             ? "按屏幕实际尺寸校正跨屏落点，默认跟随系统排列。触发角保护同时生效。"
                             : "只保留触发角保护，普通跨屏移动沿用 macOS。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("超出邻屏范围时也能跨屏", isOn: $model.config.crossBeyond)
                        Text(model.config.crossBeyond
                             ? "一块屏比旁边的屏高或矮时，超出的那段边缘也能跨过去，落到对方最近的一端。回主屏一碰即过；从主屏往外要持续推一下，轻碰停在边缘。"
                             : "与 macOS 一致：旁边没有屏幕的那段边缘会停住，过不去。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let link { guidesToggle(link) }
                    if model.config.correctCursor { pairTuning }
                    Divider()
                    cornersSection
                    Divider()
                    advancedSettings
                    Text("不会修改系统排列。\(model.cornerSummary)拖拽沿用系统规则。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(24)
            }
            Divider()
            controls.padding(20)
        }
        .frame(minWidth: 540, idealWidth: 540, minHeight: 580, idealHeight: 620)
        .onChange(of: model.config) { _ in model.saveAndApply() }
    }
}
