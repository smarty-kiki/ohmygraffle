import SwiftUI
import OhMyGraffleCore

// MARK: - Inspector panel (J1–J4, J7, D19)

struct InspectorPanel: View {
    @Bindable var model: EditorModel

    private var singleShape: ShapeObject? {
        let shapes = model.selectedShapes
        return shapes.count == 1 ? shapes[0] : nil
    }

    private var singleConnector: ConnectorObject? {
        let connectors = model.selectedConnectors
        return connectors.count == 1 ? connectors[0] : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("属性")
                    .font(.headline)
                    .padding(.top, 2)

                if model.selection.isEmpty {
                    Text("选择画布上的对象以编辑属性")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if let shape = singleShape {
                    shapeSections(shape)
                } else if let template = model.editableShapeIDs.first.flatMap({ model.document.shape(withID: $0) }) {
                    bulkShapeSections(template)
                }

                if let connector = singleConnector {
                    connectorSections(connector)
                } else if !model.selectedConnectors.isEmpty {
                    bulkConnectorSections()
                }

                if model.selectedShapes.isEmpty, model.selectedConnectors.isEmpty, !model.selectedGroups.isEmpty {
                    groupSection()
                }

                Divider()
                PaletteSection(model: model)
            }
            .padding(14)
        }
    }

    // MARK: J1 / J2 / J3 – shape

    @ViewBuilder
    private func shapeSections(_ shape: ShapeObject) -> some View {
        section("对象") {
            HStack(spacing: 8) {
                NumberField(label: "X", value: Double(shape.frame.minX)) { v in updateFrame(shape, x: v) }
                NumberField(label: "Y", value: Double(shape.frame.minY)) { v in updateFrame(shape, y: v) }
            }
            HStack(spacing: 8) {
                NumberField(label: "宽", value: Double(shape.frame.width)) { v in updateFrame(shape, width: v) }
                NumberField(label: "高", value: Double(shape.frame.height)) { v in updateFrame(shape, height: v) }
            }
            HStack(spacing: 8) {
                NumberField(label: "圆角", value: shape.cornerRadius) { v in model.setCornerRadius(v, mergeKey: "corner-\(shape.id.uuidString)") }
                Spacer()
            }
            HStack {
                Text("透明度").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { model.document.shape(withID: shape.id)?.opacity ?? shape.opacity },
                        set: { v in model.setOpacity(v, mergeKey: "opacity-\(shape.id.uuidString)") }
                    ),
                    in: 0...1
                )
                Text("\(Int(shape.opacity * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 38, alignment: .trailing)
            }
            if shape.isImage {
                Text("图片形状：可拖动缩放手柄调整大小。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        section("样式") {
            shapeStyleControls(shape)
        }

        section("文字") {
            textStyleControls(shape, showContent: true)
        }
    }

    @ViewBuilder
    private func bulkShapeSections(_ template: ShapeObject) -> some View {
        section("样式（\(max(model.editableShapeIDs.count, 1)) 个对象）") {
            shapeStyleControls(template)
        }
        section("文字") {
            textStyleControls(template, showContent: false)
        }
    }

    @ViewBuilder
    private func shapeStyleControls(_ shape: ShapeObject) -> some View {
        Toggle(
            "填充",
            isOn: Binding(
                get: { shape.fill.color != nil },
                set: { on in model.setFill(on ? .solid(.white) : .none) }
            )
        )
        .font(.footnote)

        if let fillColor = shape.fill.color {
            ColorPicker(
                "填充颜色",
                selection: Binding(
                    get: { fillColor.swiftUIColor },
                    set: { c in model.setFill(.solid(RGBAColor(c)), mergeKey: "fillColor") }
                ),
                supportsOpacity: true
            )
            .font(.footnote)
        }

        Toggle(
            "描边",
            isOn: Binding(
                get: { shape.stroke != nil },
                set: { on in model.setStrokeEnabled(on) }
            )
        )
        .font(.footnote)

        if let stroke = shape.stroke {
            ColorPicker(
                "描边颜色",
                selection: Binding(
                    get: { stroke.color.swiftUIColor },
                    set: { c in model.setStrokeColor(RGBAColor(c), mergeKey: "strokeColor") }
                )
            )
            .font(.footnote)
            HStack {
                Text("粗细").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { stroke.width },
                        set: { v in model.setStrokeWidth(v, mergeKey: "strokeWidth") }
                    ),
                    in: 0.5...12
                )
                Text(String(format: "%.1f", stroke.width))
                    .font(.caption.monospacedDigit())
                    .frame(width: 30, alignment: .trailing)
            }
            Picker(
                "线型",
                selection: Binding(
                    get: { dashKind(stroke.dash) },
                    set: { kind in model.setStrokeDash(dashPattern(kind)) }
                )
            ) {
                Text("实线").tag(0)
                Text("虚线").tag(1)
                Text("点线").tag(2)
            }
            .pickerStyle(.segmented)
            .font(.footnote)
        }

        Toggle(
            "阴影",
            isOn: Binding(
                get: { shape.shadow != nil },
                set: { on in model.setShadowEnabled(on) }
            )
        )
        .font(.footnote)

        if let shadow = shape.shadow {
            HStack {
                Text("模糊").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { shadow.blur },
                        set: { v in model.setShadowBlur(v, mergeKey: "shadowBlur") }
                    ),
                    in: 0...30
                )
                Text("\(Int(shadow.blur))")
                    .font(.caption.monospacedDigit())
                    .frame(width: 26, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private func textStyleControls(_ shape: ShapeObject, showContent: Bool) -> some View {
        if showContent {
            TextField(
                "文字内容",
                text: Binding(
                    get: { model.document.shape(withID: shape.id)?.text ?? shape.text },
                    set: { v in model.setText(v, mergeKey: "textField-\(shape.id.uuidString)") }
                ),
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...4)
            .font(.footnote)
        }

        Picker(
            "字体",
            selection: Binding(
                get: { shape.textStyle.fontName },
                set: { v in model.setFontName(v) }
            )
        ) {
            ForEach(TextStyle.availableFonts, id: \.fontName) { font in
                Text(font.displayName).tag(font.fontName)
            }
        }
        .pickerStyle(.menu)
        .font(.footnote)

        HStack(spacing: 8) {
            Text("字号").font(.caption).foregroundStyle(.secondary)
            NumberField(label: "", value: shape.textStyle.fontSize) { v in
                model.setFontSize(v, mergeKey: "fontSize")
            }
            Spacer()
            Toggle("B", isOn: Binding(get: { shape.textStyle.isBold }, set: { model.setBold($0) }))
                .toggleStyle(.button)
                .font(.caption.bold())
            Toggle("I", isOn: Binding(get: { shape.textStyle.isItalic }, set: { model.setItalic($0) }))
                .toggleStyle(.button)
                .font(.caption.italic())
            Toggle("U", isOn: Binding(get: { shape.textStyle.isUnderlined }, set: { model.setUnderline($0) }))
                .toggleStyle(.button)
                .font(.caption)
        }

        ColorPicker(
            "文字颜色",
            selection: Binding(
                get: { shape.textStyle.color.swiftUIColor },
                set: { c in model.setTextColor(RGBAColor(c), mergeKey: "textColor") }
            )
        )
        .font(.footnote)

        HStack(spacing: 6) {
            Text("水平").font(.caption).foregroundStyle(.secondary)
            Picker(
                "",
                selection: Binding(
                    get: { shape.textStyle.horizontalAlignment },
                    set: { model.setTextHorizontalAlignment($0) }
                )
            ) {
                Image(systemName: "text.alignleft").tag(TextHorizontalAlignment.left)
                Image(systemName: "text.aligncenter").tag(TextHorizontalAlignment.center)
                Image(systemName: "text.alignright").tag(TextHorizontalAlignment.right)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }

        HStack(spacing: 6) {
            Text("垂直").font(.caption).foregroundStyle(.secondary)
            Picker(
                "",
                selection: Binding(
                    get: { shape.textStyle.verticalAlignment },
                    set: { model.setTextVerticalAlignment($0) }
                )
            ) {
                Text("上").tag(TextVerticalAlignment.top)
                Text("中").tag(TextVerticalAlignment.middle)
                Text("下").tag(TextVerticalAlignment.bottom)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    // MARK: J4 – connector

    @ViewBuilder
    private func connectorSections(_ connector: ConnectorObject) -> some View {
        section("连接线") {
            Picker(
                "线型",
                selection: Binding(
                    get: { connector.routing.isAuto ? 0 : 1 },
                    set: { value in
                        if value == 0 {
                            model.setConnectorRouting(.orthogonalAuto)
                        } else {
                            model.switchSelectedToManualRouting()
                        }
                    }
                )
            ) {
                Text("自动优化").tag(0)
                Text("手工折线").tag(1)
            }
            .pickerStyle(.segmented)
            .font(.footnote)

            // D20：自动优化连接线按两个形状的相对方向自动选择所在边；手工折线可手动指定边
            if connector.routing.isAuto && !connector.isSelfLoop {
                let resolvedSides = model.resolvedConnectors[connector.id]
                HStack(spacing: 6) {
                    Text("连接边").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("自动：起点\(sideTitle(resolvedSides?.sourceSide ?? connector.source.side)) → 终点\(sideTitle(resolvedSides?.targetSide ?? connector.target.side))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("会随两个形状的相对方向自动换边，并在该边中部自动排布连接点。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Text("起点边").font(.caption).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                    Picker("", selection: Binding(get: { connector.source.side }, set: { model.setConnectorSourceSide($0) })) {
                        Text("上").tag(PortSide.top)
                        Text("右").tag(PortSide.right)
                        Text("下").tag(PortSide.bottom)
                        Text("左").tag(PortSide.left)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                HStack(spacing: 6) {
                    Text("终点边").font(.caption).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                    Picker("", selection: Binding(get: { connector.target.side }, set: { model.setConnectorTargetSide($0) })) {
                        Text("上").tag(PortSide.top)
                        Text("右").tag(PortSide.right)
                        Text("下").tag(PortSide.bottom)
                        Text("左").tag(PortSide.left)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            HStack(spacing: 6) {
                Text("起点").font(.caption).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                Picker("", selection: Binding(get: { connector.style.startArrow }, set: { model.setConnectorStartArrow($0) })) {
                    Text("无").tag(ArrowStyle.none)
                    Text("实心箭头").tag(ArrowStyle.filled)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            HStack(spacing: 6) {
                Text("终点").font(.caption).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                Picker("", selection: Binding(get: { connector.style.endArrow }, set: { model.setConnectorEndArrow($0) })) {
                    Text("无").tag(ArrowStyle.none)
                    Text("实心箭头").tag(ArrowStyle.filled)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            ColorPicker(
                "颜色",
                selection: Binding(
                    get: { connector.style.stroke.color.swiftUIColor },
                    set: { c in model.setConnectorColor(RGBAColor(c), mergeKey: "connColor") }
                )
            )
            .font(.footnote)

            HStack {
                Text("粗细").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { connector.style.stroke.width },
                        set: { v in model.setConnectorWidth(v, mergeKey: "connWidth") }
                    ),
                    in: 0.5...12
                )
                Text(String(format: "%.1f", connector.style.stroke.width))
                    .font(.caption.monospacedDigit())
                    .frame(width: 30, alignment: .trailing)
            }

            Picker(
                "虚线",
                selection: Binding(
                    get: { dashKind(connector.style.stroke.dash) },
                    set: { k in model.setConnectorDash(dashPattern(k)) }
                )
            ) {
                Text("实线").tag(0)
                Text("虚线").tag(1)
                Text("点线").tag(2)
            }
            .pickerStyle(.segmented)
            .font(.footnote)

            HStack {
                Text("拐角圆角").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { connector.style.stroke.cornerRadius },
                        set: { v in model.setConnectorCornerRadius(v, mergeKey: "connCorner") }
                    ),
                    in: 0...24
                )
                Text("\(Int(connector.style.stroke.cornerRadius))")
                    .font(.caption.monospacedDigit())
                    .frame(width: 24, alignment: .trailing)
            }
        }

        section("文字标签") {
            if let label = connector.label {
                TextField(
                    "标签文字",
                    text: Binding(
                        get: { model.document.connector(withID: connector.id)?.label?.text ?? label.text },
                        set: { v in model.setConnectorLabelText(v) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.footnote)

                Picker(
                    "位置",
                    selection: Binding(
                        get: { label.position },
                        set: { model.setConnectorLabelPosition($0) }
                    )
                ) {
                    Text("起点附近").tag(ConnectorLabelPosition.nearStart)
                    Text("正中").tag(ConnectorLabelPosition.middle)
                    Text("终点附近").tag(ConnectorLabelPosition.nearEnd)
                }
                .pickerStyle(.segmented)
                .font(.footnote)

                Button(role: .destructive) {
                    model.removeConnectorLabel()
                } label: {
                    Label("删除标签", systemImage: "tag.slash")
                }
                .font(.footnote)
            } else {
                Button {
                    model.addConnectorLabel()
                } label: {
                    Label("添加文字标签", systemImage: "tag")
                }
                .font(.footnote)
            }
        }

        if case .orthogonalManual(let waypoints) = connector.routing {
            section("折点") {
                if waypoints.isEmpty {
                    Text("双击连接线可添加折点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(waypoints.enumerated()), id: \.offset) { index, _ in
                    HStack {
                        Text("折点 \(index + 1)").font(.caption)
                        Spacer()
                        Button(role: .destructive) {
                            model.removeWaypoint(from: connector.id, at: index)
                        } label: {
                            Text("删除").font(.caption)
                        }
                    }
                }
                if !waypoints.isEmpty {
                    Text("拖动折点手柄可调整位置；双击连接线可新增折点；选中折点后按 ⌫ 可删除。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func bulkConnectorSections() -> some View {
        section("连接线（\(model.selectedConnectors.count) 条）") {
            Text("多条连接线：可在此批量设置箭头、颜色与粗细。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("起点：无") { model.setConnectorStartArrow(.none) }
                Button("起点：实心") { model.setConnectorStartArrow(.filled) }
            }
            .buttonStyle(.bordered)
            .font(.caption)
            HStack(spacing: 8) {
                Button("终点：无") { model.setConnectorEndArrow(.none) }
                Button("终点：实心") { model.setConnectorEndArrow(.filled) }
            }
            .buttonStyle(.bordered)
            .font(.caption)
        }
    }

    @ViewBuilder
    private func groupSection() -> some View {
        section("分组") {
            let count = model.selectedGroups.reduce(0) { $0 + $1.children.count }
            Text("已选择分组（直接子对象 \(count) 个）。双击分组可进入组内编辑。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(role: .destructive) {
                model.ungroupSelection()
            } label: {
                Label("解散分组", systemImage: "square.on.square")
            }
            .font(.footnote)
        }
    }

    // MARK: Helpers

    private func updateFrame(_ shape: ShapeObject, x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil) {
        var frame = shape.frame
        if let x { frame.origin.x = CGFloat(x) }
        if let y { frame.origin.y = CGFloat(y) }
        if let width { frame.size.width = CGFloat(max(4, width)) }
        if let height { frame.size.height = CGFloat(max(4, height)) }
        model.resizeShape(id: shape.id, to: frame, mergeKey: "frame-\(shape.id.uuidString)")
    }

    private func sideTitle(_ side: PortSide) -> String {
        switch side {
        case .top: return "上"
        case .right: return "右"
        case .bottom: return "下"
        case .left: return "左"
        }
    }

    private func dashKind(_ dash: [Double]) -> Int {
        if dash.isEmpty { return 0 }
        if dash.count == 2 && dash[0] <= 2.5 { return 2 }
        return 1
    }

    private func dashPattern(_ kind: Int) -> [Double] {
        switch kind {
        case 1: return [6, 4]
        case 2: return [1.5, 3]
        default: return []
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).bold()
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - NumberField

struct NumberField: View {
    let label: String
    let value: Double
    let onCommit: (Double) -> Void

    var body: some View {
        HStack(spacing: 4) {
            if !label.isEmpty {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 16, alignment: .leading)
            }
            TextField(
                "",
                value: Binding(
                    get: { value },
                    set: { newValue in
                        if abs(newValue - value) > 0.0001 { onCommit(newValue) }
                    }
                ),
                format: .number.precision(.fractionLength(0...1))
            )
            .textFieldStyle(.roundedBorder)
            .font(.footnote.monospacedDigit())
            .frame(width: 58)
        }
    }
}

// MARK: - J7 Palette + D19

struct PaletteSection: View {
    var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("样式预设").font(.subheadline).bold()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                ForEach(EditorModel.shapePresets) { preset in
                    Button {
                        model.applyShapePreset(preset)
                    } label: {
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(preset.fill.color?.swiftUIColor ?? Color.clear)
                                .frame(width: 16, height: 16)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
                            Text(preset.name)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 4)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                Button {
                    model.copyStyle()
                } label: {
                    Label("复制样式", systemImage: "paintbrush")
                }
                .font(.caption)
                Button {
                    model.pasteStyle()
                } label: {
                    Label("粘贴样式", systemImage: "paintbrush.pointed")
                }
                .font(.caption)
                .disabled(!model.canPasteStyle)
                Button {
                    model.beginEyedropper()
                } label: {
                    Label("吸管", systemImage: "eyedropper")
                }
                .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Text("调色板").font(.subheadline).bold()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(Array(EditorModel.paletteColors.enumerated()), id: \.offset) { _, color in
                    Button {
                        applyColor(color)
                    } label: {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(color.swiftUIColor)
                            .frame(height: 24)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !model.recentColors.isEmpty {
                Text("最近使用").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(Array(model.recentColors.enumerated()), id: \.offset) { _, color in
                        Button {
                            applyColor(color)
                        } label: {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(color.swiftUIColor)
                                .frame(width: 24, height: 24)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }

            ColorPicker(
                "自定义颜色",
                selection: Binding(
                    get: { currentColor.swiftUIColor },
                    set: { c in applyColor(RGBAColor(c)) }
                ),
                supportsOpacity: true
            )
            .font(.footnote)
        }
    }

    private var currentColor: RGBAColor {
        if let shape = model.selectedShapes.first, let color = shape.fill.color { return color }
        if let connector = model.selectedConnectors.first { return connector.style.stroke.color }
        return RGBAColor(red: 0.3, green: 0.4, blue: 0.88)
    }

    private func applyColor(_ color: RGBAColor) {
        if !model.editableShapeIDs.isEmpty {
            model.setFill(.solid(color))
        } else if !model.selectedConnectorIDs.isEmpty {
            model.setConnectorColor(color)
        } else {
            model.addRecentColor(color)
        }
    }
}
