import AOMCore
import AppKit
import SwiftUI
import Vision
import ImageIO
import UniformTypeIdentifiers

extension AnnotationEditorView {
    // MARK: - Inspector

    private var selectedKind: AnnotationKind? { document.objects.first { $0.id == selectedID }?.kind }
    var inspectedKind: AnnotationKind { selectedKind ?? tool }

    var toolOptions: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Text("Tool Options").font(AOMFont.headline).foregroundStyle(AOMColor.text)
            section("Thickness") {
                slider(value: $style.thickness, range: 1...20, label: "\(Int(style.thickness)) pt")
            }
                if inspectedKind == .arrow {
                    section("Arrow Style") {
                        AOMSegmented("", selection: $style.arrowStyle, ArrowStyle.allCases) { Text($0.displayName).tag($0) }
                        .labelsHidden()
                        .onChange(of: style.arrowStyle) { _, _ in applyStyleToSelection() }
                    }
                }

                if inspectedKind == .text || inspectedKind == .counter {
                    section("Text") {
                        slider(value: $style.fontSize, range: 10...96, label: "\(Int(style.fontSize)) pt")
                        AOMPopUp("Font", selection: Binding(get: { style.fontName ?? "" }, set: { style.fontName = $0.isEmpty ? nil : $0; applyStyleToSelection() })) {
                            Text("System").tag("")
                            ForEach(AOMFontFamilies.all, id: \.self) { Text($0).tag($0) }
                        }
                        Toggle("Bold", isOn: Binding(get: { style.resolvedFontWeight.isBold },
                                                     set: { style.fontWeight = nil; style.bold = $0; applyStyleToSelection() }))
                        Toggle("Italic", isOn: Binding(get: { style.italic ?? false }, set: { style.italic = $0; applyStyleToSelection() }))
                        Toggle("Outline", isOn: Binding(get: { style.textOutline ?? true }, set: { style.textOutline = $0; applyStyleToSelection() }))
                        if inspectedKind == .text {
                            Toggle("Shadow", isOn: Binding(get: { style.textShadow ?? false },
                                                           set: { style.textShadow = $0 ? true : nil; applyStyleToSelection() }))
                            textColorPicker("Text Color", keyPath: \.textColorHex, automatic: "Automatic")
                            textColorPicker("Background Color", keyPath: \.textBackgroundHex, automatic: "Main Color")
                                .disabled(style.resolvedTextBackground == .none)
                            textColorPicker("Outline Color", keyPath: \.textOutlineHex, automatic: "Dark (55 %)")
                                .disabled(!(style.textOutline ?? true))
                            Text("Outline Width").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            slider(value: Binding(get: { style.textOutlineWidth ?? 6 }, set: { style.textOutlineWidth = $0 }),
                                   range: 2...40, label: "\(Int(style.textOutlineWidth ?? 6)) %")
                                .disabled(!(style.textOutline ?? true))
                        }
                        if let id = selectedID, let object = document.objects.first(where: { $0.id == id }) {
                            TextField("Text", text: Binding(
                                get: { object.text },
                                set: { newValue in
                                    setText(newValue, of: object)
                                }), axis: .vertical)
                            .lineLimit(2...6)
                            .textFieldStyle(.roundedBorder)
                            .help("⌥↩ starts a new line")
                        }
                    }
                }

                if tool == .counter {
                    section("Next Step") {
                        Stepper(value: $counterValue, in: 1...9999) {
                            TextField("Starting number", value: $counterValue, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: counterValue) { _, value in counterValue = min(9999, max(1, value)) }
                        }
                        Button("Reset to 1") { counterValue = 1 }
                        ColorSwatchRow(selection: $style.color)
                            .onChange(of: style.color) { _, _ in applyStyleToSelection() }
                    }
                }
                if inspectedKind == .pixelate {
                    section("Pixel Size") {
                        AOMSegmented("Pixel block size", selection: $style.pixelBlockSize) {
                            ForEach([8, 16, 32], id: \.self) { Text("\($0) px").tag(CGFloat($0)) }
                        }
                            .onChange(of: style.pixelBlockSize) { _, _ in applyStyleToSelection() }
                    }
                }
                if inspectedKind == .blur {
                    section("Blur Radius") {
                        slider(value: $style.blurRadius, range: 1...64, label: "\(Int(style.blurRadius)) px")
                    }
                }

                if inspectedKind == .rectangle || inspectedKind == .filledRectangle {
                    section("Corner Radius") {
                        slider(value: $style.cornerRadius, range: 0...40, label: "\(Int(style.cornerRadius)) pt")
                    }
                }

                section("Opacity") {
                    slider(value: $style.opacity, range: 0.1...1, label: "\(Int(style.opacity * 100))%")
                }

        }
    }

    var layers: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if document.objects.isEmpty {
                    // 7.40: says what to do, not only that the list is empty.
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Label("No annotations yet", systemImage: "square.on.square.dashed")
                            .font(AOMFont.headline)
                        Text("Pick a tool and drag on the image.")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    .accessibilityElement(children: .combine)
                }
                if !document.objects.isEmpty {
                    section("Layers") {
                        // The one in front is at the top, as it lies on the picture.
                        AOMReorderStack(items: document.objects.reversed(), name: \.displayName, move: { from, to in
                            document.reorder(document.objects[document.objects.count - 1 - from].id, offset: from - to)
                        }) { object, _, handle in
                            HStack {
                                handle
                                Image(systemName: object.kind.iconName).frame(width: 16)
                                Text(object.displayName).lineLimit(1).font(AOMFont.caption)
                                Spacer()
                                Button { document.remove(object.id); if selectedID == object.id { selectedID = nil } }
                                    label: { Image(systemName: "trash").frame(width: 24, height: 24).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).help("Delete").accessibilityLabel("Delete \(object.displayName)")
                            }
                            .padding(.vertical, 2)
                            .padding(.horizontal, 4)
                            // 7.8 (Codex UI-01): the selected layer is one rounded
                            // shape, not a square fill against the list's edge.
                            .background(selectedID == object.id ? AOMFill.accent(.chosen) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                            .aomTapTarget(cornerRadius: AOMRadius.control, isSelected: selectedID == object.id) {
                                selectTool(.move); selectedID = object.id; style = object.style
                            }
                            .aomActionMenu(ring: AOMRadius.control) { handle.actions(remove: "Delete") { document.remove(object.id); if selectedID == object.id { selectedID = nil } } }
                        }
                    }
                }
            }
        }.scrollIndicators(.aomQuiet).frame(maxHeight: 360)
    }

    func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AOMFont.caption).fontWeight(.semibold).foregroundStyle(.aomGuide)
            content()
        }
    }

    /// A labelled slider bound to a `CGFloat` value.
    func slider(value: Binding<CGFloat>, range: ClosedRange<CGFloat>, label: String) -> some View {
        HStack {
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = CGFloat($0); applyStyleToSelection() }),
                   in: Double(range.lowerBound)...Double(range.upperBound), onEditingChanged: slide)
            Text(label).font(AOMFont.caption).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }

    /// The same slider for a `Double` value, which opacity uses.
    func slider(value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        HStack {
            Slider(value: Binding(get: { value.wrappedValue },
                                  set: { value.wrappedValue = $0; applyStyleToSelection() }),
                   in: range, onEditingChanged: slide)
            Text(label).font(AOMFont.caption).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }

    /// Pushes the current style onto the selected object, so changing a colour
    /// after drawing updates what is already there. `step`: the change it is a
    /// part of. 9.3.1: the colour wheel and the opacity in the colour picker
    /// were as many steps of Undo as they had values, which was all of them.
    func applyStyleToSelection(joining step: String? = nil) {
        guard let id = selectedID, var object = document.objects.first(where: { $0.id == id }) else { return }
        guard object.style != style else { return }
        document.beginChange(joining: sliding ? "slider" : step)
        let was = object.style.counterStyle ?? .numbers, now = style.counterStyle ?? .numbers
        object.style = style
        if object.kind == .counter, was != now, let value = was.value(of: object.text) {
            object.text = now.format(value)
        }
        document.update(fittedText(object))
    }

    /// A slider was taken or let go: what it does in between is one step.
    func slide(_ held: Bool) {
        sliding = held
        document.endJoining()
    }

    /// The letters typed into one object are one step, until the field is
    /// left or something else is changed.
    func setText(_ text: String, of object: AnnotationObject) {
        guard text != object.text else { return }
        document.beginChange(joining: "text \(object.id)")
        var updated = object
        updated.text = text
        document.update(fittedText(updated))
        changedByKey([object.id])
    }

    // MARK: - 3.3.3 text styles, eraser, image layers

    /// A text object grown (or shrunk) to show every line, its box padding and
    /// a bubble tail at its current width. Other kinds pass through.
    func fittedText(_ object: AnnotationObject) -> AnnotationObject {
        guard object.kind == .text else { return object }
        var fitted = object
        fitted.rect.size.height = AnnotationTextRenderer.fittedHeight(text: object.text, style: object.style,
                                                                      width: object.rect.width)
        return fitted
    }

    /// The CleanShot-like text presets, with the current one checked.
    var textStylePresetMenu: some View {
        let current = AnnotationTextStylePreset.matching(style)
        return Menu {
            ForEach(AnnotationTextStylePreset.allCases) { preset in
                Button {
                    style = preset.applied(to: style)
                    applyStyleToSelection()
                } label: {
                    if preset == current {
                        Label(preset.displayName, systemImage: "checkmark")
                    } else {
                        Text(preset.displayName)
                    }
                }
                .help(preset.help)
            }
        } label: {
            Text(current?.displayName ?? "Custom Style").frame(minWidth: 70)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Apply a text style preset")
        .accessibilityLabel("Text style")
    }

    /// A palette colour (or the automatic choice) for one of the text-style colours.
    private func textColorPicker(_ title: String, keyPath: WritableKeyPath<AnnotationStyle, String?>,
                                 automatic: String) -> some View {
        let current = style[keyPath: keyPath] ?? ""
        let palette = AnnotationColor.palette.map { ($0.displayName, AnnotationColorLibrary.hex(of: $0.nsColor)) }
        return AOMPopUp(title, selection: Binding(
            get: { current },
            set: { style[keyPath: keyPath] = $0.isEmpty ? nil : $0; applyStyleToSelection() })) {
            Text(automatic).tag("")
            ForEach(palette, id: \.1) { name, hex in Text(name).tag(hex) }
            if !current.isEmpty, !palette.contains(where: { $0.1 == current }) {
                Text("Custom #\(String(current.prefix(6)))").tag(current)
            }
        }
    }

    /// One eraser step from the last pointer position to `point` (canvas
    /// points). The first change of a drag takes the undo snapshot.
    func eraseStep(to point: CGPoint) {
        let from = eraserLast ?? point
        eraserLast = point
        let erased: Int
        switch eraserMode {
        case .object:
            erased = document.eraseObjects(from: from, to: point, radius: eraserSize, registersUndo: !eraserChanged)
        case .stroke:
            erased = document.eraseStrokes(from: from, to: point, radius: eraserSize, registersUndo: !eraserChanged)
        }
        if erased > 0 {
            eraserChanged = true
            eraserCount += erased
            if let id = selectedID, !document.objects.contains(where: { $0.id == id }) { selectedID = nil }
        }
    }

    func finishEraserStroke() {
        if eraserCount > 0 {
            let noun = eraserMode == .object ? (eraserCount == 1 ? "object" : "objects")
                                             : (eraserCount == 1 ? "stroke" : "strokes")
            status = "Erased \(eraserCount) \(noun). ⌘Z restores."
        }
        eraserLast = nil
        eraserChanged = false
        eraserCount = 0
    }

    /// Sets an image layer's rotation (one undo step per change or drag).
    func setRotation(of id: UUID, radians: CGFloat) {
        guard var object = document.objects.first(where: { $0.id == id }) else { return }
        let value = AnnotationTransformGeometry.normalized(radians)
        guard value != object.resolvedRotation else { return }
        document.beginChange(joining: sliding ? "slider" : nil)
        object.rotation = value == 0 ? nil : value
        document.update(object)
    }

    func arrangeSelection(_ arrangement: AnnotationArrangement) {
        guard selectedID != nil else { return }
        if document.arrange(selectedIDs, arrangement) {
            status = "\(arrangement.title)."
        }
    }

    /// Adds `image` as a free layer (centred, or at `center` in canvas points)
    /// and selects it with the Move tool.
    func insertImageLayer(_ image: CGImage, imageScale: CGFloat, center: CGPoint? = nil) {
        // The layer carries its own PNG, which takes a while for a large one.
        Task { @MainActor in
            let payload = await Task.detached(priority: .userInitiated) { AnnotationImagePayload(image: image) }.value
            guard let payload, let id = document.insertImageLayer(payload, imageScale: imageScale, scale: scale, center: center,
                                                                  style: style) else {
                status = "Couldn't add that image (too large?)."
                return
            }
            select([id])
            status = "Image layer added. Drag to move, corners resize (⇧ keeps the ratio), the round handle rotates."
        }
    }

    func insertImageLayerFromFile() {
        let panel = AOMFilePicker.open(folders: false, multiple: false, types: [.image],
                                       message: "Choose an image to add as a layer you can move, resize and rotate.", prompt: "Insert")
        AOMOverlayActivation.begin(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                guard let entry = await AnnotationEditorController.reading(imageAt: url) else {
                    status = "Couldn't add that image."
                    return
                }
                insertImageLayer(entry.image, imageScale: entry.scale)
            }
        }
    }

    /// The clipboard's image (or image file) as a layer.
    @discardableResult
    func pasteImageLayer() -> Bool {
        guard let entry = AnnotationEditorController.entryFromPasteboard(.general) else {
            status = "No image on the clipboard."
            return false
        }
        insertImageLayer(entry.image, imageScale: entry.scale)
        return true
    }

    /// Selection outline, resize handles and a rotation handle that follow an
    /// image layer's rotation.
    func imageLayerHandles(for object: AnnotationObject, fit: CGFloat) -> some View {
        let rect = object.rect.scaled(by: fit)
        let rotation = object.resolvedRotation
        let corners = AnnotationTransformGeometry.corners(of: rect, rotation: rotation)
        let anchors: [CGPoint] = [CGPoint(x: -1, y: -1), CGPoint(x: 0, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: 1, y: 0),
                                  CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 1), CGPoint(x: -1, y: 0)]
        let top = AnnotationTransformGeometry.point(at: CGPoint(x: 0, y: -1), of: rect, rotation: rotation)
        let knob = CGPoint(x: top.x + sin(rotation) * 24, y: top.y - cos(rotation) * 24)
        return ZStack {
            Path { path in
                path.addLines(corners)
                path.closeSubpath()
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .allowsHitTesting(false)
            Path { path in
                path.move(to: top)
                path.addLine(to: knob)
            }
            .stroke(Color.accentColor, lineWidth: 1)
            .allowsHitTesting(false)
            ForEach(anchors.indices, id: \.self) { index in
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
                    .frame(width: 9, height: 9)
                    .position(AnnotationTransformGeometry.point(at: anchors[index], of: rect, rotation: rotation))
                    .highPriorityGesture(imageResizeGesture(anchor: anchors[index], object: object, fit: fit))
                    .help("Resize (⇧ keeps the aspect ratio)")
            }
            Circle()
                .fill(Color.accentColor)
                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                .frame(width: 12, height: 12)
                .position(knob)
                .highPriorityGesture(imageRotateGesture(object: object, fit: fit))
                .help("Rotate (⇧ snaps to 15°)")
                .accessibilityLabel("Rotate image layer")
        }
    }

    private func imageResizeGesture(anchor: CGPoint, object: AnnotationObject, fit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("annotationCanvas"))
            .onChanged { value in
                if resizeOriginal == nil { resizeOriginal = object; document.beginChange() }
                guard let original = resizeOriginal else { return }
                var updated = original
                updated.rect = AnnotationTransformGeometry.resize(
                    original.rect, rotation: original.resolvedRotation, anchor: anchor,
                    to: value.location.scaled(by: 1 / fit), keepAspect: NSEvent.modifierFlags.contains(.shift))
                document.update(updated)
            }
            .onEnded { _ in resizeOriginal = nil }
    }

    private func imageRotateGesture(object: AnnotationObject, fit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("annotationCanvas"))
            .onChanged { value in
                if resizeOriginal == nil { resizeOriginal = object; document.beginChange() }
                guard let original = resizeOriginal else { return }
                var updated = original
                let angle = AnnotationTransformGeometry.rotation(
                    center: CGPoint(x: original.rect.midX, y: original.rect.midY),
                    pointer: value.location.scaled(by: 1 / fit), snap: NSEvent.modifierFlags.contains(.shift))
                updated.rotation = angle == 0 ? nil : angle
                document.update(updated)
            }
            .onEnded { _ in resizeOriginal = nil }
    }
}

extension CounterStyle {
    /// The number that `text` is in this style. 9.3.1: only figures were read,
    /// so a counter once made a letter or a Roman numeral stayed one, whatever
    /// style was chosen for it.
    func value(of text: String) -> Int? {
        if self == .numbers { return Int(text) }
        return (1...3999).first { format($0) == text }
    }
}
