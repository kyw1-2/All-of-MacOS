import AOMCore
import SwiftUI

/// Reusable samples: one-handed paths are shown as native lightweight thumbnails.
enum DrawingPatternLibrary {
    struct Template: Identifiable {
        let name: String
        let samples: [DrawingPoint]
        var id: String { name }
    }
    private static func line(_ vertices: [(Double,Double)]) -> [DrawingPoint] {
        zip(vertices, vertices.dropFirst()).flatMap { a, b in
            (0..<10).map { index in
                let t = Double(index) / 10
                return DrawingPoint(x: a.0 + (b.0-a.0)*t, y: a.1 + (b.1-a.1)*t)
            }
        } + [DrawingPoint(x: vertices.last?.0 ?? 0, y: vertices.last?.1 ?? 0)]
    }
    static let templates: [Template] = [
        Template(name: "Left", samples: line([(0.88,0.5),(0.12,0.5)])),
        Template(name: "Right", samples: line([(0.12,0.5),(0.88,0.5)])),
        Template(name: "Up", samples: line([(0.5,0.88),(0.5,0.12)])),
        Template(name: "Down", samples: line([(0.5,0.12),(0.5,0.88)])),
        Template(name: "L", samples: line([(0.25,0.15),(0.25,0.82),(0.83,0.82)])),
        Template(name: "Z", samples: line([(0.15,0.2),(0.82,0.2),(0.15,0.8),(0.82,0.8)])),
        Template(name: "M", samples: line([(0.12,0.84),(0.12,0.18),(0.5,0.58),(0.85,0.18),(0.85,0.84)])),
        Template(name: "Check", samples: line([(0.16,0.53),(0.40,0.78),(0.84,0.20)])),
        Template(name: "Circle", samples: (0..<49).map { i in
            let a = -Double.pi/2 + Double(i) * Double.pi * 2 / 48
            return DrawingPoint(x: 0.5+0.38*cos(a), y: 0.5+0.38*sin(a))
        }),
        Template(name: "Rectangle", samples: line([(0.18,0.18),(0.82,0.18),(0.82,0.82),(0.18,0.82),(0.18,0.18)]))
    ]
}

/// Path begins at the first point; direction remains important (Left != Right).
struct DrawingStrokePreview: View {
    let sample: [DrawingPoint]
    var tint: Color = .accentColor
    var body: some View {
        Canvas { context, size in
            guard sample.count >= 2 else { return }
            var path = Path()
            let points = sample.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            path.move(to: points[0])
            points.dropFirst().forEach { path.addLine(to: $0) }
            context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            let start = CGRect(x: points[0].x-4, y: points[0].y-4, width: 8, height: 8)
            context.fill(Path(ellipseIn: start), with: .color(.green))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).strokeBorder(.secondary.opacity(0.25)))
    }
}

struct DrawingStrokePad: View {
    let onComplete: ([DrawingPoint]) -> Void
    @State private var current = DrawingStroke()
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                Path { path in
                    path.move(to: CGPoint(x: geometry.size.width / 2, y: 0))
                    path.addLine(to: CGPoint(x: geometry.size.width / 2, y: geometry.size.height))
                    path.move(to: CGPoint(x: 0, y: geometry.size.height / 2))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height / 2))
                }.stroke(.secondary.opacity(0.13), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                if current.points.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "pencil.tip.crop.circle").font(AOMFont.hero.weight(.regular))
                        Text("Draw a single continuous stroke").font(AOMFont.callout)
                    }.foregroundStyle(.aomGuide)
                }
                DrawingStrokePreview(sample: current.points)
                    .opacity(current.points.isEmpty ? 0 : 1)
                    .allowsHitTesting(false)
                    .padding(2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { current.add(Self.place($0.location, in: geometry.size)) }
                .onEnded { event in
                    current.end(at: Self.place(event.location, in: geometry.size))
                    let sample = Self.drawn(current.points, in: geometry.size)
                    current = DrawingStroke()
                    onComplete(sample)
                })
        }
        .accessibilityLabel("Draw a gesture by dragging here")
    }

    /// What `DrawingStrokePreview` keeps free round a stroke (12) and the pad
    /// round it (2). 9.3.1: the line ran up to 14 points beside the pointer.
    private static let margin: CGFloat = 14

    /// The pad without its margin.
    private static func room(_ size: CGSize) -> CGSize {
        CGSize(width: max(1, size.width - margin * 2), height: max(1, size.height - margin * 2))
    }

    /// As shares of the pad, which is how a stroke is drawn on it.
    private static func place(_ point: CGPoint, in size: CGSize) -> DrawingPoint {
        let room = room(size)
        return DrawingPoint(x: max(0, min(1, Double((point.x - margin) / room.width))),
                            y: max(0, min(1, Double((point.y - margin) / room.height))))
    }

    /// The stroke as it was drawn. 9.3.1: the shares themselves were kept, so
    /// on a pad three times as wide as high a circle became a tall ellipse,
    /// and the circle drawn on the screen later never matched it.
    static func drawn(_ points: [DrawingPoint], in size: CGSize) -> [DrawingPoint] {
        let room = room(size)
        return points.map { DrawingPoint(x: $0.x * Double(room.width), y: $0.y * Double(room.height)) }
    }
}

struct DrawingPatternComposer: View {
    @Binding var name: String
    @Binding var samples: [[DrawingPoint]]
    @Binding var certainty: Double
    @Binding var ignoreDirection: Bool
    @State private var testsRecognition = false
    @State private var testFeedback: String?
    @State private var warning: String?
    /// There has to be something to test against: with the last sample
    /// removed, drawing did nothing at all (9.3.1).
    private var testing: Bool { testsRecognition && !samples.isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a starter shape, or draw your own")
                .font(AOMFont.section)
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(DrawingPatternLibrary.templates) { template in
                        Button {
                            name = template.name
                            samples = [DrawingRecognizer.normalized(template.samples) ?? template.samples]
                            warning = nil
                        } label: {
                            VStack(spacing: 4) {
                                DrawingStrokePreview(sample: template.samples)
                                    .frame(width: 78, height: 62)
                                Text(template.name).font(AOMFont.caption.weight(.medium))
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                                .fill(name == template.name ? Color.accentColor.opacity(0.12) : Color.clear))
                            .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                                .strokeBorder(name == template.name ? Color.accentColor : Color.clear))
                        }.buttonStyle(.plain)
                    }
                }.padding(2)
            }.scrollIndicators(.never).frame(height: 106)
            HStack {
                Text(testing ? "Test recognition (does not execute actions)" : "Record gesture variations")
                    .font(AOMFont.section)
                Spacer()
                Text("\(samples.count)/3 saved").font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
            }
            HStack(spacing: 8) {
                Button("Record variations") { testsRecognition = false; testFeedback = nil }
                    .buttonStyle(AOMSoftButtonStyle())
                    .tint(testing ? .secondary : .accentColor)
                Button("Test recognition") { testsRecognition = true; testFeedback = nil }
                    .buttonStyle(AOMSoftButtonStyle())
                    .tint(testing ? .accentColor : .secondary)
                    .disabled(samples.isEmpty)
                Spacer()
            }
            DrawingStrokePad { path in
                if let normalized = DrawingRecognizer.normalized(path) {
                    warning = nil
                    if testing {
                        let distances = samples.compactMap {
                            DrawingRecognizer.score(normalized, template: $0, directionIndependent: ignoreDirection)
                        }
                        if let best = distances.min() {
                            let match = DrawingRecognizer.certainty(from: best)
                            testFeedback = String(format: "Recognition: %.0f%% · required %.0f%% · %@",
                                 match * 100, certainty * 100,
                                 match >= certainty && best <= 0.21 ? "PASS" : "TRY AGAIN")
                        }
                    } else {
                        if samples.count >= 3 { samples.removeFirst() }
                        samples.append(normalized)
                        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = "Custom drawing" }
                        testFeedback = "Variation saved. Draw it again for improved reliability."
                    }
                } else {
                    testFeedback = nil
                    warning = "Draw one continuous, larger stroke (at least 8 points)."
                }
            }
            .frame(height: 195)
            if let testFeedback { Text(testFeedback).font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide) }
            if let warning { Text(warning).font(AOMFont.caption).foregroundStyle(AOMColor.warningText) }
            HStack(spacing: 10) {
                ForEach(Array(samples.enumerated()), id: \.offset) { i, sample in
                    DrawingStrokePreview(sample: sample)
                        .frame(width: 80, height: 55)
                        .overlay(alignment: .topTrailing) {
                            Button { samples.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(AOMColor.textSecondary)
                                .help("Remove this sample")
                                .accessibilityLabel("Remove sample \(i + 1)")
                        }
                }
                Spacer()
                Button("Clear") { samples = []; warning = nil; testFeedback = nil }
                    .disabled(samples.isEmpty)
            }
            TextField("Drawing name", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Text("Required recognition certainty")
                    .font(AOMFont.caption)
                Slider(value: $certainty, in: 0.5...0.9, step: 0.05)
                Text("\(Int(certainty * 100))%")
                    .font(AOMFont.caption.monospacedDigit()).frame(width: 35)
            }
            Toggle("Drawing direction does not matter", isOn: $ignoreDirection)
                .font(AOMFont.caption)
            Label("Perform on trackpad: hold ⌃ Control + ⌥ Option, drag the pointer with one finger, then release.", systemImage: "hand.draw")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
    }
}

/// The inspector stays compact; a focused editor sheet has room for 3 samples.
struct DrawingSamplesConfiguration: View {
    let trigger: Trigger
    let save: (String, [[DrawingPoint]], Double, Bool) -> Void
    @State private var showingEditor = false
    var body: some View {
        AOMEditorGroup("Drawing gesture", help: "Control + Option + drag to draw. Edit samples, test recognition or adjust certainty.") {
            HStack(spacing: AOMSpace.x2) {
                if let first = trigger.drawingSamples.first {
                    DrawingStrokePreview(sample: first).frame(width: AOMSize.rowDetail * 2 - AOMSpace.x2, height: AOMSize.rowDetail + AOMSpace.x6)
                }
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(trigger.input.displayName).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                    Text("\(trigger.drawingSamples.count == 1 ? "1 variation" : "\(trigger.drawingSamples.count) variations") · \(Int(trigger.drawingCertainty*100))% certainty")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    if trigger.drawingIgnoreDirection {
                        Text("Direction ignored").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                }
            }
            Button { showingEditor = true } label: {
                Label("Configure Drawing…", systemImage: "pencil.and.scribble")
                    .frame(maxWidth: .infinity)
            }.aomPrimaryButton()
        }
        .aomSheet(isPresented: $showingEditor) {
            DrawingEditorSheet(trigger: trigger, save: save)
        }
    }
}

private struct DrawingEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let save: (String, [[DrawingPoint]], Double, Bool) -> Void
    @State private var name: String
    @State private var samples: [[DrawingPoint]]
    @State private var certainty: Double
    @State private var ignoreDirection: Bool
    init(trigger: Trigger, save: @escaping (String, [[DrawingPoint]], Double, Bool) -> Void) {
        self.save = save
        // 9.6.2: the name itself. "Drawing: " in front of it was saved too, once more each time.
        if case .drawingPattern(let own) = trigger.input { _name = State(initialValue: own) } else { _name = State(initialValue: trigger.input.displayName) }
        _samples = State(initialValue: trigger.drawingSamples)
        _certainty = State(initialValue: trigger.drawingCertainty)
        _ignoreDirection = State(initialValue: trigger.drawingIgnoreDirection)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The editor-title style every sheet uses (3.3.5, was Title 2 bold).
            Text("Configure Drawing Gesture").font(AOMFont.title)
            ScrollView {
                DrawingPatternComposer(name: $name, samples: $samples,
                                       certainty: $certainty, ignoreDirection: $ignoreDirection)
                    .padding(AOMSpace.x1)
            }.scrollIndicators(.aomQuiet)
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                AOMSaveButton("Save Drawing", missing: (samples.isEmpty ? [.init(message: "Draw the gesture at least once.")] : [])
                              + (name.aomIsBlank ? [.init(message: "Give the gesture a name.")] : [])) {
                    save(name, samples, certainty, ignoreDirection)
                    dismiss()
                }
            }
        }
        .padding(20).frame(width: 710, height: 680)
    }
}
