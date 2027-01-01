import AOMCore
import AppKit
import SwiftUI
import Vision
import ImageIO
import UniformTypeIdentifiers

extension AnnotationEditorView {
    // MARK: - Toolbar

    /// CleanShot layout: crop / background / add image on the left, the
    /// segmented tool group in the middle, output actions on the right
    /// (Drag, Pin, Copy ⇧⌘C, Save ⌘S ▾ Save As ⇧⌘S, Done).
    var toolbar: some View {
        HStack(spacing: AOMSpace.x2) {
            Color.clear.frame(width: AOMFeatureSize.trafficLightsInset, height: AOMFeatureSize.barControlHeight)
            capsuleButton(AnnotationToolbarItem.crop.symbol, help: AnnotationToolbarItem.crop.help,
                          active: cropMode) { selectToolbarItem(.crop) }
            capsuleButton(AnnotationToolbarItem.background.symbol, help: AnnotationToolbarItem.background.help,
                          active: backgroundPanelOpen) { selectToolbarItem(.background) }
            capsuleButton("photo.badge.plus", help: "Add Screenshot From File… (⌘I)") { addScreenshot() }
                .keyboardShortcut("i", modifiers: .command)
            capsuleButton(AnnotationToolbarItem.imageLayer.symbol,
                          help: "Insert Image Layer… (⌥⌘I): move, resize and rotate it freely") {
                selectToolbarItem(.imageLayer)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            // Undo and Redo in view (they were only in the … menu); the keys
            // stay on the menu items.
            capsuleButton("arrow.uturn.backward", help: "Undo (⌘Z)") {
                document.undo(); restoreSelectionAfterHistoryChange()
            }
            .disabled(!document.canUndo)
            capsuleButton("arrow.uturn.forward", help: "Redo (⇧⌘Z)") {
                document.redo(); restoreSelectionAfterHistoryChange()
            }
            .disabled(!document.canRedo)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(AnnotationToolbarItem.segments) { item in
                        if item == .marker {
                            AOMDivider(axis: .vertical).frame(height: AOMIcon.row)
                                .padding(.horizontal, AOMSpace.x1)
                        }
                        toolButton(item)
                    }
                }
                .padding(AOMSpace.x0_5)
                .background(AOMColor.track, in: Capsule())
                .padding(.vertical, AOMSpace.x0_5)
                .background(NativeScrollChrome(.hidden))
            }.scrollIndicators(.never)
            // When the window is too narrow for every tool, the strip fades at
            // its ends so the hidden tools read as "scroll for more".
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.96),
                                       .init(color: .black.opacity(0.25), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .frame(maxWidth: .infinity)
            moreMenu
            outputActions
        }
        .padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowDetail)
        .background(.bar)
    }

    private var outputActions: some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            Image(systemName: "hand.draw")
                .font(AOMFont.body.weight(.semibold))
                .frame(width: AOMFeatureSize.barButtonWidth, height: AOMFeatureSize.barControlHeight)
                .background(AOMColor.track, in: Capsule())
                .contentShape(Capsule())
                .onDrag { dragProvider() }
                .help("Drag the edited image to another app")
                .accessibilityLabel("Drag image to another app")
            capsuleButton("pin.fill", help: "Pin to the Screen") { pin() }
            capsuleButton("doc.on.doc", help: "Copy to Clipboard (⇧⌘C)") { copyToClipboard() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            HStack(spacing: 0) {
                Button { saveToExportLocation() } label: {
                Text("Save").font(AOMFont.body.weight(.medium))
                        .padding(.leading, AOMSpace.x3).padding(.trailing, AOMSpace.x1 + AOMSpace.x0_5)
                        .frame(height: AOMFeatureSize.barControlHeight)
                }
                .buttonStyle(AnnotationBarPressStyle())
                .keyboardShortcut("s", modifiers: .command)
                .disabled(exportInFlight)
                .help(exportInFlight ? "Saving…" : "Save to the export location (⌘S)")
                Menu {
                    Button("Save") { saveToExportLocation() }
                    Button("Save As…") { saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    Menu("Export As") {
                        ForEach(CaptureFormat.allCases) { format in
                            Button(format.displayName) { saveAs(format: format) }
                        }
                    }
                    Divider()
                    Button("Print…") { printImage() }.keyboardShortcut("p", modifiers: .command)
                    Divider()
                    Button("Save Project") { saveProject(saveAs: false) }.keyboardShortcut("s", modifiers: [.command, .option])
                    Button("Save Project As…") { saveProject(saveAs: true) }
                } label: {
                    Image(systemName: "chevron.down").font(AOMFont.badge.weight(.bold))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .padding(.trailing, AOMSpace.x2).frame(height: AOMFeatureSize.barControlHeight)
                .disabled(exportInFlight)
                .help("Save options")
                .accessibilityLabel("Save options")
            }
            .background(AOMColor.track, in: Capsule())
            if historyEdit != nil {
                Button("Update History") { applyToHistory(closeWhenDone: false) }
                    .buttonStyle(AOMSoftButtonStyle()).controlSize(.large).fixedSize()
                    .disabled(exportInFlight)
                    .help("Update this image in Clipboard History")
            }
            Button { done() } label: {
                Text("Done").font(AOMFont.headline)
                    .foregroundStyle(AOMColor.onAccent(AOMColor.accent))
                    .padding(.horizontal, AOMSpace.x4).frame(height: AOMFeatureSize.barControlHeight)
                    .background(AOMColor.accent, in: Capsule())
            }
            .buttonStyle(AnnotationBarPressStyle()).fixedSize()
            .disabled(exportInFlight)
            .help(historyEdit != nil ? "Update clipboard history and close" : "Save changes and close")
            .accessibilityLabel("Done")
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Undo") { document.undo(); restoreSelectionAfterHistoryChange() }.disabled(!document.canUndo).keyboardShortcut("z", modifiers: .command)
            Button("Redo") { document.redo(); restoreSelectionAfterHistoryChange() }.disabled(!document.canRedo).keyboardShortcut("z", modifiers: [.command, .shift])
            Divider()
            Button("Open Image or Project…") { AnnotationEditorController.shared.chooseImageOrProject() }.keyboardShortcut("o", modifiers: .command)
            Menu("Style Presets") {
                Button("Save Current Style…") { saveStylePreset() }
                ForEach(presets) { preset in
                    Button(preset.name) { style = preset.style; applyStyleToSelection() }
                }
                if !presets.isEmpty {
                    Menu("Remove Preset") {
                        ForEach(presets) { preset in
                            Button(preset.name) { changePresets { $0.removeAll { $0.id == preset.id } } }
                        }
                    }
                }
            }
            Divider()
            Button("Resize Image…") { showingResize = true }
            Menu("Rotate / Flip") {
                Button("Rotate 90° Clockwise") { transformImage(.rotateClockwise) }
                Button("Rotate 90° Counterclockwise") { transformImage(.rotateCounterclockwise) }
                Divider()
                Button("Flip Horizontally") { transformImage(.flipHorizontal) }
                Button("Flip Vertically") { transformImage(.flipVertical) }
            }
            Button("Remove Background") { removeBackground() }
                .help("Make everything except the subject transparent (Undo restores it)")
            Button("Smart Highlight Text…") { showingSmartHighlight = true }
            // 8.13 (spec E31): covers what looks private before the capture is shared.
            Button("Hide Private Info") { hidePrivateInfo() }
                .disabled(smartHighlightBusy)
                .help("Covers emails, phone and card numbers and keys with Secure Blur")
            // 9.6: the faces, each under a cover of its own.
            Button("Cover Faces") { coverFaces() }
                .disabled(smartHighlightBusy)
                .help("Finds faces on this Mac and puts a solid cover on each, to move, delete or add to")
            Divider()
            Button("Layers…") { layersPopover = true }
            Button("Insert Image Layer From File…") { insertImageLayerFromFile() }
            Button("Paste Image as Layer") { pasteImageLayer() }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Menu("Arrange") {
                Button(AnnotationArrangement.bringToFront.title) { arrangeSelection(.bringToFront) }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Button(AnnotationArrangement.bringForward.title) { arrangeSelection(.bringForward) }
                    .keyboardShortcut("]", modifiers: .command)
                Button(AnnotationArrangement.sendBackward.title) { arrangeSelection(.sendBackward) }
                    .keyboardShortcut("[", modifiers: .command)
                Button(AnnotationArrangement.sendToBack.title) { arrangeSelection(.sendToBack) }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
            }
            .disabled(selectedID == nil)
            // ⌘C / ⌘V / ⌘D / ⌘A are handled by the editor key monitor rather than
            // menu key equivalents, so they never steal copy/paste from a text field.
            Button("Copy Object (⌘C)") { copyObjects() }.disabled(selectedID == nil)
            Button("Paste Object (⌘V)") { pasteObjects() }
            Button("Duplicate Object (⌘D)") { duplicateObjects() }.disabled(selectedID == nil)
            Button("Select All Objects (⌘A)") { selectAllObjects() }.disabled(document.objects.isEmpty)
            Button("Delete Selected") { deleteSelection() }.disabled(selectedID == nil).keyboardShortcut(.delete, modifiers: [])
            Button("Flatten Redactions into Image…") { flattenRedactions() }
                .disabled(!document.objects.contains { $0.kind.isRedaction })
                .help("Burn redactions into the pixels, even in saved projects")
            Divider()
            Button("Zoom In") { zoomIn() }.keyboardShortcut("=", modifiers: .command)
            Button("Zoom Out") { zoomOut() }.keyboardShortcut("-", modifiers: .command)
            Button("Fit to Window") { zoom = nil }.keyboardShortcut("0", modifiers: .command)
            Button("Actual Size") { zoom = 1 }.keyboardShortcut("1", modifiers: .command)
        } label: { Image(systemName: "ellipsis").frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea).contentShape(Rectangle()) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("More Options").accessibilityLabel("More Options")
        .aomPopover(isPresented: $layersPopover) { layers.padding(AOMSpace.x4).frame(width: AOMSize.drawerWidth.lowerBound) }
    }

    // MARK: - Properties bar

    /// Contextual properties for the active tool (or the selected object).
    var propertiesBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: AOMSpace.x3) {
                palette
                propertyDivider
                toolProperties
                propertyDivider
                propertySlider("Opacity", value: Binding(get: { CGFloat(style.opacity) }, set: { style.opacity = Double($0) }),
                               range: 0.1...1, width: AOMFeatureSize.sliderShort, label: "\(Int(style.opacity * 100))%")
                Button { optionsPopover.toggle() } label: {
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea - AOMSpace.x1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("More Tool Options").accessibilityLabel("More Tool Options")
                .aomPopover(isPresented: $optionsPopover) {
                    toolOptions.padding(AOMSpace.x4).frame(width: AOMFeatureSize.toolPopoverWidth)
                }
                // 9.3.1: while it is on, with every tool: with the pen put away
                // nothing on the canvas answered, and nothing said why.
                if canvasLocked || inspectedKind == .draw || inspectedKind == .drawHighlight {
                    Toggle(isOn: $canvasLocked) {
                        Image(systemName: canvasLocked ? "lock.fill" : "lock.open")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .toggleStyle(.button).help(canvasLocked ? "Unlock Canvas" : "Lock Canvas").accessibilityLabel("Lock Canvas")
                }
            }
            .font(AOMFont.body)
            .controlSize(.small)
            .padding(.horizontal, AOMSpace.x4)
            .frame(height: AOMSize.rowStandard)
            .background(NativeScrollChrome(.hidden))
        }.scrollIndicators(.never)
        .background(.bar)
    }

    private var propertyDivider: some View {
        AOMDivider(axis: .vertical).frame(height: AOMIcon.row)
    }

    var palette: some View {
        HStack(spacing: AOMSpace.x1) {
            ForEach(AnnotationColor.palette) { color in
                Button {
                    style.color = color
                    style.customColorHex = nil
                    applyStyleToSelection()
                } label: {
                    Circle().fill(Color(nsColor: color.nsColor))
                        .overlay(Circle().strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                        .frame(width: AOMFeatureSize.swatchSmall, height: AOMFeatureSize.swatchSmall)
                        .padding(AOMSpace.x0_5)
                        .overlay(Circle().strokeBorder(AOMColor.accent,
                                                       lineWidth: style.customColorHex == nil && style.color == color ? AOMFeatureSize.swatchRing : 0))
                }
                .buttonStyle(.plain)
                .help(color.displayName)
                .accessibilityLabel(color.displayName)
                .accessibilityAddTraits(.aomSelected(style.customColorHex == nil && style.color == color))
            }
            Button { colorPopover.toggle() } label: {
                ZStack {
                    // The colour wheel names the picker, so it shows the hues themselves.
                    Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                                  center: .center))
                        .frame(width: AOMFeatureSize.swatchSmall + AOMSpace.x0_5, height: AOMFeatureSize.swatchSmall + AOMSpace.x0_5)
                    Circle().fill(Color(nsColor: style.resolvedColor))
                        .frame(width: AOMFeatureSize.swatchSmall / 2 + 1, height: AOMFeatureSize.swatchSmall / 2 + 1)
                        .overlay(Circle().strokeBorder(AOMFeatureColor.onMedia, lineWidth: 1))
                }
                .padding(1)
                .overlay(Circle().strokeBorder(AOMColor.accent, lineWidth: style.customColorHex != nil ? AOMFeatureSize.swatchRing : 0))
            }
            .buttonStyle(.plain)
            .help("More colors, My Colors, hex/RGB and eyedropper")
            .accessibilityLabel("Color picker")
            .aomPopover(isPresented: $colorPopover, arrowEdge: .bottom) {
                AnnotationColorPickerView(color: style.resolvedColor, opacity: style.opacity,
                                          apply: { color, alpha in
                                              style.customColorHex = String(AnnotationColorLibrary.hex(of: color).prefix(6))
                                              style.opacity = max(0.05, alpha)
                                              applyStyleToSelection(joining: "color")
                                              if selectedID != nil { changedByKey(selectedIDs) }
                                          },
                                          applyPalette: { named in
                                              style.color = named
                                              style.customColorHex = nil
                                              applyStyleToSelection()
                                          },
                                          held: slide)
            }
            .onChange(of: colorPopover) { _, _ in document.endJoining() }
        }
    }

    // 7.38: the longer tools' controls are properties of their own; as one
    // switch this took 0.26 s to type-check.
    @ViewBuilder private var toolProperties: some View {
        let kind = inspectedKind
        switch kind {
        case .rectangle, .ellipse, .line, .arrow, .draw, .drawHighlight, .highlighter, .spotlight:
            shapeToolProperties
        case .filledRectangle:
            propertySlider("Corners", value: $style.cornerRadius, range: 0...40, width: AOMFeatureSize.sliderShort,
                           label: "\(Int(style.cornerRadius)) pt")
        case .text:
            textToolProperties
        case .eraser:
            eraserToolProperties
        case .image:
            imageToolProperties
        case .counter:
            counterToolProperties
        // 9.3.1: Secure Blur too. Choosing it emptied the bar: no block size, and
        // no way back to the other styles but another tool.
        case .pixelate, .blur, .secureBlur, .redact:
            redactionToolProperties
        case .move:
            Text(selectedID == nil ? "Select an object to edit it · Arrow keys nudge (⇧ 10 px)"
                                   : "Arrow keys nudge (⇧ 10 px) · ⌫ deletes")
                .foregroundStyle(AOMColor.textGuide)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var shapeToolProperties: some View {
        let kind = inspectedKind
        if kind != .spotlight && kind != .highlighter {
            propertySlider("Thickness", value: $style.thickness, range: 1...20, width: AOMFeatureSize.sliderStandard,
                           label: "\(Int(style.thickness)) pt")
        }
        if kind == .arrow {
            AOMPopUp("Arrow style", selection: $style.arrowStyle, fills: true, ArrowStyle.allCases) { Text($0.displayName).tag($0) }
            .labelsHidden().frame(width: AOMFeatureSize.barPicker)
            .help("Arrow style")
            .onChange(of: style.arrowStyle) { _, _ in applyStyleToSelection() }
        }
        if kind == .rectangle {
            propertySlider("Corners", value: $style.cornerRadius, range: 0...40, width: AOMFeatureSize.sliderShort,
                           label: "\(Int(style.cornerRadius)) pt")
        }
        if kind == .spotlight {
            AOMSegmented("Shape", selection: Binding(
                get: { style.spotlightShape ?? .rectangle },
                set: { style.spotlightShape = $0; applyStyleToSelection() }
            )) {
                Label("Rectangle", systemImage: "rectangle").tag(SpotlightShape.rectangle)
                Label("Ellipse", systemImage: "circle").tag(SpotlightShape.ellipse)
            }
            .labelStyle(.titleOnly).labelsHidden().fixedSize()
            .help("Spotlight shape")

            propertySlider("Dim Opacity", value: Binding(
                get: { CGFloat(style.spotlightOpacity ?? 0.55) },
                set: { style.spotlightOpacity = Double($0); applyStyleToSelection() }
            ), range: 0.2...0.95, width: AOMFeatureSize.sliderStandard, label: "\(Int((style.spotlightOpacity ?? 0.55) * 100))%")
        } else if kind == .highlighter {
            Text("Rectangular marker").foregroundStyle(AOMColor.textGuide)
        }
    }

    @ViewBuilder
    private var textToolProperties: some View {
        // The Text tool keeps its most-used controls in the bar (one-click
        // styles, size, the text itself); weight, emphasis, alignment and
        // effects live in the Format popover, grouped.
        textStylePresetMenu
        propertySlider("Font size", value: $style.fontSize, range: 10...96, width: AOMFeatureSize.sliderStandard,
                       label: "\(Int(style.fontSize)) pt")
        Button { textFormatPopover.toggle() } label: {
            Label("Format", systemImage: "textformat")
        }
        .help("Weight, bold, italic, alignment, background, outline and shadow")
        .accessibilityLabel("Text format")
        .aomPopover(isPresented: $textFormatPopover, arrowEdge: .bottom) { textFormatOptions }
        if let id = selectedID, let object = document.objects.first(where: { $0.id == id }), object.kind == .text {
            // Vertical axis, so ⌥↩ adds a line (the box grows to fit).
            TextField("Text", text: Binding(
                get: { object.text },
                set: { newValue in
                    setText(newValue, of: object)
                }), axis: .vertical)
            .lineLimit(1)
            .textFieldStyle(.roundedBorder)
            .focused($textFieldFocused)
            .onChange(of: textFieldFocused) { _, _ in document.endJoining() }
            .frame(width: 200)
            .help("Text (⌥↩ starts a new line; More Tool Options shows every line)")
            .accessibilityLabel("Text content")
        }
    }

    @ViewBuilder
    private var eraserToolProperties: some View {
        AOMSegmented("Eraser mode", selection: Binding(
            get: { eraserMode },
            set: { eraserMode = $0; AnnotationSettings.setEraserMode($0) })) {
            ForEach(AnnotationEraserMode.allCases) { Text($0.title).tag($0).help($0.help) }
        }
        .labelsHidden().fixedSize()
        .help(eraserMode.help).accessibilityLabel("Eraser mode")
        propertySlider("Size", value: Binding(get: { eraserSize },
                                              set: { eraserSize = $0; AnnotationSettings.setEraserSize($0) }),
                       range: AnnotationEraser.radiusRange, width: AOMFeatureSize.sliderStandard, label: "\(Int(eraserSize * 2)) pt")
        Text("\(eraserMode.help) · ⌘Z restores").foregroundStyle(AOMColor.textGuide)
    }

    @ViewBuilder
    private var imageToolProperties: some View {
        if let id = selectedID, let object = document.objects.first(where: { $0.id == id }), object.kind == .image {
            propertySlider("Rotation", value: Binding(
                get: { object.resolvedRotation * 180 / .pi },
                set: { setRotation(of: id, radians: $0 * .pi / 180) }),
                           range: -180...180, width: AOMFeatureSize.sliderWide, label: "\(Int((object.resolvedRotation * 180 / .pi).rounded()))°")
            Button("Upright") { setRotation(of: id, radians: 0) }
                .disabled(object.resolvedRotation == 0).help("Reset the rotation")
            Button { arrangeSelection(.bringToFront) } label: {
                Image(systemName: "square.3.layers.3d.top.filled")
            }
            .buttonStyle(.plain).help("Bring to Front (⇧⌘])").accessibilityLabel("Bring to Front")
            Button { arrangeSelection(.sendToBack) } label: {
                Image(systemName: "square.3.layers.3d.bottom.filled")
            }
            .buttonStyle(.plain).help("Send to Back (⇧⌘[)").accessibilityLabel("Send to Back")
            Text("Corners resize (⇧ keeps the ratio) · the round handle rotates (⇧ snaps to 15°)")
                .foregroundStyle(AOMColor.textGuide)
        }
    }

    @ViewBuilder
    private var counterToolProperties: some View {
        AOMPopUp("Counter Style", selection: Binding(
            get: { style.counterStyle ?? .numbers },
            set: { style.counterStyle = $0; applyStyleToSelection() }
        ), fills: true) {
            ForEach(CounterStyle.allCases) { Text($0.displayName).tag($0) }
        }
        .labelsHidden().frame(width: AOMFeatureSize.barPicker)
        .help("Counter sequence style")

        Text("Next").foregroundStyle(AOMColor.textGuide)
        Stepper(value: $counterValue, in: 1...9999) {
            Text((style.counterStyle ?? .numbers).format(counterValue)).monospacedDigit().frame(minWidth: AOMIcon.hitArea)
        }
        .help("Starting number")
        Button("Reset") { counterValue = 1 }.help("Restart numbering at 1")
    }

    @ViewBuilder
    private var redactionToolProperties: some View {
        let kind = inspectedKind
        AOMSegmented("Redaction style", selection: Binding(
            get: { AnnotationRedactionStyle(kind: kind) ?? .pixelate },
            set: { selectRedaction($0) })) {
            ForEach(AnnotationRedactionStyle.allCases) { redaction in
                Label(redaction.title, systemImage: redaction.symbol).labelStyle(.titleAndIcon)
                    .help(redaction.help).tag(redaction)
            }
        }
        .labelsHidden().fixedSize()
        .help((AnnotationRedactionStyle(kind: kind) ?? .pixelate).help)
        .accessibilityLabel("Redaction style")
        if kind.isSecureRedaction {
            Image(systemName: "checkmark.shield").foregroundStyle(AOMColor.successText)
                .help("Exported pixels in this area are fully replaced")
                .accessibilityLabel("Irreversible redaction")
        }
        if kind == .secureBlur {
            AOMPopUp("Block size", selection: $style.pixelBlockSize, fills: true, blockSizes([16, 24, 32, 48]), id: \.self) { Text("\($0) px").tag(CGFloat($0)) }
            .labelsHidden().frame(width: AOMFeatureSize.barPickerNarrow).help("Secure blur block size (larger hides more)")
            .onChange(of: style.pixelBlockSize) { _, _ in applyStyleToSelection() }
        }
        if kind == .pixelate {
            AOMPopUp("Pixel size", selection: $style.pixelBlockSize, fills: true, blockSizes([8, 16, 32]), id: \.self) { Text("\($0) px").tag(CGFloat($0)) }
            .labelsHidden().frame(width: AOMFeatureSize.barPickerNarrow).help("Pixel block size")
            .onChange(of: style.pixelBlockSize) { _, _ in applyStyleToSelection() }
        } else if kind == .blur {
            propertySlider("Intensity", value: $style.blurRadius, range: 1...64, width: AOMFeatureSize.barPickerNarrow,
                           label: "\(Int(style.blurRadius)) px")
        }
    }

    /// With the size it has now: Pixelate's smallest isn't one of Secure Blur's,
    /// and the menu was empty then.
    private func blockSizes(_ sizes: [Int]) -> [Int] {
        let current = Int(style.pixelBlockSize.rounded())
        return sizes.contains(current) ? sizes : (sizes + [current]).sorted()
    }

    /// The Text tool's Format popover, grouped the way a text inspector is:
    /// the font, the paragraph, then what is drawn behind and around the text.
    /// Every control applies at once to the selected text and to new text.
    private var textFormatOptions: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            AOMCardGroup("Font") {
                AOMSettingRow("Weight", showsDivider: false) {
                    AOMPopUp("Weight", selection: Binding(
                        get: { style.resolvedFontWeight },
                        set: { style.fontWeight = $0; style.bold = $0.isBold; applyStyleToSelection() })) {
                        ForEach(AnnotationFontWeight.allCases) { Text($0.displayName).tag($0) }
                    }
                    .help("Font weight")
                }
                AOMSettingRow("Bold") {
                    Toggle("Bold", isOn: Binding(get: { style.resolvedFontWeight.isBold },
                                                 set: { style.fontWeight = nil; style.bold = $0; applyStyleToSelection() }))
                        .help("Bold")
                        .accessibilityLabel("Bold")
                }
                AOMSettingRow("Italic") {
                    Toggle("Italic", isOn: Binding(get: { style.italic ?? false }, set: { style.italic = $0; applyStyleToSelection() }))
                        .help("Italic")
                        .accessibilityLabel("Italic")
                }
            }
            AOMCardGroup("Paragraph") {
                AOMSettingRow("Alignment", showsDivider: false) {
                    AOMSegmented("Alignment", selection: Binding(
                        get: { style.resolvedTextAlignment },
                        set: { style.textAlignment = $0 == .left ? nil : $0; applyStyleToSelection() })) {
                        ForEach(AnnotationTextAlignment.allCases) { alignment in
                            Image(systemName: alignment.symbol).tag(alignment).help("Align \(alignment.displayName)")
                        }
                    }
                    .help("Text alignment").accessibilityLabel("Text alignment")
                }
            }
            AOMCardGroup("Background & effects", footer: "More Tool Options sets the text, box and outline colors and the outline width.") {
                AOMSettingRow("Background", showsDivider: false) {
                    AOMPopUp("Background", selection: Binding(
                        get: { style.resolvedTextBackground },
                        set: { style.textBackground = $0 == .none ? nil : $0; applyStyleToSelection() })) {
                        ForEach(AnnotationTextBackground.allCases) { Label($0.displayName, systemImage: $0.symbol).tag($0) }
                    }
                    .help("Put a box or speech bubble behind the text")
                    .accessibilityLabel("Text background")
                }
                AOMSettingRow("Outline") {
                    Toggle("Outline", isOn: Binding(get: { style.textOutline ?? true }, set: { style.textOutline = $0; applyStyleToSelection() }))
                        .help("Outlined text style")
                }
                AOMSettingRow("Shadow") {
                    Toggle("Text shadow", isOn: Binding(get: { style.textShadow ?? false },
                                                        set: { style.textShadow = $0 ? true : nil; applyStyleToSelection() }))
                        .help("Drop shadow")
                        .accessibilityLabel("Text shadow")
                }
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: AOMFeatureSize.formatPopoverWidth)
    }

    private func propertySlider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>,
                                width: CGFloat, label: String) -> some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            Text(title).foregroundStyle(AOMColor.textGuide)
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = CGFloat($0); applyStyleToSelection() }),
                   in: Double(range.lowerBound)...Double(range.upperBound), onEditingChanged: slide)
                .frame(width: width)
                .accessibilityLabel(title)
                .accessibilityValue(label)
            Text(label).monospacedDigit().foregroundStyle(AOMColor.textGuide)
                .frame(minWidth: AOMFeatureSize.sliderValue, alignment: .leading)
        }
    }

    private func selectRedaction(_ redaction: AnnotationRedactionStyle) {
        redactKind = redaction.kind
        if let id = selectedID, var object = document.objects.first(where: { $0.id == id }),
           AnnotationRedactionStyle(kind: object.kind) != nil {
            document.beginChange()
            object.kind = redaction.kind
            document.update(object)
        } else {
            selectTool(redaction.kind)
        }
    }

    func selectToolbarItem(_ item: AnnotationToolbarItem) {
        switch item {
        case .background:
            withAnimation(AOMMotion.quick) { backgroundPanelOpen.toggle() }
        case .crop:
            selectTool(cropMode ? .move : .crop)
        case .redact:
            selectTool(redactKind)
        case .imageLayer:
            insertImageLayerFromFile()
        default:
            if let kind = item.kinds.first { selectTool(kind) }
        }
    }

    private func capsuleButton(_ symbol: String, help: String, active: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(AOMFont.section)
                .foregroundStyle(active ? AOMColor.onAccent(AOMColor.accent) : AOMColor.text)
                .frame(width: AOMFeatureSize.barButtonWidth, height: AOMFeatureSize.barControlHeight)
                // The same quiet track as the tool group, so every bar button reads as one.
                .background(active ? AOMColor.accent : AOMColor.track, in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(AnnotationBarPressStyle()).help(help)
            // VoiceOver reads the name, not the shortcut glyphs of the tooltip.
            .accessibilityLabel(Self.spokenLabel(help))
            .accessibilityAddTraits(.aomSelected(active))
    }

    /// "Copy to Clipboard (⇧⌘C)" → "Copy to Clipboard".
    static func spokenLabel(_ help: String) -> String {
        guard let open = help.lastIndex(of: "("), help.hasSuffix(")") else { return help }
        return String(help[..<open]).trimmingCharacters(in: .whitespaces)
    }

    func highlightMatchingText() {
        let requested = smartHighlightQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requested.isEmpty, !smartHighlightBusy else { return }
        let source = document.croppedImage
        let backing = scale
        smartHighlightBusy = true
        Task {
            do {
                // Same multilingual engine as Capture Text (per-script Vision
                // passes fused with Live Text), so Korean/CJK labels match too.
                let pixelSize = CGSize(width: source.width, height: source.height)
                let boxes = try await TextRecognitionService.boxes(matching: requested, in: source)
                    .map { AnnotationSmartTextMatcher.annotationRect(from: $0, pixelSize: pixelSize, scale: backing) }
                    .filter { $0.width > 0 && $0.height > 0 }
                if document.croppedImage !== source {
                    status = Self.changedMeanwhile
                } else if boxes.isEmpty {
                    status = "No matching text found."
                } else {
                    let additions = boxes.map { rect in
                        var markerStyle = AnnotationStyle()
                        markerStyle.color = .yellow
                        markerStyle.opacity = 0.75
                        return AnnotationObject(kind: .highlighter, rect: rect, style: markerStyle)
                    }
                    document.addObjects(additions)
                    selectedID = nil
                    cropMode = false
                    tool = .move
                    status = "Highlighted \(boxes.count) matching text line(s). Undo removes all."
                    showingSmartHighlight = false
                }
            } catch {
                status = "Text recognition failed: \(error.localizedDescription)"
            }
            smartHighlightBusy = false
        }
    }

    /// 8.13 (spec E31): reads the text in the image, finds the lines that look
    /// private and covers each with a Secure Blur the person can see, move or
    /// undo. Nothing is shared or sent; a line already covered isn't covered twice.
    func hidePrivateInfo() {
        guard !smartHighlightBusy else { return }
        let source = document.croppedImage, pictures = Self.pictures(document)
        let backing = scale
        smartHighlightBusy = true
        status = "Looking for private info…"
        Task {
            defer { smartHighlightBusy = false }
            do {
                // 9.6.2: the picture as it goes out, with the images and words put
                // on it, and with the covers that hold. A plain blur can be read
                // again, so it hides nothing here.
                guard let seen = await Self.whatCanBeRead(document, scale: backing) else {
                    status = "Couldn't draw the picture to look through it."
                    return
                }
                let lines = try await TextRecognitionService.recognizeWithLayout(seen)
                // 9.3.1: cropped, turned or resized while the text was read: the
                // blurs came down beside what they should cover, and it said
                // that everything was covered.
                guard document.croppedImage === source, Self.pictures(document) == pictures else {
                    status = Self.changedMeanwhile
                    return
                }
                let found = SensitiveTextScanner.privateLines(lines.map(\.text))
                let pixelSize = CGSize(width: source.width, height: source.height)
                var categories: [SensitiveCategory] = []
                var additions: [AnnotationObject] = []
                for line in found {
                    let rect = AnnotationSmartTextMatcher.annotationRect(from: lines[line.index].box,
                                                                         pixelSize: pixelSize, scale: backing)
                        .insetBy(dx: -3, dy: -2)
                    guard rect.width > 0, rect.height > 0 else { continue }
                    categories += line.categories
                    var redaction = AnnotationStyle()
                    redaction.pixelBlockSize = 24
                    additions.append(AnnotationObject(kind: .secureBlur, rect: rect, style: redaction))
                }
                guard !additions.isEmpty else {
                    status = "Found nothing private that isn’t covered. Text recognition can miss some, so check the image before sharing."
                    return
                }
                document.addObjects(additions)
                selectedID = nil
                cropMode = false
                tool = .move
                status = "Covered \(SensitiveTextScanner.summary(categories)) with Secure Blur. Undo removes them."
            } catch {
                status = "Text recognition failed: \(error.localizedDescription)"
            }
        }
    }

    /// The screenshot with every layer but those that only blur what is under them.
    private static func whatCanBeRead(_ document: AnnotationDocument, scale: CGFloat) async -> CGImage? {
        let shown = document.objects.filter { !$0.kind.isRedaction || $0.kind.isSecureRedaction }
        return await Task.detached(priority: .userInitiated) { document.renderFlat(objects: shown, scale: scale) }.value
    }

    /// The layers with something to read or to see in them.
    private static func pictures(_ document: AnnotationDocument) -> [AnnotationObject] {
        document.objects.filter { $0.kind == .image || $0.kind == .text }
    }

    /// 9.6: a solid cover on each face that is found. They are objects like any
    /// other: moved, resized, deleted, or all undone at once. The picture that
    /// is copied or saved has them in its pixels.
    func coverFaces() {
        guard !smartHighlightBusy else { return }
        let source = document.croppedImage, backing = scale, pictures = Self.pictures(document)
        smartHighlightBusy = true
        status = "Looking for faces…"
        Task {
            defer { smartHighlightBusy = false }
            do {
                guard let seen = await Self.whatCanBeRead(document, scale: backing) else {
                    status = "Couldn't draw the picture to look through it."
                    return
                }
                let faces = try await FaceFinder.faces(in: seen)
                guard document.croppedImage === source, Self.pictures(document) == pictures else {
                    status = Self.changedMeanwhile
                    return
                }
                guard !faces.isEmpty else {
                    status = "No uncovered faces found. Some can be missed, so check the image before sharing."
                    return
                }
                let pixels = CGSize(width: source.width, height: source.height)
                let points = CGSize(width: pixels.width / backing, height: pixels.height / backing)
                let covers = faces.map { AnnotationSmartTextMatcher.annotationRect(from: $0, pixelSize: pixels, scale: backing) }
                    .map { AnnotationObject(kind: .redact, rect: FaceFinder.cover($0, within: points), style: AnnotationStyle()) }
                document.addObjects(covers)
                selectedID = nil
                cropMode = false
                tool = .move
                status = "Covered \(covers.count == 1 ? "1 face" : "\(covers.count) faces"). Check for any that were missed; Redact adds more."
            } catch {
                status = "Couldn’t look for faces: \(error.localizedDescription)"
            }
        }
    }

    private static let changedMeanwhile = "Couldn't finish: the picture changed in the meantime. Try again."

    private func removeBackground() {
        let source = document.baseImage
        status = "Removing background…"
        Task { @MainActor in
            do {
                let output = try await BackgroundRemoval.removingBackground(source)
                // 9.3.1: flipped meanwhile, a picture has the same size, and the
                // one from before was put back in its place.
                guard document.baseImage === source else {
                    status = Self.changedMeanwhile
                    return
                }
                guard document.replaceBaseImage(output) else {
                    status = "Couldn't remove the background."
                    return
                }
                status = "Background removed. Undo restores the original."
            } catch {
                status = error.localizedDescription
            }
        }
    }

    private func transformImage(_ operation: AnnotationDocument.ImageTransform) {
        guard document.transformImage(operation, scale: scale) else {
            status = "Couldn't transform the screenshot."
            return
        }
        // Undo retains the source image and its editable layers.
        selectedID = nil
        draft = nil
        cropMode = false
        cropRect = nil
        tool = .move
        zoom = nil
        status = "Image transformed. Undo to restore original editable annotations."
    }

    func selectTool(_ kind: AnnotationKind) {
        forgetDrags()
        tool = kind
        cropMode = kind == .crop
        // 9.3.1: with the ratio chosen last, which the menu still names, or none
        // when that was "Original" of a picture since cut to another.
        if kind == .crop, AnnotationCropPreset.matching(cropAspect, imageSize: pictureBounds.size) == .freeform { cropAspect = 0 }
        cropRect = kind == .crop ? AnnotationCropPreset.centredRect(ratio: cropAspect, in: pictureBounds) : nil
        draft = nil
        if kind != .move { selectedID = nil }
    }

    /// 9.3.1: a handle or a slider that goes away in the middle of its drag
    /// (Esc, a tool's key) never says that it ended. The next object's handle
    /// then moved the one before, sliders went on as one step of Undo, and a
    /// new crop couldn't be drawn.
    func forgetDrags() {
        resizeOriginal = nil
        cropHandleOriginal = nil
        sliding = false
        document.endJoining()
    }

    private func toolButton(_ item: AnnotationToolbarItem) -> some View {
        let active = item.kinds.contains(tool) && !cropMode
        return Button { selectToolbarItem(item) } label: {
            Image(systemName: item.symbol)
                .font(AOMFont.section)
                .frame(width: AnnotationBarMetrics.toolWidth, height: AOMIcon.hitArea + 1)
                .background(active ? AOMColor.accent : Color.clear, in: Capsule())
                .foregroundStyle(active ? AOMColor.onAccent(AOMColor.accent) : AOMColor.text)
                .contentShape(Capsule())
        }
        .buttonStyle(AnnotationBarPressStyle())
        .help(item.help)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(.aomSelected(active))
    }

    var footer: some View {
        HStack {
            Menu {
                Button("Fit to Window") { zoom = nil }
                ForEach([25, 50, 75, 100, 125, 150, 200, 300, 400], id: \.self) { percent in
                    Button("\(percent)%") { zoom = CGFloat(percent) / 100 }
                }
            } label: {
                Text(zoom.map { "\(Int($0 * 100))%" } ?? "Fit")
                    .font(AOMFont.callout.weight(.medium)).monospacedDigit()
                    .frame(width: AOMFeatureSize.barPickerNarrow - AOMSpace.x5, height: AOMSize.rowSingle)
            }
            .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, AOMSpace.x2)
            .background(AOMColor.track, in: Capsule())
            .help("Zoom").accessibilityLabel("Zoom")
            if cropMode {
                Toggle("Snap to edges", isOn: $snapToEdges).toggleStyle(.checkbox).font(AOMFont.callout)
                Text("Hold Command ⌘ to disable snapping.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            } else if tool == .move {
                // 8.16 (N11)
                Toggle("Smart guides", isOn: $smartGuidesEnabled).toggleStyle(.checkbox).font(AOMFont.callout)
                    .help("Snap to edges, centers, equal spacing and text lines while moving")
                Text("Hold Command ⌘ to place freely.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            Spacer()
            Text("\(document.croppedImage.width) × \(document.croppedImage.height) px")
                .font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
            if !cropMode {
                AnnotationShareButton(render: { renderedImage() }, scale: scale)
                    .frame(width: AOMFeatureSize.barButtonWidth, height: AOMFeatureSize.barControlHeight)
                    .background(AOMColor.track, in: Capsule())
            }
        }
        // macOS 26 rounds windows more: keep the end controls clear of the
        // bottom corners.
        .padding(.horizontal, AOMSpace.x5).frame(height: AOMSize.rowDouble)
        .background(.bar)
    }

    var cropToolbar: some View {
        ScrollView(.horizontal) {
        HStack(spacing: AOMSpace.x3) {
            Color.clear.frame(width: AOMFeatureSize.trafficLightsInset, height: AOMFeatureSize.barControlHeight)
            // 9.3.1: with a tool in hand again, as Cancel. Crop stayed the tool
            // without its frame, and a drag did nothing.
            capsuleButton("crop", help: "Exit Crop", active: true) { selectTool(.move) }
            AOMPopUp("Aspect Ratio", selection: Binding<AnnotationCropPreset>(
                get: {
                    AnnotationCropPreset.matching(cropAspect, imageSize: pictureBounds.size)
                },
                set: { preset in
                    let bounds = pictureBounds
                    cropAspect = preset.ratio(imageSize: bounds.size)
                    // The largest selection of that ratio, centred (3.3.3).
                    guard cropAspect > 0 else { return }
                    cropRect = boundedCrop(AnnotationCropPreset.centredRect(ratio: cropAspect, in: bounds))
                }), fills: true) {
                ForEach(AnnotationCropPreset.allCases) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: AOMFeatureSize.barPicker + AOMSpace.x6)
                .help("Aspect ratio of the crop")
            cropDimension("Width", width: true)
            Image(systemName: "arrow.left.and.right").foregroundStyle(AOMColor.textSecondary)
            cropDimension("Height", width: false)
            Divider().frame(height: AOMSpace.x6)
            Text("Image size:").foregroundStyle(AOMColor.textGuide)
            Text("\(document.croppedImage.width) × \(document.croppedImage.height) px")
                .monospacedDigit()
                .padding(.horizontal, AOMSpace.x3).frame(height: AOMFeatureSize.barControlHeight)
                .background(AOMColor.track, in: Capsule())
            Spacer()
            Button { selectTool(.move) } label: {
                Text("Cancel").padding(.horizontal, AOMSpace.x4).frame(height: AOMFeatureSize.barControlHeight)
                    .background(AOMColor.track, in: Capsule())
                    .contentShape(Capsule())
            }.buttonStyle(AnnotationBarPressStyle())
                .keyboardShortcut(.escape, modifiers: [])
            Button { if let cropRect { applyCrop(cropRect) } } label: {
                Text("Crop").foregroundStyle(AOMColor.onAccent(AOMColor.accent)).fontWeight(.semibold)
                    .padding(.horizontal, AOMSpace.x4).frame(height: AOMFeatureSize.barControlHeight)
                    .background(AOMColor.accent, in: Capsule())
            }.buttonStyle(AnnotationBarPressStyle()).keyboardShortcut(.return, modifiers: [])
                .disabled(cropRect == nil || (cropRect?.width ?? 0) < 1 || (cropRect?.height ?? 0) < 1)
        }.font(AOMFont.body).padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowDetail)
            .background(NativeScrollChrome(.hidden))
        }.scrollIndicators(.never)
        .background(.bar)
    }

    private func cropDimension(_ label: String, width: Bool) -> some View {
        TextField(label, value: Binding<Double>(
            get: { Double((width ? cropRect?.width : cropRect?.height) ?? 0) * Double(scale) },
            set: { value in
                guard value.isFinite, var rect = cropRect else { return }
                let length = CGFloat(value) / scale
                if cropAspect > 0 {
                    cropRect = AnnotationCropPreset.rect(ratio: cropAspect, covering: width ? CGSize(width: length, height: 0) : CGSize(width: 0, height: length),
                                                         from: rect.origin, toward: CGPoint(x: 1, y: 1), in: pictureBounds)
                    return
                }
                if width { rect.size.width = length } else { rect.size.height = length }
                cropRect = boundedCrop(rect)
            }), format: .number.precision(.fractionLength(0)))
            .textFieldStyle(.roundedBorder).frame(width: AOMFeatureSize.barPickerNarrow - AOMSpace.x5).accessibilityLabel(label)
    }

    /// The picture in points, where a crop and the objects are measured.
    var pictureBounds: CGRect { CGRect(origin: .zero, size: document.imagePointSize(scale: scale)) }

    func boundedCrop(_ rect: CGRect) -> CGRect {
        let bounds = pictureBounds
        let clipped = rect.standardized.intersection(bounds)
        return clipped.isNull ? bounds : clipped
    }
}

/// The editor's bars draw their own fills; the press is the one every button has.
private struct AnnotationBarPressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? AOMDim.pressed : 1) : AOMDim.off)
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion || configuration.isPressed ? nil : AOMMotion.pressSpring, value: configuration.isPressed)
    }
}
