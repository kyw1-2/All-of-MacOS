import AOMCore
import AppKit
import SwiftUI

// 9.4 (U15, "소리 선"): each app that plays has a line, and the line ends at the
// output its sound goes to. The straight part is the volume; the end can be
// pulled to another output. Nothing here is a box or an arrow: 9.0 took those
// away because they read as a wiring diagram.

/// Which apps have a line and which outputs a card. Pure.
struct AudioSoundLinesPlan: Equatable {
    struct Card: Equatable, Identifiable {
        let uid: String
        let device: AudioOutputDevice?
        let name: String
        let isSystem: Bool
        /// The names of the apps whose lines end here.
        var apps: [String] = []
        var id: String { uid }
        /// One that no line ends at is a single row.
        var isLarge: Bool { isSystem || !apps.isEmpty }
    }

    /// More lines than this and none can be followed.
    static let most = 8
    /// The card of the Mac's own output while macOS names none.
    static let systemUID = "system"

    var lines: [AppAudioState] = []
    var quiet: [AppAudioState] = []
    var cards: [Card] = []
    /// Where each line ends, by the app's row.
    var ends: [String: String] = [:]

    /// `opensQuiet`: the quiet ones have lines as well, as far as there is room.
    init(apps: [AppAudioState], directory: AudioWorkspaceDirectory, selected: String?, opensQuiet: Bool, savedNames: [String: String] = [:]) {
        let isLoud = { (app: AppAudioState) in app.isPlaying || (!app.bundleID.isEmpty && app.bundleID == selected) }
        let loud = apps.filter(isLoud), rest = apps.filter { !isLoud($0) }
        lines = Array(loud.prefix(Self.most))
        quiet = Array(loud.dropFirst(Self.most)) + rest
        // Nobody plays: the page isn't left with one folded row.
        if opensQuiet || !apps.contains(where: \.isPlaying) {
            let room = Self.most - lines.count
            lines += quiet.prefix(room)
            quiet = Array(quiet.dropFirst(room))
        }
        let system = directory.current?.uid ?? Self.systemUID
        cards = [Card(uid: system, device: directory.current, name: directory.current.map(directory.name) ?? "No output", isSystem: true)]
        cards += directory.devices.filter { $0.uid != system }.map { Card(uid: $0.uid, device: $0, name: directory.name($0), isSystem: false) }
        for app in lines {
            let end = app.outputDeviceUID.flatMap { $0.isEmpty ? nil : $0 } ?? system
            ends[app.id] = end
            if let index = cards.firstIndex(where: { $0.uid == end }) {
                cards[index].apps.append(app.name)
            } else {
                // A saved output that isn't connected keeps its place.
                cards.append(Card(uid: end, device: nil, name: savedNames[end] ?? "Saved output", isSystem: false, apps: [app.name]))
            }
        }
        // The ones lines end at stand before the ones they don't.
        cards = cards.filter(\.isLarge) + cards.filter { !$0.isLarge }
    }

    /// Where an app's sound goes, in words. `isKept`: only the choice, no sound goes there now.
    static func words(_ route: AudioWorkspaceDirectory.Route, system: String?, isKept: Bool) -> String {
        guard !route.missing else { return "Its output isn't connected" }
        let name = route.uid == nil ? system ?? "the Mac's output" : route.label
        return isKept ? "Kept: \(name)" : "To \(name)"
    }

    /// The card one further up or down, for ⌥↑ and ⌥↓, past those that can't
    /// be chosen now. Onto the Mac's own output it always can.
    func neighbour(of app: AppAudioState, by step: Int, where canTake: (AudioOutputDevice) -> Bool = { _ in true }) -> Card? {
        guard let end = ends[app.id], var index = cards.firstIndex(where: { $0.uid == end }) else { return nil }
        repeat { index += step } while cards.indices.contains(index) && !(cards[index].device.map { cards[index].isSystem || canTake($0) } ?? false)
        return cards.indices.contains(index) ? cards[index] : nil
    }
}

/// The line itself. Pure.
enum AudioSoundLineShape {
    /// How thick it is: what is sent, not what is played.
    static func width(volume: Double) -> CGFloat { 1.5 + CGFloat(min(AOMVolumeScale.shown(volume), 1)) * 3.5 }

    /// The chosen line stands out. One that is only kept (mixing is off, or
    /// the app isn't playing) is thin and dotted: no sound goes along it.
    static func stroke(volume: Double, isKept: Bool, isSelected: Bool) -> StrokeStyle {
        let own = isKept ? 1.5 : width(volume: volume)
        return StrokeStyle(lineWidth: own + (isSelected ? 1 : 0), lineCap: .round, lineJoin: .round, dash: isKept ? [1, 5] : [])
    }

    private static func curve(_ from: CGPoint, _ to: CGPoint, _ t: CGFloat) -> CGPoint {
        let middle = (from.x + to.x) / 2, u = 1 - t
        // A cubic whose handles are level: it leaves and arrives straight.
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * from.x + (b + c) * middle + d * to.x, y: (a + b) * from.y + (c + d) * to.y)
    }

    /// `level` 0…1 makes it swing like a string, still at both ends.
    static func path(from: CGPoint, to: CGPoint, level: Double = 0, phase: Double = 0) -> Path {
        let count = level > 0.01 ? 48 : 24
        return Path { path in
            path.move(to: from)
            for step in 1...count {
                let t = CGFloat(step) / CGFloat(count)
                var point = curve(from, to, t)
                if level > 0.01 {
                    point.y += CGFloat(sin(Double(t) * .pi) * sin(Double(t) * .pi * 5 - phase) * min(level, 1)) * 7
                }
                path.addLine(to: point)
            }
        }
    }

    /// Muted: the line is broken in its middle.
    static func broken(_ path: Path) -> Path {
        var both = path.trimmedPath(from: 0, to: 0.4)
        both.addPath(path.trimmedPath(from: 0.6, to: 1))
        return both
    }
}

private struct AudioSoundLineAnchors: PreferenceKey {
    struct Value: Equatable {
        var lines: [String: Anchor<CGRect>] = [:]
        var cards: [String: Anchor<CGRect>] = [:]
    }
    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.lines.merge(next.lines) { $1 }
        value.cards.merge(next.cards) { $1 }
    }
}

struct AudioSoundLines: View {
    let apps: [AppAudioState]
    @Binding var selected: String?
    let inspectorShown: Bool
    let showsMeters: Bool
    let showList: () -> Void

    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.aomReduceMotion) private var reduceMotion
    @State private var opensQuiet = false
    /// The output under the pointer: the lines to the others step back.
    @State private var pointed: String?
    /// A line's end on its way to another output.
    @State private var pull: Pull?

    private struct Pull: Equatable {
        let app: String
        var point: CGPoint
        var over: String?
    }

    /// Icons, the straight part, the bend and the cards.
    static let minimumWidth = AOMFeatureSize.lineIcon + AOMSpace.x3 + AOMFeatureSize.lineSlider + AOMFeatureSize.lineBend + AOMFeatureSize.outputCard

    var body: some View {
        let plan = plan
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    ForEach(plan.lines) { app in
                        AudioSoundLineRow(app: app, isSelected: selected == app.bundleID, inspectorShown: inspectorShown,
                                          onSelect: { selected = app.bundleID },
                                          onMove: { move(app, by: $0, plan: plan) })
                            .id(app.id + ":" + app.bundleID)
                    }
                    if !plan.quiet.isEmpty { quietRow(plan) }
                }
                .frame(width: AOMFeatureSize.lineIcon + AOMSpace.x3 + AOMFeatureSize.lineSlider, alignment: .leading)
                Spacer(minLength: AOMFeatureSize.lineBend)
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    ForEach(plan.cards) { card in
                        AudioOutputCard(card: card, isTarget: pull?.over == card.uid)
                            .onHover { inside in
                                if inside { pointed = card.uid } else if pointed == card.uid { pointed = nil }
                            }
                            .anchorPreference(key: AudioSoundLineAnchors.self, value: .bounds) { .init(cards: [card.uid: $0]) }
                    }
                }
                .frame(width: AOMFeatureSize.outputCard)
            }
            .overlayPreferenceValue(AudioSoundLineAnchors.self) { anchors in
                GeometryReader { proxy in
                    let ends = ends(plan, anchors, proxy)
                    ZStack(alignment: .topLeading) {
                        drawing(plan, ends).allowsHitTesting(false).accessibilityHidden(true)
                        ForEach(plan.lines) { app in
                            if let line = ends[app.id] { grip(app, line, plan: plan, cards: anchors.cards.mapValues { proxy[$0] }) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, AOMSpace.x1)
        .animation(reduceMotion ? nil : AOMMotion.standard, value: plan.ends)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("audio.lines", ["lines": plan.lines.count, "quiet": plan.quiet.count, "outputs": plan.cards.count,
                                           "used": plan.cards.filter(\.isLarge).count])
#endif
    }

    private var plan: AudioSoundLinesPlan {
        let names = Dictionary(SoundOutputOrderService.shared.rows.map { ($0.uid, $0.name) }, uniquingKeysWith: { first, _ in first })
        return AudioSoundLinesPlan(apps: apps, directory: outputs.directory, selected: selected, opensQuiet: opensQuiet, savedNames: names)
    }

    private func display(_ app: AppAudioState) -> AudioMixPresentation {
        outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
    }

    // MARK: Where the lines go

    private struct Line: Equatable {
        var from: CGPoint
        var to: CGPoint
    }

    /// Several lines at one card stand apart, in the order of their rows, so
    /// that they don't cross.
    private func ends(_ plan: AudioSoundLinesPlan, _ anchors: AudioSoundLineAnchors.Value, _ proxy: GeometryProxy) -> [String: Line] {
        var found: [String: Line] = [:]
        for card in plan.cards {
            guard let frame = anchors.cards[card.uid].map({ proxy[$0] }) else { continue }
            let here = plan.lines.filter { plan.ends[$0.id] == card.uid }
            for (index, app) in here.enumerated() {
                guard let slider = anchors.lines[app.id].map({ proxy[$0] }) else { continue }
                let part = CGFloat(index + 1) / CGFloat(here.count + 1)
                var line = Line(from: CGPoint(x: slider.maxX, y: slider.midY), to: CGPoint(x: frame.minX - AOMSpace.x1, y: frame.minY + frame.height * part))
                if let pull, pull.app == app.id { line.to = pull.point }
                found[app.id] = line
            }
        }
        return found
    }

    /// Moves only while it is on screen and something sounds.
    private func drawing(_ plan: AudioSoundLinesPlan, _ ends: [String: Line]) -> some View {
        let sounding = showsMeters && !reduceMotion && !PresetManager.isUIPreview && plan.lines.contains { display($0).showsMeter }
        return TimelineView(.animation(minimumInterval: 1 / 15, paused: !sounding)) { time in
            Canvas { context, _ in
                for app in plan.lines {
                    guard let line = ends[app.id] else { continue }
                    draw(app, line, isBack: pointed.map { $0 != plan.ends[app.id] } ?? false, at: time.date, in: context,
                         isOther: selected != nil && selected != app.bundleID && plan.lines.contains { $0.bundleID == selected })
                }
            }
        }
    }

    private func draw(_ app: AppAudioState, _ line: Line, isBack: Bool, at time: Date, in context: GraphicsContext, isOther: Bool) {
        let mix = display(app), volume = Double(min(max(app.gain, 0), 1)) * Double(app.overdrive)
        let isOn = mix.effectMode == .applied && !app.muted, isSelected = selected == app.bundleID
        // A preview has no sound: one frame of it, the same each time.
        let level = !mix.showsMeter || reduceMotion ? 0 : PresetManager.isUIPreview ? 0.62 : Double(service.meters.reading(for: app).level)
        let phase = PresetManager.isUIPreview ? 1 : time.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) * 9
        var path = AudioSoundLineShape.path(from: line.from, to: line.to, level: level, phase: phase)
        if app.muted { path = AudioSoundLineShape.broken(path) }
        let color = isOn && mix.showsPlayback ? AOMColor.accent : isOn ? AOMColor.strongLine : AOMColor.openTick
        var context = context
        context.opacity = isBack ? 0.25 : isOther ? 0.6 : 1
        context.stroke(path, with: .color(color), style: AudioSoundLineShape.stroke(volume: volume, isKept: mix.effectMode != .applied, isSelected: isSelected))
    }

    // MARK: Another output

    private func grip(_ app: AppAudioState, _ line: Line, plan: AudioSoundLinesPlan, cards: [String: CGRect]) -> some View {
        let mix = display(app)
        return Circle()
            .fill(pull?.app == app.id ? AOMColor.accent : AOMColor.object)
            .overlay(Circle().strokeBorder(mix.showsPlayback ? AOMColor.accent : AOMColor.strongLine, lineWidth: 2))
            .frame(width: AOMFeatureSize.curveHandle, height: AOMFeatureSize.curveHandle)
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .contentShape(Circle())
            .position(line.to)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .local)
                .onChanged { drag in
                    guard mix.canEdit else { return }
                    // The nearest card once the pointer is by them.
                    let near = cards.filter { drag.location.x > $0.value.minX - AOMFeatureSize.lineBend / 2 }
                        .min { distance(drag.location, $0.value) < distance(drag.location, $1.value) }?.key
                    pull = Pull(app: app.id, point: drag.location, over: near)
                }
                .onEnded { _ in
                    let over = pull?.over
                    pull = nil
                    if let card = plan.cards.first(where: { $0.uid == over }), over != plan.ends[app.id] { send(app, to: card) }
                })
            .help(mix.canEdit ? "Drag to another output" : "Turn mixing on to choose an output")
            .accessibilityHidden(true)
    }

    private func distance(_ point: CGPoint, _ frame: CGRect) -> CGFloat { max(frame.minY - point.y, point.y - frame.maxY, 0) }

    private func move(_ app: AppAudioState, by step: Int, plan: AudioSoundLinesPlan) {
        guard display(app).canEdit, let card = plan.neighbour(of: app, by: step, where: {
            outputs.directory.canTake($0, airPlayEffects: service.airPlayProcessingEnabled)
        }) else { return }
        send(app, to: card)
    }

    /// Onto the Mac's own output it follows that one from now on; onto any
    /// other it stays there.
    private func send(_ app: AppAudioState, to card: AudioSoundLinesPlan.Card) {
        guard card.isSystem || card.device != nil else {
            toast.show("“\(card.name)” isn't connected. Connect it, or choose another output.", tone: .info)
            return
        }
        AudioAppRouting.set(card.isSystem ? nil : card.device, for: app, service: service, directory: outputs.directory, toast: toast)
    }

    // MARK: Quiet apps

    /// 9.6.2: with more than eight that play, the others were called quiet.
    static func foldedWords(_ apps: [AppAudioState]) -> String {
        let playing = apps.filter(\.isPlaying).count, quiet = apps.count - playing
        return [playing > 0 ? "\(playing) more playing" : nil, quiet > 0 ? "\(quiet) quiet app\(quiet == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func quietRow(_ plan: AudioSoundLinesPlan) -> some View {
        let names = plan.quiet.map(\.name).joined(separator: ", ")
        // With eight lines there is no room: the list has them all.
        let isFull = plan.lines.count >= AudioSoundLinesPlan.most
        return Button {
            if isFull { showList() } else { opensQuiet = true }
        } label: {
            HStack(spacing: AOMSpace.x2) {
                HStack(spacing: -AOMSpace.x1) {
                    ForEach(plan.quiet.prefix(4)) { AudioIdentityIcon(app: $0, size: AOMIcon.row) }
                }
                Text(Self.foldedWords(plan.quiet))
                    .aomText(AOMFont.body, AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                Text(isFull ? "Show as List" : "Show").aomText(AOMFont.callout, AOMColor.textGuide)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help(names)
        .accessibilityHint(names)
    }
}

// MARK: - One app

private struct AudioSoundLineRow: View {
    let app: AppAudioState
    let isSelected: Bool
    let inspectorShown: Bool
    let onSelect: () -> Void
    let onMove: (Int) -> Void

    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.undoManager) private var undoManager
    @State private var volume: Double
    @State private var showsEffects = false

    init(app: AppAudioState, isSelected: Bool, inspectorShown: Bool, onSelect: @escaping () -> Void, onMove: @escaping (Int) -> Void) {
        self.app = app
        self.isSelected = isSelected
        self.inspectorShown = inspectorShown
        self.onSelect = onSelect
        self.onMove = onMove
        _volume = State(initialValue: Self.gain(app))
    }

    private static func gain(_ app: AppAudioState) -> Double { Double(min(max(app.gain, 0), 1)) * Double(app.overdrive) }

    var body: some View {
        let mix = outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
        let until = mix.activeMuteEnd(muted: app.muted, deadline: service.timedMuteEnds[app.bundleID])
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            Button(action: onSelect) { AudioIdentityIcon(app: app, size: AOMFeatureSize.lineIcon) }
                .buttonStyle(.plain)
                .help("Select \(app.name)")
                .accessibilityLabel("Select \(app.name)")
                .accessibilityAddTraits(.aomSelected(isSelected))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: AOMSpace.x1) {
                    Text(app.name).font(AOMFont.headline).foregroundStyle(isSelected ? AOMColor.accent : AOMColor.text)
                        .lineLimit(1).truncationMode(.middle).help(app.name)
                    if service.isFavorite(app.bundleID) {
                        Image(systemName: "star.fill").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).accessibilityLabel("Favorite")
                    }
                    Spacer(minLength: AOMSpace.x1)
                    Text("\(AOMVolumeScale.percent(volume))%").aomText(AOMFont.callout.weight(.semibold).monospacedDigit(), AOMColor.text).fixedSize()
                    Text(AOMVolumeScale.decibels(volume)).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).fixedSize()
                    MuteButton(symbol: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", muted: app.muted && mix.effectMode == .applied) {
                        _ = service.toggleMute(bundleID: app.bundleID)
                    }
                    .disabled(!mix.canEdit)
                    .help(app.muted ? "Unmute" : "Mute")
                    .accessibilityLabel(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
                }
                AudioSoundLineSlider(volume: Binding(get: { volume }, set: set), isMuted: app.muted, isApplied: mix.effectMode == .applied, onMove: onMove)
                    .frame(height: AOMIcon.hitArea)
                    .disabled(!mix.canEdit)
                    .accessibilityLabel("Volume for \(app.name)")
                    .accessibilityValue(mix.volumeValue("\(AOMVolumeScale.percent(volume))%, \(AOMVolumeScale.decibels(volume))"))
                    .accessibilityHint("Option and an up or down arrow send it to another output. Now \(outputs.route(for: app).detail).")
                    .anchorPreference(key: AudioSoundLineAnchors.self, value: .bounds) { .init(lines: [app.id: $0]) }
                HStack(spacing: AOMSpace.x2) {
                    if service.soundEnabled, mix.status != .applied || until != nil || app.muted {
                        AudioAppStatusLabel(app: app, mix: mix, timedMute: until != nil).fixedSize()
                    }
                    // The chosen one has the menu for it instead.
                    if !isSelected {
                        let directory = outputs.directory
                        Text(AudioSoundLinesPlan.words(outputs.route(for: app), system: directory.current.map { directory.name($0) }, isKept: mix.effectMode != .applied))
                            .aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                    }
                }
                if isSelected { more(mix) }
            }
            .frame(width: AOMFeatureSize.lineSlider)
        }
        // Grey while mixing is off, as in the list.
        .saturation(service.soundEnabled ? 1 : 0)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onSelect() })
        .contextMenu { AudioAppMenuItems(app: app, mix: mix, service: service, toast: toast, undoManager: undoManager) }
        .onChange(of: app.gain) { _, _ in volume = Self.gain(app) }
        .onChange(of: app.overdrive) { _, _ in volume = Self.gain(app) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(app.name)
    }

    /// The chosen app's line has the rest under it.
    private func more(_ mix: AudioMixPresentation) -> some View {
        HStack(spacing: AOMSpace.x1) {
            AudioAppRouteMenu(app: app, compact: true)
            Spacer(minLength: AOMSpace.x1)
            MagicBoostButton(isOn: app.magicBoost, label: "Magic Boost for \(app.name)", savedOnly: mix.effectMode != .applied) {
                service.toggleMagicBoost(bundleID: app.bundleID)
            }
            .disabled(!mix.canEdit)
            if !inspectorShown {
                Button("Effects") { showsEffects = true }
                    .buttonStyle(AOMSoftButtonStyle())
                    .controlSize(.small)
                    .disabled(!mix.canInspect)
                    .help("Boost, balance and equalizer for \(app.name)")
                    .aomPopover(isPresented: $showsEffects) {
                        VStack(alignment: .leading, spacing: AOMSpace.x2) {
                            Text(app.name).font(AOMFont.headline).lineLimit(1)
                            ApplicationAudioEffects(app: app, stacked: true)
                        }
                        .padding(AOMSpace.x3)
                        .frame(width: AOMSize.inspectorIdeal + AOMSpace.x3 * 2)
                    }
            }
        }
        .frame(minHeight: AOMIcon.hitArea)
    }

    private func set(_ value: Double) {
        guard service.soundEnabled else { return }
        onSelect()
        volume = AOMVolumeScale.stored(value)
        service.setVolume(value, bundleID: app.bundleID)
    }
}

/// The straight part of a line: thick up to where the volume is, thin after it.
private struct AudioSoundLineSlider: View {
    @Binding var volume: Double
    let isMuted: Bool
    let isApplied: Bool
    let onMove: (Int) -> Void
    @State private var dragStart: Double?
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, x = width * AOMVolumeScale.position(for: volume)
            ZStack(alignment: .leading) {
                Capsule().fill(AOMColor.openTick).frame(height: AudioSoundLineShape.width(volume: volume))
                Capsule().fill(isMuted || !isApplied ? AOMColor.openTick : AOMColor.accent).frame(width: max(x, 0), height: 6)
                // 100 %, at the same place on every line.
                Capsule().fill(AOMColor.strongLine).frame(width: 2, height: 14).offset(x: width * AOMVolumeScale.position(for: 1) - 1)
                Circle()
                    .fill(isEnabled ? Color.white : AOMColor.openTick)
                    .shadow(color: .black.opacity(isEnabled ? 0.22 : 0), radius: 2, y: 1)
                    .frame(width: 16, height: 16)
                    .offset(x: min(max(x - 8, 0), width - 16))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard isEnabled else { return }
                    let start = dragStart ?? volume
                    dragStart = start
                    let next = AOMVolumeScale.dragged(from: start, to: drag.location.x / max(1, width))
                    if (volume < 1) != (next < 1) { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                    volume = next
                }
                .onEnded { _ in dragStart = nil })
        }
        .focusable(isEnabled)
        .focusEffectDisabled()
        .focused($isFocused)
        .aomFocusRing(isFocused, radius: AOMRadius.control)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            guard isEnabled else { return .ignored }
            let isUp = press.key == .upArrow || press.key == .rightArrow
            if press.modifiers.contains(.option), press.key == .upArrow || press.key == .downArrow {
                if press.phase == .down { onMove(isUp ? -1 : 1) }
            } else {
                volume = AOMVolumeScale.stepped(volume, up: isUp)
            }
            return .handled
        }
        .help("← and → change the volume, ⌥↑ and ⌥↓ the output. A drag stops at 100% once.")
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction {
            case .increment: volume = AOMVolumeScale.stepped(volume, up: true)
            case .decrement: volume = AOMVolumeScale.stepped(volume, up: false)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Previous Output") { onMove(-1) }
        .accessibilityAction(named: "Next Output") { onMove(1) }
    }
}

// MARK: - One output

private struct AudioOutputCard: View {
    let card: AudioSoundLinesPlan.Card
    /// A line's end is over it.
    let isTarget: Bool
    @EnvironmentObject private var toast: AOMToastModel

    var body: some View {
        Group {
            if card.isSystem {
                AudioMasterLine(card: true)
            } else if card.isLarge {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    title(font: AOMFont.section)
                    Text(card.device == nil ? "Not connected. macOS plays \(card.apps.joined(separator: ", ")) for now."
                         : card.apps.joined(separator: ", "))
                        .aomText(AOMFont.callout, card.device == nil ? AOMColor.warningText : AOMColor.textGuide)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if card.device != nil { useButton }
                }
                .padding(AOMSpace.x3)
                .frame(maxWidth: .infinity, minHeight: AOMFeatureSize.outputCardHeight, alignment: .topLeading)
            } else {
                HStack(spacing: AOMSpace.x2) {
                    title(font: AOMFont.body)
                    Spacer(minLength: AOMSpace.x1)
                    useButton
                }
                .padding(.horizontal, AOMSpace.x3)
                .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard)
            }
        }
        .aomObjectCard()
        .aomDropTarget(isTarget, radius: AOMRadius.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.name)
    }

    private func title(font: Font) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: AudioOutputSymbol.symbol(for: card.name)).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
            Text(card.name).foregroundStyle(AOMColor.text).lineLimit(1).truncationMode(.middle).help(card.name)
        }
        .font(font)
    }

    private var useButton: some View {
        Button("Use for This Mac") {
            guard !PresetManager.isUIPreview, let device = card.device else { return }
            AudioOutputService.shared.select(name: device.name, uid: device.uid) { ok in
                if !ok { toast.show("Couldn't switch to \(card.name). Reconnect it, or choose another output.", tone: .warning) }
            }
        }
        .buttonStyle(AOMSoftButtonStyle())
        .controlSize(.small)
        .help("Makes \(card.name) the Mac's output. Apps with a saved output keep theirs.")
    }
}
