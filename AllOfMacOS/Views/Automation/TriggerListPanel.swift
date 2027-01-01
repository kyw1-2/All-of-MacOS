import AOMCore
import SwiftUI

struct AddTriggerSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var keyboardMonitor: KeyboardMonitor
    @State private var category: TriggerCategory
    let onAdded: (Trigger) -> Void
    /// 9.16.0: input, action, then the whole read before it is added.
    @State private var stage = NewAutomationStage.input
    @State private var firstAction: ActionType?
    @State private var reviewed: Trigger?
    init(keyboardMonitor: KeyboardMonitor, category: TriggerCategory, stage: NewAutomationStage = .input, reviewing: Trigger? = nil,
         onAdded: @escaping (Trigger) -> Void = { _ in }) {
        self.onAdded = onAdded
        _stage = State(initialValue: stage)
        _reviewed = State(initialValue: reviewing)
        _firstAction = State(initialValue: reviewing?.actions.first?.actionType)
        self.keyboardMonitor = keyboardMonitor
        _category = State(initialValue: category == .all ? .trackpad : category)
        // Isolated UI previews can open the sheet on a MIDI Control Change
        // trigger (`--aom-preview-add-midi-trigger`) to review its rows.
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-add-midi-trigger") {
            _otherTriggerMode = State(initialValue: "event")
            _systemEventKind = State(initialValue: "midi")
            _midiStatus = State(initialValue: MIDIMessageType.controlChange.rawValue)
            _midiMinimum = State(initialValue: 0)
        }
    }

    @State private var selectedGesture: TrackpadGesture = .twoFingerSwipeUp
    @State private var mouse = MouseInputDraft()
    @State private var learningButton = false
    @State private var trackpadModifiers: UInt = 0
    @State private var longTouchMs = 500
    @State private var recordedShortcut: KeyboardShortcut?
    @State private var keyboardMode = "shortcut"
    @State private var typedAbbreviation = ""
    @State private var typedReplacement = ""
    /// 7.3: {clipboard}, {date}, {cursor}, {arg:name} in the replacement.
    @State private var typedPlaceholders = false
    @State private var sequenceStrokes: [KeySequenceStroke] = []
    @State private var sequenceHoldEnabled = false
    @State private var sequenceHoldMs = 600
    @State private var sequenceGapMs = 450
    @State private var triggerName = ""
    @State private var namedTriggerName = ""
    @State private var otherTriggerMode = "named"
    @State private var scheduleKind = "daily"
    @State private var scheduleHour = 9
    @State private var runsWhenMissed = false
    @State private var scheduleMinute = 0
    @State private var selectedWeekdays: Set<Int> = [2, 3, 4, 5, 6]
    @State private var intervalMinutes = 30
    @State private var restrictInterval = false
    @State private var windowStartMinute = 9 * 60
    @State private var windowEndMinute = 17 * 60
    @State private var restrictDates = false
    @State private var windowFirstDate = Date()
    @State private var windowLastDate = Date().addingTimeInterval(30 * 86400)
    @State private var systemEventKind = "display"
    @State private var eventFilter = ""
    @State private var eventNumber = 60
    @State private var hidVendor = 1
    @State private var hidProduct = 1
    @State private var hidPage = 12
    @State private var hidUsage = 1
    @State private var hidMinimum = 1
    @State private var hidMaximum = 1
    @State private var midiChannel = 0
    @State private var midiStatus = 144
    @State private var midiMinimum = 1
    @State private var midiMaximum = 127
    @State private var gamepadControl = "a"
    @State private var eventPressed = true
    @State private var screenTextInterval = 5
    /// 7.23: where the text is read — the display, the front window or a picked region.
    @State private var screenTextArea: ScreenTextArea = .display
    private var screenTextAreaChoice: Int {
        switch screenTextArea { case .display: 0; case .frontWindow: 1; case .region: 2 }
    }
    private func pickScreenTextRegion() {
        Task { @MainActor in
            if let rect = await CaptureCoordinator.shared.pickRegion() {
                screenTextArea = .region(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
            }
        }
    }
    @State private var snippetFormAtCaret = SnippetCaretForm.isEnabled
    @State private var powerOnAC = true
    @State private var systemEventAppID = ""
    @State private var gestureSearch = ""
    @State private var drawingName = ""
    @State private var drawingSamples: [[DrawingPoint]] = []
    @State private var drawingCertainty: Double = 0.7
    @State private var drawingIgnoreDirection = false

    /// The input kinds as one segmented control (HIG #55: five short,
    /// equal segments), so the choice that decides everything else is in
    /// view instead of inside a pop-up menu.
    private static func shortTitle(_ category: TriggerCategory) -> String {
        switch category {
        case .trackpad: return "Trackpad"
        case .keyboard: return "Keyboard"
        case .normalMouse: return "Mouse"
        case .drawings: return "Drawing"
        case .otherTriggers: return "Other"
        case .all: return "All"
        }
    }

    // 6.1: two panes — the input kinds as a rail of marks with a line on what
    // each listens to (BetterTouchTool's trigger categories, System
    // Settings' sidebar), the chosen kind's picker beside it — instead of a
    // segmented control over a narrow form.
    var body: some View {
        VStack(spacing: 0) {
            NewAutomationStageBar(stage: stage, go: go)
            AOMDivider()
            switch stage {
            case .input: inputPage
            case .action: NewAutomationActionList(chosen: $firstAction)
            case .review:
                if let draft = Binding($reviewed) { NewAutomationReview(draft: draft, preset: appState.currentPreset) }
            }
            AOMDivider()
            footer
        }
        .frame(width: (category == .drawings ? AOMEditorSize.drawingSheet : AOMEditorSize.triggerSheet) + 200)
        // 9.2: however the sheet closes. Add left a recording running: no
        // automation or shortcut worked, and the next key was swallowed.
        .onDisappear { keyboardMonitor.stopRecording() }
    }

    /// What starts it, chosen and set up as before 9.16.
    private var inputPage: some View {
            HStack(alignment: .top, spacing: 0) {
                inputRail
                AOMDivider(axis: .vertical)
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("New \(Self.shortTitle(category)) Automation")
                            .aomText(AOMFont.title.weight(.semibold), AOMColor.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(Self.railDetail(category))
                            .aomText(AOMFont.callout, AOMColor.textGuide)
                    }
                    switch category {
                    case .trackpad:
                        trackpadPicker
                    case .keyboard:
                        AOMSegmented("Keyboard input", selection: $keyboardMode) {
                            Text("Shortcut").tag("shortcut")
                            Text("Key Sequence").tag("sequence")
                            Text("Typed String").tag("typed")
                        }
                        .labelsHidden()
                        // 9.3.1: a recording goes with its panel. It went on out of
                        // sight and gave the next key to the one that had gone.
                        .onChange(of: keyboardMode) { _, _ in keyboardMonitor.stopRecording() }
                        if keyboardMode == "sequence" { sequenceRecorder }
                        else if keyboardMode == "typed" { typedStringFields }
                        else { keyboardRecorder }
                    case .normalMouse:
                        mousePicker
                    case .drawings:
                        ScrollView {
                            DrawingPatternComposer(name: $drawingName, samples: $drawingSamples,
                                                   certainty: $drawingCertainty,
                                                   ignoreDirection: $drawingIgnoreDirection)
                                .padding(AOMSpace.x1)
                        }.scrollIndicators(.aomQuiet).frame(height: AOMEditorSize.drawingComposer)
                    case .otherTriggers:
                        otherTriggerPicker
                    case .all:
                        EmptyView()
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text("Name").font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMColor.textGuide)
                        TextField("Optional — titled by its input otherwise", text: $triggerName)
                            .textFieldStyle(.roundedBorder)
                            .help("Unnamed automations are titled by their input")
                    }
                }
                .padding(AOMSpace.x5)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
    }

    private var footer: some View {
        HStack(spacing: AOMSpace.x3) {
            if let previous = stage.previous {
                Button("Back") { go(previous) }.keyboardShortcut("[", modifiers: .command)
            }
            // Why Continue is unavailable, in words (HIG Feedback #109).
            if stage == .input, category != .normalMouse, let reason = missingReason {
                Label(reason, systemImage: "info.circle")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AOMSpace.x2)
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without adding anything")
            switch stage {
            case .input:
                // As before 9.16: with no action, straight into the editor.
                Button("Add Now") { addTrigger() }
                    .disabled(!canAdd)
                    .help("Add it with no action and go on in the editor")
                Button("Continue") { go(.action) }
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
                    .disabled(!canAdd)
            case .action:
                Button(firstAction == nil ? "Continue Without One" : "Continue") { go(.review) }
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
            case .review:
                Button("Add Automation") { if let reviewed { add(reviewed) } }
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.vertical, AOMSpace.x3)
        .aomPageGround()
    }

    private func go(_ next: NewAutomationStage) {
        keyboardMonitor.stopRecording()
        learningButton = false
        if next == .review {
            guard var draft = makeTrigger() else { return }
            if let firstAction { draft.actions = [TriggerAction(actionType: firstAction, parameters: firstAction.defaultParameters)] }
            // Where it works and whether it is on stay as they were chosen here.
            if let before = reviewed {
                (draft.activationGroupID, draft.appBundleID, draft.isEnabled) = (before.activationGroupID, before.appBundleID, before.isEnabled)
            }
            reviewed = draft
        }
        stage = next
    }

    /// The input kinds, one row each: mark, name, what it listens to.
    private var inputRail: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text("Input").font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMColor.textGuide)
                .padding(.horizontal, AOMSpace.x2).padding(.bottom, AOMSpace.x0_5)
            ForEach(TriggerCategory.inputCategories) { item in
                let selected = item == category
                Button {
                    if category != item { keyboardMonitor.stopRecording(); learningButton = false; category = item }
                } label: {
                    HStack(spacing: AOMSpace.x2) {
                        AOMIconTile(Self.railSymbol(item), tint: item.tint, size: AOMIcon.launcherTile)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Self.shortTitle(item)).font(AOMFont.body.weight(.medium))
                                .foregroundStyle(AOMColor.text)
                            Text(Self.railDetail(item)).font(AOMFont.caption)
                                .foregroundStyle(AOMColor.textGuide).lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, AOMSpace.x2)
                    .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
                    .frame(minHeight: 46)
                    .background(selected ? AOMColor.surface : Color.clear,
                                in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                                .strokeBorder(AOMColor.hairline, lineWidth: 0.5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(.aomSelected(selected))
            }
            Spacer(minLength: 0)
        }
        .padding(AOMSpace.x3)
        .frame(width: 200)
        .frame(maxHeight: .infinity, alignment: .top)
        .aomPageGround()
    }

    static func railSymbol(_ category: TriggerCategory) -> String {
        switch category {
        case .trackpad: return "hand.point.up.left.fill"
        case .keyboard: return "keyboard.fill"
        case .normalMouse: return "computermouse.fill"
        case .drawings: return "scribble.variable"
        case .otherTriggers: return "ellipsis.circle.fill"
        case .all: return "square.grid.2x2.fill"
        }
    }

    static func railDetail(_ category: TriggerCategory) -> String {
        switch category {
        case .trackpad: return "Taps, swipes, pinches and clicks"
        case .keyboard: return "Shortcuts and key sequences"
        case .normalMouse: return "Clicks, drags and scrolling"
        case .drawings: return "Shapes you draw with the pointer"
        case .otherTriggers: return "Schedules, apps, power and sleep"
        case .all: return ""
        }
    }

    /// What is still missing before Add works; nil when it does.
    private var missingReason: String? {
        guard !canAdd else { return nil }
        switch category {
        case .keyboard:
            if keyboardMode == "sequence" {
                if sequenceHoldEnabled { return "Record exactly one key to hold." }
                return sequenceStrokes.count > 6 ? "Use at most six keys." : "Record at least two keys."
            }
            if keyboardMode == "typed" {
                // 9.3.1: a mistake in the placeholders was called a missing abbreviation.
                return typedStringIsValid ? "Correct the placeholder in the replacement text."
                    : "Type an abbreviation of 2 to 64 characters on one line."
            }
            return "Record a shortcut first."
        case .trackpad:
            return TriggerValidation.problem(for: .trackpadGesture(selectedGesture), requiredModifiers: trackpadModifiers)
                ?? "Choose a gesture from the list."
        case .normalMouse:
            return mouse.problem
        case .drawings:
            return drawingSamples.isEmpty ? "Draw the shape at least once." : "Name the drawing."
        case .otherTriggers:
            switch otherTriggerMode {
            case "scheduled":
                if scheduleKind == "interval", !(1...1440).contains(intervalMinutes) { return "Choose an interval of 1 to 1,440 minutes." }
                return "Choose at least one day."
            case "event":
                if systemEventKind == "file" { return "Choose a file or folder." }
                if systemEventKind == "appLaunch" || systemEventKind == "appQuit" { return "Choose an application." }
                if ["batteryBelow", "batteryAbove"].contains(systemEventKind) { return "Choose a charge of 1 to 99%." }
                if systemEventKind == "hid" { return "Check the IDs: vendor and product 1–65535, minimum no higher than maximum." }
                if systemEventKind == "screenText", case .systemEvent(let kind) = otherTriggerInput(),
                   let problem = TriggerValidation.systemProblem(for: kind) { return problem }
                return "Check the event's values."
            default:
                return "Name the trigger."
            }
        case .all:
            return nil
        }
    }

    private var canAdd: Bool {
        switch category {
        case .keyboard:
            if keyboardMode == "sequence" { return (sequenceHoldEnabled ? sequenceStrokes.count == 1 : sequenceStrokes.count >= 2) && sequenceStrokes.count <= 6 }
            if keyboardMode == "typed" {
                // A placeholder mistake blocks Add (its position is shown below the field).
                if typedPlaceholders, case .failure = SnippetTemplate.parse(typedReplacement) { return false }
                return typedStringIsValid
            }
            return recordedShortcut != nil
        case .trackpad:
            return (gestureSearch.isEmpty || filteredGestures.contains(selectedGesture))
                && TriggerValidation.problem(for: .trackpadGesture(selectedGesture), requiredModifiers: trackpadModifiers) == nil
        case .normalMouse: return !learningButton && mouse.problem == nil
        case .drawings: return !drawingSamples.isEmpty && !drawingName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .otherTriggers: return canAddOtherTrigger
        case .all: return false
        }
    }

    private func gestureIcon(_ gesture: TrackpadGesture) -> String {
        let name = gesture.rawValue.lowercased()
        if name.contains("swipe") { return "hand.draw" }
        if name.contains("pinch") { return "arrow.down.right.and.arrow.up.left" }
        if name.contains("rotate") { return "arrow.triangle.2.circlepath" }
        if name.contains("tap") || name.contains("click") { return "hand.tap" }
        if name.contains("tiptap") { return "hand.point.up.left.and.text" }
        if name.contains("circle") { return "circle.dashed" }
        if name.contains("corner") { return "square.topright" }
        if name.contains("middle click") { return "rectangle.center.inset.filled" }
        return "hand.point.up"
    }

    private var filteredGestures: [TrackpadGesture] { TrackpadGesture.found(gestureSearch) }

    private var trackpadPicker: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Gesture")
                .aomText(AOMFont.headline, AOMColor.text)
            TextField("Search gestures", text: $gestureSearch)
                .aomSearchBox($gestureSearch)
            // A real list: arrow keys and type-to-select move the selection,
            // Return or a double-click adds (b.4).
            ScrollViewReader { proxy in
                List(selection: Binding<TrackpadGesture?>(
                    get: { selectedGesture },
                    set: { if let gesture = $0 { selectedGesture = gesture } })) {
                    ForEach(filteredGestures) { gesture in
                        Label(gesture.rawValue, systemImage: gestureIcon(gesture))
                            .font(AOMFont.body)
                            .tag(gesture)
                            .id(gesture)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
                .contextMenu(forSelectionType: TrackpadGesture.self) { _ in
                    EmptyView()
                } primaryAction: { gestures in
                    if let gesture = gestures.first { selectedGesture = gesture; addTrigger() }
                }
                .onChange(of: gestureSearch) { _, _ in
                    if let first = filteredGestures.first, !filteredGestures.contains(selectedGesture) {
                        selectedGesture = first
                        withAnimation(AOMMotion.standard) { proxy.scrollTo(first, anchor: .top) }
                    }
                }
                .overlay {
                    if filteredGestures.isEmpty {
                        AOMEmptyState.noResults(for: gestureSearch) { gestureSearch = "" }
                    }
                }
            }
            .frame(height: AOMEditorSize.gestureList)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
            .accessibilityLabel("Gestures")
            if selectedGesture.isLongTouch {
                Stepper("Hold for \(String(format: "%.1f", Double(longTouchMs) / 1000)) s", value: $longTouchMs, in: 100...5000, step: 100)
            }
            if selectedGesture.isTrackpadScroll {
                RequiredModifierToggles(modifiers: $trackpadModifiers)
                if let problem = TriggerValidation.problem(for: .trackpadGesture(selectedGesture), requiredModifiers: trackpadModifiers) {
                    AOMEditorNote(problem, tone: .warning)
                }
            }
        }
    }

    private var sequenceRecorder: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text(sequenceStrokes.isEmpty ? "No steps recorded" : sequenceStrokes.map(\.displayName).joined(separator: " → "))
                .aomText(AOMFont.body.monospaced(), sequenceStrokes.isEmpty ? AOMColor.textGuide : AOMColor.text)
                .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
                .background(AOMColor.raised, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
            HStack(spacing: AOMSpace.x2) {
                Button(keyboardMonitor.isMonitoring ? "Stop Recording" : "Record Next Key") {
                    if keyboardMonitor.isMonitoring { keyboardMonitor.stopRecording(); return }
                    keyboardMonitor.startRecording { shortcut in
                        if sequenceStrokes.count < 6 {
                            sequenceStrokes.append(KeySequenceStroke(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers.rawValue))
                        }
                    }
                }.disabled(!keyboardMonitor.isMonitoring && sequenceStrokes.count >= 6)
                Menu("Modifier Press") {
                    Button("⌘ Command") { appendModifier(55) }
                    Button("⌥ Option") { appendModifier(58) }
                    Button("⌃ Control") { appendModifier(59) }
                    Button("⇧ Shift") { appendModifier(56) }
                }
                .fixedSize()
                .disabled(sequenceStrokes.count >= 6)
                Button("Undo") { if !sequenceStrokes.isEmpty { sequenceStrokes.removeLast() } }
                    .disabled(sequenceStrokes.isEmpty)
                Spacer(minLength: 0)
                AOMInfoButton("Regular keys still reach the active app. At least two steps are needed unless hold is selected.",
                              topic: "key sequences")
            }
            Toggle("Single-key hold instead of sequence", isOn: $sequenceHoldEnabled)
            if sequenceHoldEnabled {
                Stepper("Hold for \(sequenceHoldMs) ms", value: $sequenceHoldMs, in: 300...5000, step: 100)
            } else {
                Stepper("Max gap: \(sequenceGapMs) ms", value: $sequenceGapMs, in: 100...2000, step: 50)
            }
        }
    }
    private func appendModifier(_ code: UInt16) {
        if sequenceStrokes.count < 6 { sequenceStrokes.append(KeySequenceStroke(keyCode: code, modifiers: 0)) }
    }

    private var keyboardRecorder: some View {
        VStack(spacing: AOMSpace.x3) {
            Group {
                if let shortcut = recordedShortcut {
                    AOMShortcutKeys(shortcut: shortcut)
                } else {
                    Text(keyboardMonitor.isMonitoring ? "Press a key combination…" : "No shortcut recorded")
                        .aomText(AOMFont.body, AOMColor.textGuide)
                }
            }
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
            .background(AOMColor.raised, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                    .strokeBorder(keyboardMonitor.isMonitoring ? AOMColor.accent : AOMColor.hairline,
                                  lineWidth: keyboardMonitor.isMonitoring ? 2 : 0.5)
            )
            .aomAnimation(.quick, value: keyboardMonitor.isMonitoring)

            // While recording, the same button stops (the next key combination
            // is taken otherwise).
            Button(keyboardMonitor.isMonitoring ? "Stop Recording"
                   : (recordedShortcut == nil ? "Record Shortcut" : "Record Again")) {
                if keyboardMonitor.isMonitoring { keyboardMonitor.stopRecording(); return }
                keyboardMonitor.startRecording { shortcut in
                    recordedShortcut = shortcut
                }
            }
        }
    }

    private var mousePicker: some View {
        MouseTriggerEditor(draft: $mouse, recordingExtraButton: $learningButton)
    }

    private var otherTriggerPicker: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            AOMSegmented("Type", selection: $otherTriggerMode) {
                Text("Named Trigger").tag("named")
                Text("Scheduled").tag("scheduled")
                Text("System Event").tag("event")
            }

            switch otherTriggerMode {
            case "scheduled": scheduledField
            case "event": systemEventField
            default: namedTriggerField
            }
        }
    }

    /// Scheduled entries fire from the clock, so they need a time and, for
    /// weekly, the days to run on.
    private var scheduledField: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                AOMSegmented("Schedule", selection: $scheduleKind) {
                    Text("Daily").tag("daily")
                    Text("Weekly").tag("weekly")
                    Text("Interval").tag("interval")
                }
                AOMInfoButton("Runs while AOM is open. A time that passes while the Mac sleeps is skipped, unless you turn on Run later if missed. An interval goes on after waking.", topic: "schedules")
            }

            if scheduleKind == "interval" {
                HStack(spacing: AOMSpace.x2) {
                    Text("Every")
                    TextField("30", value: $intervalMinutes, format: .number)
                        .textFieldStyle(.roundedBorder).frame(width: AOMEditorSize.numberField)
                    Text("minutes")
                }
                Toggle("Restrict to a time and weekday window", isOn: $restrictInterval)
                if restrictInterval {
                    Stepper("From \(String(format: "%02d:%02d", windowStartMinute / 60, windowStartMinute % 60))", value: $windowStartMinute, in: 0...1439, step: 15)
                    Stepper("Until \(String(format: "%02d:%02d", windowEndMinute / 60, windowEndMinute % 60))", value: $windowEndMinute, in: 0...1439, step: 15)
                    AOMEditorNote("An end time before the start time continues into the next morning.")
                    Toggle("Restrict calendar date range", isOn: $restrictDates)
                    if restrictDates {
                        DatePicker("First date", selection: $windowFirstDate, displayedComponents: .date)
                        DatePicker("Last date", selection: $windowLastDate, in: windowFirstDate..., displayedComponents: .date)
                            // 9.3.1: a first date moved past the last one left a range with
                            // no day in it, and the automation never ran.
                            .onChange(of: windowFirstDate) { _, first in windowLastDate = max(first, windowLastDate) }
                    }
                }
            } else {
                HStack(spacing: AOMSpace.x2) {
                    Text("At")
                    AOMPopUp("", selection: $scheduleHour, fills: true) {
                        ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }.labelsHidden().frame(width: AOMEditorSize.numberField)
                    Text(":")
                    AOMPopUp("", selection: $scheduleMinute, fills: true) {
                        ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }.labelsHidden().frame(width: AOMEditorSize.numberField)
                }
                Toggle("Run later if missed", isOn: $runsWhenMissed)
                    .help("Once, when the Mac wakes up or AOM opens after that time")
            }

            if scheduleKind == "weekly" || (scheduleKind == "interval" && restrictInterval) {
                HStack(spacing: AOMSpace.x1) {
                    ForEach(1...7, id: \.self) { day in
                        let symbols = Calendar.current.shortWeekdaySymbols
                        let names = Calendar.current.weekdaySymbols
                        let on = selectedWeekdays.contains(day)
                        Toggle(symbols[day - 1], isOn: Binding(get: { on }, set: { value in
                            if value { selectedWeekdays.insert(day) } else { selectedWeekdays.remove(day) }
                        }))
                        .toggleStyle(.button)
                        .tint(AOMColor.accent)
                        .help(names[day - 1])
                        .accessibilityLabel(names[day - 1])
                    }
                }
            }
        }
    }

    /// System events are discrete state changes rather than times, so they only
    /// need which event, plus an app for the launch/quit cases. One card of
    /// setting rows; explanations sit in each row's ⓘ.
    private var systemEventField: some View {
        AOMSection {
            AOMSettingRow("Event", help: BTTInputTriggerKinds.kind(for: systemEventKind) != nil
                          ? "Stage 1 fires on the click, stage 2 on the deep press, once per press. Stage 2 needs Force Click and haptic feedback turned on in Trackpad settings."
                          : nil) {
                AOMPopUp("Event", selection: $systemEventKind, Self.systemEvents, id: \.0) { event in Text(event.1).tag(event.0) }
            }
            if ["wifiOn", "wifiOff", "usbOn", "usbOff", "btOn", "btOff", "midi", "gamepad"].contains(systemEventKind) {
                AOMSettingRow("Device or SSID",
                              help: "USB, Bluetooth and MIDI match a substring; Wi-Fi matches the full SSID. Use regex:pattern for a regular expression. SSID names require Location permission.") {
                    TextField("Empty = any", text: $eventFilter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: AOMRowControlMetrics.fieldWidth)
                        .accessibilityLabel("Device name / SSID filter (empty = any)")
                }
            }
            if systemEventKind == "file" {
                AOMSettingRow("Path", help: "Watches this file or immediate folder changes, including atomic replacement and later creation.") {
                    TextField("Absolute file or folder path", text: $eventFilter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: AOMRowControlMetrics.fieldWidth)
                }
                HStack {
                    Spacer()
                    Button("Choose File or Folder…") {
                        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true
                        if AOMOverlayActivation.runModal(panel) == .OK { eventFilter = panel.url?.path ?? "" }
                    }
                }
                .aomRowInset()
            }
            if systemEventKind == "screenText" {
                AOMSettingRow("Text", help: "Read on this Mac with on-device text recognition on the display under the pointer, only while the screen changes. Fires once when the text appears, again after it has gone. Needs Screen Recording permission.") {
                    TextField("Text to look for", text: $eventFilter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: AOMRowControlMetrics.fieldWidth)
                }
                AOMSettingRow("Check every") {
                    AOMRowStepper("Check every", value: $screenTextInterval, in: SystemTriggerKind.screenTextIntervalRange,
                                  display: "\(screenTextInterval) s")
                }
                AOMSettingRow("Where", detail: screenTextArea.rect.map { "Region \(Int($0.width))×\(Int($0.height)) at \(Int($0.minX)), \(Int($0.minY))" },
                              help: "A smaller area is read faster and can't match text elsewhere on the screen.") {
                    HStack(spacing: AOMSpace.x2) {
                        AOMPopUp("Where", selection: Binding(get: { screenTextAreaChoice }, set: { choice in
                            switch choice {
                            case 0: screenTextArea = .display
                            case 1: screenTextArea = .frontWindow
                            default: pickScreenTextRegion()
                            }
                        })) {
                            Text("Whole screen").tag(0); Text("Front window").tag(1); Text("Region").tag(2)
                        }
                        .labelsHidden().fixedSize()
                        if case .region = screenTextArea { Button("Pick Again…") { pickScreenTextRegion() } }
                    }
                }
            }
            if systemEventKind == "micOn" || systemEventKind == "micOff" {
                AOMSettingRow("Microphone", help: "Watches the default input device. Any app counts, including a call, a dictation or a recording. Pair it with Run Scene to set up for meetings.") {
                    Text("Default input").foregroundStyle(AOMColor.textGuide)
                }
            }
            if systemEventKind == "variable" {
                AOMSettingRow("Variable") {
                    TextField("Variable name (empty = any)", text: $eventFilter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: AOMRowControlMetrics.fieldWidth)
                }
            }
            if systemEventKind == "batteryBelow" || systemEventKind == "batteryAbove" {
                AOMSettingRow("Charge") {
                    AOMRowStepper("Charge", value: $eventNumber, in: 1...99, display: "\(eventNumber)%")
                }
            }
            if systemEventKind == "midi" {
                // Every channel-voice message, "Any" number and the 14-bit
                // Pitch Bend range (3.3.3); see BTTInputEditors.swift.
                MIDITriggerFilterFields(status: $midiStatus, channel: $midiChannel, number: $eventNumber,
                                        minimum: $midiMinimum, maximum: $midiMaximum)
            }
            if systemEventKind == "hid" {
                Group {
                    hidRow("Vendor ID", $hidVendor, help: "Opt-in IOHID input for this exact vendor/product and element usage, in decimal. Standard keyboards/mice are excluded. May require Input Monitoring permission; use values documented by your device.")
                    hidRow("Product ID", $hidProduct)
                    hidRow("Usage page", $hidPage)
                    hidRow("Usage", $hidUsage)
                    hidRow("Minimum value", $hidMinimum)
                    hidRow("Maximum value", $hidMaximum)
                }
            }
            if systemEventKind == "gamepad" {
                AOMSettingRow("Control",
                              help: "Uses macOS GameController extended and micro gamepads (including supported Siri Remotes); triggers and stick directions cross a 50% threshold.") {
                    AOMPopUp("Control", selection: $gamepadControl) {
                        ForEach(["a", "b", "x", "y", "leftShoulder", "rightShoulder", "leftTrigger", "rightTrigger", "up", "down", "left", "right", "menu", "options", "leftThumbstick", "rightThumbstick", "leftStickUp", "leftStickDown", "leftStickLeft", "leftStickRight", "rightStickUp", "rightStickDown", "rightStickLeft", "rightStickRight"], id: \.self) { Text($0).tag($0) }
                    }
                }
                AOMToggleRow("On press (off = release)", isOn: $eventPressed)
            }
            if systemEventKind == "power" {
                AOMSettingRow("When") {
                    AOMSegmented("When", selection: $powerOnAC) { Text("Power connected").tag(true); Text("Battery").tag(false) }
                }
            }
            if ["appLaunch", "appQuit", "appActive", "appInactive", "soundOn", "soundOff"].contains(systemEventKind) {
                AOMSettingRow("App") {
                    AOMAppField("", none: "Any App", bundleID: $systemEventAppID)
                }
            }
        }
    }

    /// One decimal field of the generic HID filter as a row.
    private func hidRow(_ title: String, _ value: Binding<Int>, help: String? = nil) -> some View {
        AOMSettingRow(title, help: help) {
            // Without the thousands separator: an ID is not an amount (9.3.1).
            TextField(title, value: value, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .frame(width: AOMEditorSize.numberField)
                .multilineTextAlignment(.trailing)
        }
    }
    private static let systemEvents: [(String, String)] = [
        ("display", "Display configuration changes"), ("power", "Power source changes"),
        ("lock", "Screen locks"), ("unlock", "Screen unlocks"), ("sleep", "Mac will sleep"), ("wake", "Mac wakes"),
        ("appLaunch", "Application launches"), ("appQuit", "Application quits"),
        ("appActive", "Application becomes active"), ("appInactive", "Application becomes inactive"),
        ("wifiOn", "Wi-Fi connects"), ("wifiOff", "Wi-Fi disconnects"),
        ("usbOn", "USB connects"), ("usbOff", "USB disconnects"), ("btOn", "Bluetooth connects"), ("btOff", "Bluetooth disconnects"),
        ("file", "File or folder changes"), ("variable", "Variable changes"),
        ("batteryBelow", "Battery drops below"), ("batteryAbove", "Battery rises above"),
        ("screensaverOn", "Screensaver starts"), ("screensaverOff", "Screensaver stops"),
        ("space", "Active Space changes"), ("audio", "Audio output changes"), ("input", "Input source changes"),
        ("clipboard", "Clipboard changes"), ("micOn", "Microphone turns on"), ("micOff", "Microphone turns off"),
        ("cameraOn", "Camera turns on"), ("cameraOff", "Camera turns off"),
        ("soundOn", "App starts playing sound"), ("soundOff", "App stops playing sound"),
        ("screenText", "Text appears on screen"), ("midi", "MIDI message"), ("gamepad", "Gamepad / Siri Remote control"), ("hid", "Generic HID device input")]
        + BTTInputTriggerKinds.options.map { ($0.key, $0.title) }

    /// Builds the Other Triggers input. Kept separate from `addTrigger` so the
    /// validity check and the constructed value cannot drift apart.
    private func otherTriggerInput() -> TriggerInput {
        switch otherTriggerMode {
        case "scheduled":
            switch scheduleKind {
            case "interval":
                if restrictInterval {
                    let window = TriggerTimeWindow(weekdays: Array(selectedWeekdays).sorted(), startMinute: windowStartMinute, endMinute: windowEndMinute,
                        firstDate: restrictDates ? windowFirstDate : nil, lastDate: restrictDates ? windowLastDate : nil)
                    return .systemEvent(.everyMinutesInWindow(interval: max(1, intervalMinutes), window: window))
                }
                return .systemEvent(.everyMinutes(max(1, intervalMinutes)))
            case "weekly":
                return .systemEvent(.weekly(days: Array(selectedWeekdays).sorted(),
                                            hour: scheduleHour, minute: scheduleMinute))
            default: return .systemEvent(.daily(hour: scheduleHour, minute: scheduleMinute))
            }
        case "event":
            // Force Touch stage 1 / 2 (3.3.3) have no other fields.
            if let kind = BTTInputTriggerKinds.kind(for: systemEventKind) { return .systemEvent(kind) }
            switch systemEventKind {
            case "hid": return .systemEvent(.hidInput(vendorID: hidVendor, productID: hidProduct, usagePage: hidPage, usage: hidUsage, minimumValue: hidMinimum, maximumValue: hidMaximum))
            case "midi": return .systemEvent(.midiMessage(device: eventFilter, status: midiStatus, channel: midiChannel, number: eventNumber, minimumValue: midiMinimum, maximumValue: max(midiMinimum, midiMaximum)))
            case "gamepad": return .systemEvent(.gamepadButton(device: eventFilter, control: gamepadControl, pressed: eventPressed))
            case "wifiOn": return .systemEvent(.wifiConnected(ssid: eventFilter))
            case "wifiOff": return .systemEvent(.wifiDisconnected(ssid: eventFilter))
            case "usbOn": return .systemEvent(.usbConnected(name: eventFilter))
            case "usbOff": return .systemEvent(.usbDisconnected(name: eventFilter))
            case "btOn": return .systemEvent(.bluetoothConnected(name: eventFilter))
            case "btOff": return .systemEvent(.bluetoothDisconnected(name: eventFilter))
            case "file": return .systemEvent(.fileDidChange(path: eventFilter))
            case "variable": return .systemEvent(.variableChanged(name: eventFilter))
            case "batteryBelow": return .systemEvent(.batteryBelow(eventNumber))
            case "batteryAbove": return .systemEvent(.batteryAbove(eventNumber))
            case "appActive": return .systemEvent(.appActivated(systemEventAppID))
            case "appInactive": return .systemEvent(.appDeactivated(systemEventAppID))
            case "sleep": return .systemEvent(.systemWillSleep)
            case "wake": return .systemEvent(.systemDidWake)
            case "screensaverOn": return .systemEvent(.screensaverStarted)
            case "screensaverOff": return .systemEvent(.screensaverStopped)
            case "space": return .systemEvent(.activeSpaceChanged)
            case "audio": return .systemEvent(.audioOutputChanged)
            case "input": return .systemEvent(.inputSourceChanged)
            case "clipboard": return .systemEvent(.clipboardChanged)
            case "micOn": return .systemEvent(.microphoneInUse(active: true))
            case "micOff": return .systemEvent(.microphoneInUse(active: false))
            case "cameraOn": return .systemEvent(.cameraInUse(active: true))
            case "cameraOff": return .systemEvent(.cameraInUse(active: false))
            case "soundOn": return .systemEvent(.appSound(systemEventAppID, playing: true))
            case "soundOff": return .systemEvent(.appSound(systemEventAppID, playing: false))
            case "screenText":
                return .systemEvent(.screenText(eventFilter, interval: screenTextInterval, area: screenTextArea))
            case "power": return .systemEvent(.powerSourceChanged(ac: powerOnAC))
            case "lock": return .systemEvent(.screenLocked)
            case "unlock": return .systemEvent(.screenUnlocked)
            case "appLaunch": return .systemEvent(.appLaunched(systemEventAppID))
            case "appQuit": return .systemEvent(.appQuit(systemEventAppID))
            default: return .systemEvent(.displayChanged)
            }
        default:
            return .namedTrigger(namedTriggerName)
        }
    }

    private var typedStringIsValid: Bool {
        let abbreviation = typedAbbreviation.trimmingCharacters(in: .whitespacesAndNewlines)
        return abbreviation.count >= 2 && abbreviation.count <= 64
            && abbreviation.rangeOfCharacter(from: .newlines) == nil
    }

    private var typedStringFields: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            TextField("Abbreviation, e.g. ;email", text: $typedAbbreviation)
                .textFieldStyle(.roundedBorder)
            TextField("Replacement text (empty = run the trigger's actions)", text: $typedReplacement, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: AOMSpace.x2) {
                Toggle("Placeholders", isOn: $typedPlaceholders)
                    .help("Placeholders: {clipboard}, {date}, {time}, {cursor}, {arg:…}, {choice:…}")
                AOMInfoButton("Read {clipboard}, {date}, {time}, {cursor}, {arg:name}, {choice:name|A|B} and {optional:name} … {/optional} in the text; {{ and }} type braces", topic: "placeholders")
                Menu("Insert") {
                    ForEach([("Clipboard text", "{clipboard}"), ("Today (2026-11-21)", "{date}"), ("Date, your format", "{date:yyyy.MM.dd}"),
                             ("Time (14:05)", "{time}"), ("Cursor here", "{cursor}"), ("Ask for a field", "{arg:name}")], id: \.1) { title, token in
                        Button(title) { typedPlaceholders = true; typedReplacement += token }
                    }
                    // 7.5 (Codex F02): TextExpander's popup menu and optional section.
                    Divider()
                    Button("Choice (pick one; * marks the default)") {
                        typedPlaceholders = true
                        typedReplacement += "{choice:Delivery|*Courier|Visit}"
                    }
                    Button("Optional section (in by default)") {
                        typedPlaceholders = true
                        typedReplacement += (typedReplacement.isEmpty || typedReplacement.hasSuffix("\n") ? "" : "\n")
                            + "{optional:Signature}\n--\nYour name\n{/optional}"
                    }
                    Button("Optional section (left out by default)") {
                        typedPlaceholders = true
                        typedReplacement += (typedReplacement.isEmpty || typedReplacement.hasSuffix("\n") ? "" : "\n")
                            + "{optional:P.S.|off}\nP.S. \n{/optional}"
                    }
                }
                .fixedSize()
            }
            if typedPlaceholders {
                // 7.22: fields are asked in a small panel at the text cursor.
                Toggle("Ask fields at the text cursor", isOn: $snippetFormAtCaret)
                    .help("On: fill fields in a panel where you typed. Off: the launcher asks")
                    .onChange(of: snippetFormAtCaret) { _, on in SnippetCaretForm.isEnabled = on }
            }
            // 7.3: the snippet test — the same renderer as the expansion, nothing typed anywhere.
            if typedPlaceholders, !typedReplacement.isEmpty {
                let preview = PaletteSnippets.preview(text: typedReplacement, syntax: SnippetTemplate.currentSyntax)
                Group {
                    if let problem = preview.problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                    } else {
                        Text("Types: " + preview.text)
                    }
                }
                    .aomText(AOMFont.caption, preview.problem != nil ? AOMColor.dangerText : AOMColor.textGuide)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            AOMEditorNote(typedPlaceholders ? "Never expands in password fields. Fields, choices and optional sections are asked in the launcher, each name once; esc leaves your text as typed." : "Never expands in password fields.")
        }
    }

    private var canAddOtherTrigger: Bool {
        switch otherTriggerMode {
        case "scheduled":
            if scheduleKind == "interval" { return intervalMinutes >= 1 && intervalMinutes <= 1440 && (!restrictInterval || !selectedWeekdays.isEmpty) }
            if scheduleKind == "weekly" { return !selectedWeekdays.isEmpty }
            return true
        case "event":
            if systemEventKind == "hid" { return (1...65535).contains(hidVendor) && (1...65535).contains(hidProduct) && (0...65535).contains(hidPage) && (0...65535).contains(hidUsage) && hidMinimum <= hidMaximum }
            if systemEventKind == "midi" || BTTInputTriggerKinds.kind(for: systemEventKind) != nil {
                // "Any" (-1) and the Pitch Bend range 0–16383 are valid; the
                // model owns the rule, so the sheet and the monitor agree.
                guard case .systemEvent(let kind) = otherTriggerInput() else { return false }
                return TriggerValidation.systemProblem(for: kind) == nil
            }
            if ["batteryBelow", "batteryAbove"].contains(systemEventKind) { return (1...99).contains(eventNumber) }
            if systemEventKind == "file" { return TriggerSystemPaths.normalized(eventFilter) != nil }
            if systemEventKind == "screenText" {
                guard case .systemEvent(let kind) = otherTriggerInput() else { return false }
                return TriggerValidation.systemProblem(for: kind) == nil
            }
            if systemEventKind == "appLaunch" || systemEventKind == "appQuit" { return !systemEventAppID.isEmpty }
            return true
        default:
            return !namedTriggerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var namedTriggerField: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Name")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            TextField("Enter trigger name", text: $namedTriggerName)
                .textFieldStyle(.roundedBorder)
            AOMEditorNote("aom://trigger?name=… links ask before they run it (Run Once, Always Allow, Don't Run); Forget Link Permissions in the launcher resets the answers.")
        }
    }

    private func addTrigger() {
        if let trigger = makeTrigger() { add(trigger) }
    }

    private func add(_ trigger: Trigger) {
        if let type = trigger.actions.first?.actionType { ActionPickerStore().recordUse(type) }
        appState.addTrigger(trigger)
        onAdded(trigger)
        dismiss()
    }

    /// The automation as the sheet has it, added to nothing.
    private func makeTrigger() -> Trigger? {
        guard canAdd else { return nil }
        let input: TriggerInput
        switch category {
        case .trackpad:
            input = .trackpadGesture(selectedGesture)
        case .keyboard:
            if keyboardMode == "sequence" {
                input = .keySequence(sequenceStrokes)
            } else if keyboardMode == "typed" {
                input = .typedString(TypedStringSpec(abbreviation: typedAbbreviation.trimmingCharacters(in: .whitespacesAndNewlines),
                                                     replacement: typedReplacement,
                                                     syntax: typedPlaceholders ? SnippetTemplate.currentSyntax : nil))
            } else {
                guard let shortcut = recordedShortcut else { return nil }
                input = .keyboardShortcut(shortcut)
            }
        case .normalMouse:
            input = mouse.input
        case .drawings:
            input = .drawingPattern(drawingName)
        case .otherTriggers:
            input = otherTriggerInput()
        case .all:
            return nil
        }

        var trigger = Trigger(
            name: triggerName,
            input: input,
            appBundleID: appState.selectedActivationGroupID == nil ? appState.selectedAppTarget.bundleID : nil
        )
        trigger.activationGroupID = appState.selectedActivationGroupID
        if category == .normalMouse { trigger = mouse.applying(to: trigger) }
        if case .trackpadGesture(let gesture) = input {
            if gesture.isTrackpadScroll, trackpadModifiers != 0 { trigger.requiredModifiers = trackpadModifiers }
            if gesture.isLongTouch { trigger.longTouchDurationMs = longTouchMs }
        }
        if case .systemEvent(let kind) = input, kind.isAtATime { trigger.runsWhenMissed = runsWhenMissed }
        if case .drawingPattern = input {
            trigger.drawingSamples = drawingSamples
            trigger.drawingCertainty = drawingCertainty
            trigger.drawingIgnoreDirection = drawingIgnoreDirection
        }
        if keyboardMode == "sequence", category == .keyboard {
            trigger.sequenceMaxGapMs = sequenceGapMs
            trigger.sequenceHoldMs = sequenceHoldEnabled ? sequenceHoldMs : 0
        }
        return trigger
    }
}

struct TriggerEditorCommands: Commands {
    var body: some Commands {
        // 7.40.2: New Automation (⌘N) and Find… (⌘F) are the selected page's,
        // in `AOMPageCommands`; Automation and Workspace publish them.
        // Controls › Pause AOM and Window › Diagnostics Console / Touch
        // Visualizer (MainShell.swift); installed here because the app
        // already lists these commands.
        AOMShellCommandMenus()
    }
}

/// Preserve the last physical button while browsing wheel gestures. Only
/// the persisted scroll spec normalizes that button to zero.
struct MouseInputDraft {
    enum Family: String, CaseIterable {
        case press = "Press", drag = "Drag", scroll = "Scroll"

        var kinds: [MouseTriggerKind] {
            switch self {
            case .press: return [.click, .doubleClick, .tripleClick, .longPress]
            case .drag: return [.dragUp, .dragDown, .dragLeft, .dragRight]
            case .scroll: return [.scrollUp, .scrollDown, .scrollLeft, .scrollRight]
            }
        }
    }

    var button = 2
    var kind: MouseTriggerKind = .click
    var modifiers: UInt = 0
    var exactWithoutKeys = false

    init() {}

    init?(trigger: Trigger) {
        let spec: MouseTriggerSpec
        switch trigger.input {
        case .mouseButton(let legacy): spec = MouseTriggerSpec(legacy: legacy)
        case .mouse(let value): spec = value
        default: return nil
        }
        if !spec.kind.isScroll { button = spec.button }
        kind = spec.kind
        modifiers = trigger.requiredModifiers ?? 0
        exactWithoutKeys = trigger.requiredModifiers == 0
    }

    var family: Family {
        get { kind.isScroll ? .scroll : (kind.isDrag ? .drag : .press) }
        set {
            guard newValue != family else { return }
            let index = family.kinds.firstIndex(of: kind) ?? 0
            kind = newValue.kinds[newValue == .press || family == .press ? 0 : index]
        }
    }

    var input: TriggerInput {
        if kind == .click, let legacy = MouseButton.from(cgButton: Int64(button)) { return .mouseButton(legacy) }
        return .mouse(MouseTriggerSpec(button: button, kind: kind))
    }

    var requiredModifiers: UInt? { modifiers == 0 && !exactWithoutKeys ? nil : modifiers }
    var problem: String? { TriggerValidation.problem(for: input, requiredModifiers: requiredModifiers) }

    static let modifierChoices: [(String, NSEvent.ModifierFlags, String)] = [
        ("⌃", .control, "Control"), ("⌥", .option, "Option"), ("⇧", .shift, "Shift"),
        ("⌘", .command, "Command"), ("fn", .function, "Function")]

    var summary: String {
        guard modifiers != 0 else { return input.displayName }
        let keys = Self.modifierChoices.compactMap { choice in
            modifiers & choice.1.rawValue == 0 ? nil : choice.0
        }.joined()
        return "\(keys) \(input.displayName)"
    }

    func applying(to trigger: Trigger) -> Trigger {
        var result = trigger
        result.input = input
        result.requiredModifiers = requiredModifiers
        return result
    }
}

struct EditMouseInputSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var id: AutomationEditorID
    @State private var original: Trigger
    @State private var draft: MouseInputDraft
    @State private var learning = false

    init(id: AutomationEditorID, trigger: Trigger, draft: MouseInputDraft) {
        _id = State(initialValue: id)
        _original = State(initialValue: trigger)
        _draft = State(initialValue: draft)
    }

    var body: some View {
        let latest = id.latest(in: appState.currentPreset)
        let changed = latest?.input != original.input || latest?.requiredModifiers != original.requiredModifiers
        let unchanged = draft.input == original.input && draft.requiredModifiers == original.requiredModifiers
        let problem = latest.flatMap { TriggerValidation.problem(for: draft.applying(to: $0)) }
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Text("Edit Mouse Input").font(AOMFont.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
            MouseTriggerEditor(draft: $draft, recordingExtraButton: $learning)
            if changed {
                AOMEditorNote("The original input changed. Close and reopen the editor.", tone: .warning)
            } else if draft.problem == nil, let problem {
                AOMEditorNote(problem, tone: .warning)
            }
            AOMDivider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let current = id.latest(in: appState.currentPreset),
                          current.input == original.input, current.requiredModifiers == original.requiredModifiers else { return }
                    let updated = draft.applying(to: current)
                    guard TriggerValidation.problem(for: updated) == nil else { return }
                    appState.updateTrigger(updated)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .aomPrimaryButton()
                .disabled(learning || changed || problem != nil || unchanged)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: AOMEditorSize.triggerSheet)
    }
}

struct MouseTriggerEditor: View {
    @Binding var draft: MouseInputDraft
    @Binding var recordingExtraButton: Bool
    @State private var globalButtonRecorder: Any?
    @State private var localButtonRecorder: Any?

    private func stopButtonRecorder() {
        if let monitor = globalButtonRecorder { NSEvent.removeMonitor(monitor) }
        if let monitor = localButtonRecorder { NSEvent.removeMonitor(monitor) }
        globalButtonRecorder = nil
        localButtonRecorder = nil
        recordingExtraButton = false
    }

    private func acceptExtraButton(_ number: Int) {
        guard recordingExtraButton, (2...MouseTriggerSpec.maxButton).contains(number) else { return }
        draft.button = number
        stopButtonRecorder()
    }

    private func startButtonRecorder() {
        stopButtonRecorder()
        recordingExtraButton = true
        globalButtonRecorder = NSEvent.addGlobalMonitorForEvents(matching: [.otherMouseDown]) { event in
            DispatchQueue.main.async { acceptExtraButton(event.buttonNumber) }
        }
        localButtonRecorder = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown]) { event in
            DispatchQueue.main.async { acceptExtraButton(event.buttonNumber) }
            return event // Never consume the user's original mouse input.
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            AOMSegmented("Mouse gesture", selection: $draft.family, MouseInputDraft.Family.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            .labelsHidden()
            AOMSegmented("Gesture", selection: $draft.kind) {
                ForEach(draft.family.kinds) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .labelsHidden()
            if !draft.kind.isScroll {
                HStack {
                    AOMPopUp("Button", selection: $draft.button) {
                        ForEach(MouseTriggerSpec.pickerButtons, id: \.self) {
                            Text(MouseTriggerSpec.buttonName($0)).tag($0)
                        }
                    }
                    .disabled(recordingExtraButton)
                    Button(recordingExtraButton ? "Cancel Capture" : "Learn Button") {
                        if recordingExtraButton { stopButtonRecorder() }
                        else { startButtonRecorder() }
                    }
                    .help("Press a middle or extra mouse button to identify it")
                }
                if recordingExtraButton {
                    Text("Press the middle button or a side button (3–32).")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                }
            }
            AOMDivider()
            RequiredModifierToggles(modifiers: $draft.modifiers)
            if draft.modifiers == 0, draft.problem == nil {
                Toggle("Only when no modifier keys are held", isOn: $draft.exactWithoutKeys)
            }
            if let problem = draft.problem {
                AOMEditorNote(problem, tone: .warning)
            } else {
                Label(draft.summary, systemImage: "computermouse")
                    .font(AOMFont.headline)
            }
        }
        .onChange(of: draft.family) { _, _ in stopButtonRecorder() }
        .onDisappear { stopButtonRecorder() }
    }
}

/// ⌃ ⌥ ⇧ ⌘ fn toggle row bound to a raw `NSEvent.ModifierFlags` mask.
struct RequiredModifierToggles: View {
    @Binding var modifiers: UInt
    var body: some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            Text("Required modifiers").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            ForEach(MouseInputDraft.modifierChoices, id: \.0) { label, flag, name in
                Toggle(label, isOn: Binding(
                    get: { modifiers & flag.rawValue != 0 },
                    set: { on in if on { modifiers |= flag.rawValue } else { modifiers &= ~flag.rawValue } }))
                    .toggleStyle(.button)
                    .accessibilityLabel(name)
                    .help(name)
            }
        }
    }
}
