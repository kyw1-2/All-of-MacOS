import AOMCore
import Foundation
import AppKit
import os

class TrackpadMonitor {
    typealias Binding = (id: UUID, gesture: TrackpadGesture, actions: [TriggerAction], appBundleID: String?, suppressClick: Bool, hapticFeedback: Bool, requiredModifiers: UInt?, activationGroupID: UUID?)
    private let source = MultitouchSource()
    /// 9.3.1: each in a box, so a frame changes it where it is. As a value in the
    /// dictionary it was copied out and back for every frame, its lists too.
    private final class TouchSession { var state = ContactGestureSession() }
    private var sessions: [UInt64: TouchSession] = [:]
    private var activeDevice: UInt64?
    private var lastContactDevice: UInt64 = 0
    private var rawOwnedUntil: TimeInterval = 0
    private var lifecycleObservers: [Any] = []
    private var healthTimer: Timer?
    /// Why the stream rests. 9.3.1: two reasons, each ended by its own notice.
    /// A wake while another person's session was on the screen started this one's
    /// stream again, and AOM acted on their fingers.
    private var restingFor = Set<Rest>()
    private enum Rest { case sleep, anotherSession }
    private var suspended: Bool { !restingFor.isEmpty }
    private var deviceWatch: AOMDeviceWatch?
    private var hardwareFourFingerFrames = 0
    private var hardwareDetections: [String] = []
    private var recoveries = 0
    private var hardwareFrames = 0
    private var lastHardwareFrame: TimeInterval?
    private var latestRawStates: [Int] = []
    private var recentDetections: [String] = []
    private struct TapKey: Hashable {
        let device: UInt64
        let single: TrackpadGesture
        let app: String?
    }
    private var pendingTaps: [TapKey: (time: Double, item: DispatchWorkItem, targets: [Binding])] = [:]

    private let systemMonitoringEnabled: Bool
    private let customFrontmostBundleID: (() -> String?)?
    private var cachedFrontmostBundleID: String?
    /// 9.3.1: macOS has said which app is in front. One without an identifier (a
    /// game, a tool) left nothing kept, and every frame asked macOS again.
    private var frontmostIsKnown = false
    private var appActivationObserver: Any?

    init(systemMonitoringEnabled: Bool = true,
         frontmostBundleID: (() -> String?)? = nil) {
        self.systemMonitoringEnabled = systemMonitoringEnabled
        self.customFrontmostBundleID = frontmostBundleID
        if frontmostBundleID == nil {
            self.cachedFrontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            self.appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notif in
                let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    ?? NSWorkspace.shared.frontmostApplication
                self?.cachedFrontmostBundleID = app?.bundleIdentifier
                self?.frontmostIsKnown = app != nil
            }
        }
    }

    private func frontmostBundleID() -> String? {
        if let custom = customFrontmostBundleID {
            return custom()
        }
        if frontmostIsKnown { return cachedFrontmostBundleID }
        return cachedFrontmostBundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    private let frameLock = NSLock()
    private var registrationGeneration = UUID()
    private var monitors: [Any] = []
    /// The events `monitors` ask for.
    private var monitoredMask: NSEvent.EventTypeMask = []
    private var registeredTriggers: [Binding] = [] { didSet { applicableCache = nil } }
    /// Scroll Up/Down triggers that drive a continuous value instead of firing.
    private var valueBindings: [UUID: ContinuousValueBinding] = [:]
    /// Receives scroll values of value-bound triggers; tests inject a recorder.
    var continuousEngine: ContinuousValueEngine = .shared
    /// Long Touch hold time (seconds) per registered trigger id.
    private var longTouchDurations: [UUID: Double] = [:]
    /// Held modifiers; injectable so scroll+modifier triggers are testable.
    var modifierFlagsProvider: () -> UInt = { NSEvent.modifierFlags.rawValue }
    private var trackpadScroll = ScrollStepper(step: 40, minInterval: 0.15)
    private var activationGroups: [ActivationGroup] = [] {
        didSet {
            applicableCache = nil
            hasConditionalGroups = activationGroups.contains { $0.isEnabled && !($0.conditions?.isEmpty ?? true) }
        }
    }
    /// 7.27: `applicableTriggers` for one front app, modifier state and
    /// automation switch. Each 120 Hz frame computed it three to six times.
    private typealias ApplicableEntry = (id: UUID, gesture: TrackpadGesture, actions: [TriggerAction], appBundleID: String?, suppressClick: Bool, hapticFeedback: Bool, requiredModifiers: UInt?, activationGroupID: UUID?)
    /// 7.27.1: `conditionsSecond` — groups with conditions (time, power,
    /// displays, an app's window) are judged again each second; the key used
    /// to change only with the front app, so a group stayed on or off after
    /// its condition flipped.
    private struct ApplicableKey: Equatable { let front: String?; let modifiers: UInt; let automation: Bool; let conditionsSecond: Int }
    private var hasConditionalGroups = false
    /// 9.1: `gestures` beside it, which a frame built as a new Set each time.
    private var applicableCache: (key: ApplicableKey, value: [ApplicableEntry], gestures: Set<TrackpadGesture>, drawn: DrawnGestures)?
    // Click suppression via CGEventTap
    private var clickSuppressEventTap: CFMachPort?
    private var clickSuppressRunLoopSource: CFRunLoopSource?
    private var suppressedButtons = Set<Int>()
    /// Buttons whose down event was passed to the system natively. Any subsequent
    /// up event for these buttons MUST pass to the system to guarantee balanced
    /// down/up pairs and prevent stuck drag states.
    private var inFlightNativeButtons = Set<Int>()
    private var tipTapShield = TipTapClickShield()
    /// Peak normalized pressure seen on the current contact, reset when the
    /// fingers lift. Force Click is judged against this because the pressure
    /// arrives on the frame stream while the click arrives from the mouse tap.
    private var peakPressure: Float = 0
    /// Highest force value ever seen from real hardware, for calibration.
    private var lastHardwarePressure: Float = 0
    /// Most recent frame's force reading, and how often each tenth was seen.
    private var livePressure: Float = 0
    private var pressureHistogram = TouchPressureHistogram()
    /// Threshold above which a contact counts as a force press.
    ///
    /// Force Click is opt-in and off by default: this trackpad reports 1.0 for
    /// ordinary presses, so judging every click by pressure would turn existing
    /// corner and middle clicks into force clicks. A user enables it when they
    /// actually configure a Force Click trigger, and can tune the threshold.
    private static var forcePressThreshold: Float {
        let stored = UserDefaults.standard.object(forKey: "AOMForcePressThreshold") as? Double
        return Float(stored ?? 0.95)
    }
    private static var forcePressEnabled: Bool {
        UserDefaults.standard.bool(forKey: "AOMForcePressEnabled")
    }
    private var suppressedTipTapClicks = 0
    private static weak var activeTrackpadMonitor: TrackpadMonitor?
    /// An active CGEventTap is needed only for gestures that can suppress a
    /// native click. Swipe/scroll/drawing triggers must not hold up mouse input.
    static let clickSuppressionGestures: Set<TrackpadGesture> = [
        .twoFingerClick, .threeFingerClick, .fourFingerClick, .fiveFingerClick,
        .cornerClickTopLeft, .cornerClickTopRight, .cornerClickBottomLeft, .cornerClickBottomRight,
        .middleClickTop, .middleClickBottom,
        .forceClick, .forceClickTwoFinger, .forceClickThreeFinger,
        .cornerForceClickTopLeft, .cornerForceClickTopRight,
        .cornerForceClickBottomLeft, .cornerForceClickBottomRight,
        .tipTapLeft, .tipTapRight, .tipTapMiddle
    ]

    /// Quartz does not expose a reliable external-mouse vs trackpad device ID
    /// for each CGEvent. Fail open unless a recent raw trackpad frame confirms
    /// physical force, rather than treating a resting finger as a mouse click.
    static func hasPhysicalTrackpadPress(fingers: Int, pressure: Float, frameAge: TimeInterval) -> Bool {
        fingers > 0 && pressure >= TouchFrameDecoder.pressPressure && frameAge >= 0 && frameAge <= 0.15
    }

    // Swipe tracking
    private var scrollDeltaX: CGFloat = 0
    private var scrollDeltaY: CGFloat = 0
    private var scrollFingerCount: Int = 0
    private var scrollStartTime: Date?
    private let swipeThreshold: CGFloat = 50
    // Minimum velocity (points/sec) for a swipe to fire — per-gesture, fast flick vs slow scroll
    private func swipeMinVelocity(for gesture: TrackpadGesture) -> CGFloat {
        CGFloat(GestureSensitivity.velocity(for: gesture))
    }

    // Press-drag tracking
    private var pressDragDeltaX: CGFloat = 0
    private var pressDragActive = false

    // Pinch/rotate tracking
    private var magnification: CGFloat = 0
    private var rotation: CGFloat = 0

    private var currentFingers = 0
    private let doubleTapWindow: TimeInterval = 0.4
    private var restTimeOfTouch: TimeInterval = 0.12
    private var tipTapMinRestTime: TimeInterval {
        let stored = UserDefaults.standard.double(forKey: "AOMTipTapMinRestTime")
        return stored > 0 ? stored : 0.12
    }

    // Circle gesture detection (1-finger circular motion)
    private var circlePoints: [(x: Float, y: Float)] = []  // recent path points
    private var circleCumulativeAngle: Float = 0            // accumulated angle (radians)
    private var circleLastAngle: Float?                     // last angle to center
    private var circleCenterX: Float = 0                    // running centroid X
    private var circleCenterY: Float = 0                    // running centroid Y
    private let circleMinPoints: Int = 12                   // min points before checking
    private static let circleMaxPoints: Int = 96            // hard cap on the tracked path
    private var circleLastFiredAngle: Float = 0             // cumulative angle at last fire
    private var circleStartTime: Date?                      // when circling started
    private var circleFireCount: Int = 0                    // how many times we've fired this session
    private var trackpadIsPressed = false                   // true when trackpad is clicked down
    private var suppressedDrawingGesture: TrackpadGesture?
    private var circleDrawingActive = false                 // true while circle gesture is being drawn
    private var suppressionDeadline: TimeInterval = 0
    private static weak var mouseSuppressionOwner: TrackpadMonitor?
    private var mouseEventTap: CFMachPort?                  // CGEvent tap for suppressing mouse during circle
    private var mouseEventTapRunLoopSource: CFRunLoopSource?

    // Triangle gesture detection (1-finger pressing down and drawing)
    private var trianglePoints: [(x: Float, y: Float)] = []
    private var triangleFired = false

    // Edge slider detection (1-finger press + slide along edge, fires repeatedly)
    private var edgeSlideLastY: Float?
    private var edgeSlideEdge: EdgeSide?
    /// One-finger edge swipe: the origin and whether it has already fired, so a
    /// single drag along an edge produces one gesture rather than a stream.
    private var edgeSwipeOrigin: (x: Float, y: Float)?
    private var edgeSwipeFired = false
    private let edgeSlideZoneWidth: Float = 0.15   // leftmost/rightmost 15%
    private let edgeSlideStep: Float = 0.04        // fire every ~4% of trackpad height

    private enum EdgeSide { case left, right }

    // Position click detection (1-finger click at specific zone)
    private var lastSingleFingerPos: (x: Float, y: Float)?  // last known 1-finger position
    private var positionClickFired = false                   // prevent re-firing on same press
    private var positionClickGeneration = UUID()
    private var pendingPositionClickChecks = 0               // frames left to wait for the touch position

    func registerTriggers(_ triggers: [Trigger], groups: [ActivationGroup] = []) {
        activationGroups = groups
        invalidateRecognition()
        longTouchDurations.removeAll()
        valueBindings.removeAll()
        registeredTriggers = triggers.compactMap { trigger in
            guard trigger.isEnabled, case .trackpadGesture(let gesture) = trigger.input else { return nil }
            // Scroll triggers without a modifier would fire on every scroll.
            if TriggerValidation.problem(for: trigger) != nil { return nil }
            if gesture.isLongTouch { longTouchDurations[trigger.id] = Double(trigger.longTouchDurationMs) / 1000 }
            if let binding = trigger.valueBinding { valueBindings[trigger.id] = binding }
            return (trigger.id, gesture, trigger.actions, trigger.appBundleID, trigger.suppressClick, trigger.hapticFeedback, trigger.requiredModifiers, trigger.activationGroupID)
        }
        guard systemMonitoringEnabled else { return }
        // The window/utility gesture layers read the same hardware stream; with
        // no trackpad trigger configured they were the only consumer, and the
        // stream used to shut down — every ported gesture went dead.
        let layersNeedHardware = MainActor.assumeIsolated { TrackpadUtilityGestures.shared.anyLayerEnabled }
        if registeredTriggers.isEmpty && !layersNeedHardware { stopHardware(); return }
        updateOneFingerInterest()
        if healthTimer == nil { setupLifecycle() }
        if !source.running { startHardware(reason: "registration") }
        updateEventMonitors()
        tearDownClickSuppressionTap()
        setupClickSuppressionTap()
    }

    private func startHardware(reason: String) {
        let layersNeedHardware = MainActor.assumeIsolated { TrackpadUtilityGestures.shared.anyLayerEnabled }
        guard !suspended, !registeredTriggers.isEmpty || layersNeedHardware else { return }
        invalidateRecognition()
        source.onFrame = { [weak self] device, frame, timestamp in
            guard let self else { return }
            self.hardwareFrames += 1
            self.lastHardwareFrame = ProcessInfo.processInfo.systemUptime
            self.latestRawStates = frame.states
            if frame.contacts.count == 4 { self.hardwareFourFingerFrames += 1 }
            self.processTouchFrame(frame.contacts, count: frame.contacts.count, timestamp: timestamp,
                pressedButtons: NSEvent.pressedMouseButtons, deviceID: device)
            // Swish-style title-bar snap observes the same frames; it only acts
            // when enabled and the pointer is over a title bar, and never blocks
            // or consumes the pipeline above.
            aomTitleBarSnapFeed?(frame.contacts, timestamp, device)
        }
        source.start()
        updateEventMonitors()
        recoveries += 1
        GestureLog.shared.logFromAnyThread("Trackpad connected: \(source.deviceIDs.count) device(s), \(reason)" , level: .detect)
        writeDiagnostics()
    }

    /// 9.1: whether any trigger looks at where a single finger goes.
    private var watchesOneFinger: Bool { registeredTriggers.contains { $0.gesture.followsOneFinger } }

    /// 9.1: says whether the stream has to follow a single finger: for a
    /// trigger, the touch display or a diagnostics run. Otherwise the frames
    /// of a finger that moves the pointer stay on the HID thread.
    private func updateOneFingerInterest() {
        let shown = MainActor.assumeIsolated { LiveTouchState.shared.visualizerCount > 0 }
        source.followsOneFinger = watchesOneFinger || shown || Self.diagnosticsURL != nil
    }

    private func setupLifecycle() {
        let center = NSWorkspace.shared.notificationCenter
        let starts: [(Notification.Name, Rest)] = [(NSWorkspace.willSleepNotification, .sleep),
                                                   (NSWorkspace.sessionDidResignActiveNotification, .anotherSession)]
        for (name, reason) in starts {
            lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.restingFor.insert(reason); self.source.stop(); self.invalidateRecognition()
            })
        }
        // A session only comes back on a Mac that is awake.
        let ends: [(Notification.Name, [Rest])] = [(NSWorkspace.didWakeNotification, [.sleep]),
                                                   (NSWorkspace.sessionDidBecomeActiveNotification, [.sleep, .anotherSession])]
        for (name, ended) in ends {
            lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.restingFor.subtract(ended)
                self.startHardware(reason: "wake/session active")
            })
        }
        MainActor.assumeIsolated {
            LiveTouchState.shared.onVisibleChange = { [weak self] in self?.updateOneFingerInterest() }
        }
        // 9.2: IOKit says when a trackpad comes or goes. Its stream can take a
        // moment longer, so the list is read twice.
        deviceWatch = AOMDeviceWatch("AppleMultitouchDevice") { [weak self] _, _ in
            for delay in [0.5, 3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.checkHardwareHealth() }
            }
        }
        // For a stream that ends without a word. It looked every two seconds;
        // a diagnostics run still does, for the file it writes.
        let timer = Timer(timeInterval: Self.diagnosticsURL == nil ? 45 : 2, repeats: true) { [weak self] _ in self?.checkHardwareHealth() }
        timer.tolerance = timer.timeInterval / 4
        healthTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func checkHardwareHealth() {
        let layersNeedHardware = MainActor.assumeIsolated { TrackpadUtilityGestures.shared.anyLayerEnabled }
        guard systemMonitoringEnabled, !suspended, !registeredTriggers.isEmpty || layersNeedHardware else { return }
        let present = source.availableDeviceIDs()
        // 9.3.1: a Mac without a trackpad has none to recover: every 45 seconds the
        // log said "Trackpad connected: 0 device(s)" and a scroll's count began anew.
        if !source.running {
            if !present.isEmpty || !source.deviceIDs.isEmpty { startHardware(reason: "device recovery") }
        } else if present != Set(source.deviceIDs) { startHardware(reason: "device change") }
        writeDiagnostics()
    }

    func diagnosticSnapshot() -> [String: Any] {
        ["version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "test",
         "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "test",
         "pid": ProcessInfo.processInfo.processIdentifier,
         "executable": Bundle.main.executablePath ?? "unknown",
         "accessibility": AXIsProcessTrusted(), "running": source.running,
         "deviceIDs": source.deviceIDs.map(String.init), "suspended": suspended,
         "frames": hardwareFrames, "rejectedFrames": source.rejectedFrames,
         "hardwareFourFingerFrames": hardwareFourFingerFrames, "hardwareDetections": hardwareDetections,
         "rawStates": latestRawStates, "activeContacts": currentFingers,
         "frameAgeSeconds": lastHardwareFrame.map { ProcessInfo.processInfo.systemUptime - $0 } ?? -1,
         "recoveries": recoveries, "registeredTriggers": registeredTriggers.count,
         "globalEnabled": AutomationGate.isOn,
         "lastDetections": recentDetections, "suppressedTipTapClicks": suppressedTipTapClicks,
         // Exposed so the force threshold can be calibrated against real
         // hardware instead of guessed: a trackpad that never reports force
         // shows peak 0 here.
         "peakPressure": Double(peakPressure), "forceThreshold": Double(Self.forcePressThreshold),
         "forceReported": lastHardwarePressure > 0,
         // Live reading plus a coarse histogram, so the threshold can be set
         // from what this trackpad actually reports rather than guessed.
         "livePressure": Double(livePressure), "pressureHistogram": pressureHistogram.labelled,
         "error": source.error ?? ""]
    }

    private static let diagnosticsURL: URL? = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--aom-diagnostics"), args.indices.contains(index + 1) else { return nil }
        return URL(fileURLWithPath: args[index + 1])
    }()

    private func writeDiagnostics() {
        guard let url = Self.diagnosticsURL,
              let data = try? JSONSerialization.data(withJSONObject: diagnosticSnapshot(), options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func processTouchFrame(_ points: [TouchPoint], count: Int, timestamp: Double,
                           pressedButtons: Int, deviceID: UInt64 = 0) {
        // Gesture layers first: nothing below this line may skip them — an
        // Utility gestures see every frame (their buffer resets on lifts and
        // other finger counts) before anything below can skip them.
        if systemMonitoringEnabled, !suspended {
            MainActor.assumeIsolated {
                TrackpadUtilityGestures.shared.observe(points: points, timestamp: timestamp, device: deviceID)
            }
        }
        tipTapShield.observe(device: deviceID, count: points.count, now: ProcessInfo.processInfo.systemUptime)
        // Track the peak so a click arriving from the mouse tap can tell a
        // force press from an ordinary one; the fingers lifting resets it.
        if points.isEmpty {
            peakPressure = 0
            livePressure = 0
        } else {
            // Lazy: no array per frame on the hottest input path.
            let framePressure = points.lazy.map(\.pressure).max() ?? 0
            livePressure = framePressure
            peakPressure = max(peakPressure, framePressure)
            lastHardwarePressure = max(lastHardwarePressure, framePressure)
            // Bucketed to a tenth so a run of real touches shows the spread.
            pressureHistogram.record(framePressure)
        }
        let applicable = applicableTriggers
        let enabled = applicableCache?.gestures ?? [] // filled by the line above
        let session: TouchSession
        if let known = sessions[deviceID] { session = known } else { session = TouchSession(); sessions[deviceID] = session }
        // 9.1: a setting is read when the fingers land, not in every frame.
        if session.state.points.isEmpty { restTimeOfTouch = tipTapMinRestTime }
        let gestures = session.state.update(points, timestamp: timestamp, pressed: pressedButtons != 0,
            enabled: enabled, restTime: restTimeOfTouch, minVelocity: { [self] in swipeMinVelocity(for: $0) },
            longTouchDurations: { [self] gesture in
                let durations = applicable.filter { $0.gesture == gesture }.compactMap { longTouchDurations[$0.id] }
                return durations.isEmpty ? [0.5] : Array(Set(durations))
            })
        let longTouchDuration = session.state.lastLongTouchDuration
        if session.state.peak >= 2 { rawOwnedUntil = ProcessInfo.processInfo.systemUptime + 0.3 }
        if systemMonitoringEnabled && deviceID != UInt64.max, !gestures.isEmpty {
            hardwareDetections.append(contentsOf: gestures.map(\.rawValue))
            hardwareDetections = Array(hardwareDetections.suffix(20))
        }
        for gesture in gestures {
            switch gesture {
            case .twoFingerTap:
                handleTap(.twoFingerTap, double: .twoFingerDoubleTap, at: timestamp, device: deviceID)
            case .threeFingerTap:
                handleTap(.threeFingerTap, double: .threeFingerDoubleTap, at: timestamp, device: deviceID)
            case .oneFingerTap:
                handleTap(.oneFingerTap, double: .oneFingerDoubleTap, at: timestamp, device: deviceID)
            case .fourFingerTap:
                handleTap(.fourFingerTap, double: .fourFingerDoubleTap, at: timestamp, device: deviceID)
            case .oneFingerLongTouch, .twoFingerLongTouch, .threeFingerLongTouch, .fourFingerLongTouch, .fiveFingerLongTouch:
                queueGesture(gesture, deviceID: deviceID, longTouchDuration: longTouchDuration)
            default: queueGesture(gesture, deviceID: deviceID)
            }
        }
        // An idle secondary trackpad must not release the active trackpad's
        // click/drawing state or blank its live contacts.
        if activeDevice == nil, !points.isEmpty { activeDevice = deviceID }
        guard activeDevice == nil || activeDevice == deviceID else { return }
        lastContactDevice = deviceID
        currentFingers = points.count
        lastSingleFingerPos = points.count == 1 ? points.first.map { (x: $0.x, y: $0.y) } : nil
        MainActor.assumeIsolated {
            let display = LiveTouchState.shared
            display.present(points, pressed: pressedButtons != 0 && !points.isEmpty,
                            visible: display.visualizerCount > 0 && NSApp?.isActive == true)
        }
        if points.count >= 2 && pressedButtons != 0 && !pressDragActive {
            pressDragActive = true; pressDragDeltaX = 0
        }
        if pendingPositionClickChecks > 0, trackpadIsPressed { checkPendingPositionClick() }
        if let gesture = suppressedDrawingGesture,
           !enabled.contains(gesture) { stopSuppressingMouse() }
        if points.count == 1, let point = points.first {
            // Circle and triangle are drawn with the finger held down; an edge
            // swipe is not, so it is tracked for any single-finger contact.
            if pressedButtons & 1 != 0 {
                trackCirclePoint(x: point.x, y: point.y)
                trackTrianglePoint(x: point.x, y: point.y)
            }
            trackEdgeDrag(x: point.x, y: point.y)
        } else {
            resetCircleState(); resetTriangleState(); resetEdgeDragState(); stopSuppressingMouse()
        }
        if points.isEmpty { activeDevice = nil }
    }

    private func handleTap(_ single: TrackpadGesture, double: TrackpadGesture,
                           at timestamp: Double, device: UInt64) {
        // Single taps stay immediate unless this app has a double-tap binding.
        guard !matchingTriggers(for: double).isEmpty else { queueGesture(single); return }
        let key = TapKey(device: device, single: single, app: frontmostBundleID())
        if let pending = pendingTaps.removeValue(forKey: key) {
            pending.item.cancel()
            if timestamp - pending.time >= 0 && timestamp - pending.time < doubleTapWindow {
                queueGesture(double); return
            }
            fireGesture(single, targets: pending.targets)
        }
        let generation = registrationGeneration
        let targets = matchingTriggers(for: single)
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.registrationGeneration == generation else { return }
            self.pendingTaps.removeValue(forKey: key)
            guard self.frontmostBundleID() == key.app else { return }
            self.fireGesture(single, targets: targets)
        }
        pendingTaps[key] = (timestamp, timer, targets)
        DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow, execute: timer)
    }

    // MARK: - Circle gesture helpers

    private func trackCirclePoint(x: Float, y: Float) {
        guard hasCircleTrigger, !triangleFired else { return }
        if let last = circlePoints.last, hypot(x - last.x, y - last.y) < 0.003 { return }
        circlePoints.append((x, y))
        if circlePoints.count > Self.circleMaxPoints { circlePoints.removeFirst() }
        if circleFireCount == 0 {
            guard circlePoints.count >= 16 else { return }
            let xs = circlePoints.map(\.x), ys = circlePoints.map(\.y)
            let width = xs.max()! - xs.min()!, height = ys.max()! - ys.min()!
            guard min(width, height) > 0.035, max(width, height) < 0.25,
                  min(width, height) / max(width, height) > 0.5 else { return }
            circleCenterX = (xs.min()! + xs.max()!) / 2
            circleCenterY = (ys.min()! + ys.max()!) / 2
            guard isPathCircular(), let first = circlePoints.first,
                  hypot(x - first.x, y - first.y) < max(width, height) * 0.35 else { return }
            var signedTurn: Float = 0, absoluteTurn: Float = 0
            for (a, b) in zip(circlePoints, circlePoints.dropFirst()) {
                var delta = atan2(b.y - circleCenterY, b.x - circleCenterX) - atan2(a.y - circleCenterY, a.x - circleCenterX)
                if delta > .pi { delta -= 2 * .pi }
                if delta < -.pi { delta += 2 * .pi }
                signedTurn += delta; absoluteTurn += abs(delta)
            }
            guard abs(signedTurn) > 5.2, abs(signedTurn) > absoluteTurn * 0.85 else { return }
            circleFireCount = 1
            circleLastAngle = atan2(y - circleCenterY, x - circleCenterX)
            circleCumulativeAngle = 0; circleLastFiredAngle = 0
            let gesture: TrackpadGesture = signedTurn > 0 ? .circleCounterClockwise : .circleClockwise
            startSuppressingMouse(for: gesture); queueGesture(gesture)
            resetTriangleState()
            return
        }
        let radius = hypot(x - circleCenterX, y - circleCenterY)
        guard radius > 0.01, radius < 0.16 else {
            resetCircleState(); stopSuppressingMouse(); return
        }
        let angle = atan2(y - circleCenterY, x - circleCenterX)
        if let last = circleLastAngle {
            var delta = angle - last
            if delta > .pi { delta -= 2 * .pi }
            if delta < -.pi { delta += 2 * .pi }
            circleCumulativeAngle += delta
        }
        circleLastAngle = angle
        let progress = circleCumulativeAngle - circleLastFiredAngle
        if abs(progress) >= .pi / 2 {
            circleLastFiredAngle = circleCumulativeAngle
            circleFireCount += 1
            let gesture: TrackpadGesture = progress > 0 ? .circleCounterClockwise : .circleClockwise
            startSuppressingMouse(for: gesture); queueGesture(gesture)
        }
    }

    /// Check if the tracked path is roughly circular (not a line or zigzag)
    private func isPathCircular() -> Bool {
        guard circlePoints.count >= circleMinPoints else { return false }
        return Self.isPathCircular(circlePoints, centerX: circleCenterX, centerY: circleCenterY)
    }

    /// 7.27: a pure check over any path and its own centre. `isTriangle`
    /// asked the instance version, which looked at the circle buffer.
    static func isPathCircular(_ points: [(x: Float, y: Float)], centerX: Float, centerY: Float) -> Bool {
        guard !points.isEmpty else { return false }
        // Calculate distances from each point to the centroid
        let distances = points.map { p -> Float in
            let dx = p.x - centerX
            let dy = p.y - centerY
            return sqrt(dx * dx + dy * dy)
        }

        let meanDist = distances.reduce(0, +) / Float(distances.count)

        // Path must have a minimum radius (not just jitter in place)
        // but also a maximum — only small coin-sized circles should trigger
        guard meanDist > 0.02 && meanDist < 0.09 else { return false }

        // Check coefficient of variation (std dev / mean)
        // A circle has low variation, a line has high variation
        let variance = distances.map { ($0 - meanDist) * ($0 - meanDist) }.reduce(0, +) / Float(distances.count)
        let stdDev = sqrt(variance)
        let cv = stdDev / meanDist

        // A perfect circle has cv ≈ 0. Allow up to 0.45 for imperfect human circles.
        // Lines typically have cv > 0.5
        return cv < 0.45
    }

    private func resetCircleState() {
        circlePoints.removeAll()
        circleCumulativeAngle = 0
        circleLastAngle = nil
        circleCenterX = 0
        circleCenterY = 0
        circleLastFiredAngle = 0
        circleStartTime = nil
        circleFireCount = 0
    }

    /// Whether anything is actually bound to a gesture that needs the pointer
    /// frozen while it is drawn. Suppressing input when no such trigger exists
    /// freezes ordinary drags for no reason at all.
    private var applicableTriggers: [ApplicableEntry] {
        let automation = AutomationGate.isOn
        let front = frontmostBundleID()
        let modifiers = modifierFlagsProvider()
        let key = ApplicableKey(front: front, modifiers: modifiers, automation: automation,
                                conditionsSecond: hasConditionalGroups ? Int(ProcessInfo.processInfo.systemUptime) : 0)
        if let applicableCache, applicableCache.key == key { return applicableCache.value }
        let value = computeApplicableTriggers(front: front, modifiers: modifiers, automation: automation)
        let gestures = Set(value.map(\.gesture))
        applicableCache = (key, value, gestures, DrawnGestures(gestures))
        return value
    }

    private func computeApplicableTriggers(front: String?, modifiers: UInt, automation: Bool) -> [ApplicableEntry] {
        guard automation else { return [] }
        return registeredTriggers.filter { binding in
            guard TriggerResolver.modifiersMatch(binding.requiredModifiers, modifiers) else { return false }
            if let id = binding.activationGroupID { return activationGroups.contains { $0.id == id && $0.matches(front) } }
            if let bundleID = binding.appBundleID { return bundleID == front }
            return !activationGroups.contains { $0.matches(front) && $0.disableGlobalTriggers }
        }
    }

    /// Which of the shapes a single finger draws have a trigger that applies.
    /// 9.3.1: found with the triggers, once for as long as those are the same.
    /// Each frame asked the system for the held keys four times for it.
    private struct DrawnGestures {
        let circle, triangle, edgeSlide, edgeSwipe: Bool

        init(_ gestures: Set<TrackpadGesture>) {
            circle = !gestures.isDisjoint(with: [.circleClockwise, .circleCounterClockwise])
            triangle = gestures.contains(.drawTriangle)
            edgeSlide = !gestures.isDisjoint(with: [
                .leftEdgeSlideUp, .leftEdgeSlideDown, .rightEdgeSlideUp, .rightEdgeSlideDown])
            edgeSwipe = !gestures.isDisjoint(with: [
                .oneFingerSwipeUpOnLeftEdge, .oneFingerSwipeDownOnLeftEdge,
                .oneFingerSwipeUpOnRightEdge, .oneFingerSwipeDownOnRightEdge,
                .oneFingerSwipeLeftOnTopEdge, .oneFingerSwipeRightOnTopEdge,
                .oneFingerSwipeLeftOnBottomEdge, .oneFingerSwipeRightOnBottomEdge])
        }
    }
    /// For the frame being looked at, which asked for `applicableTriggers` first.
    private var hasCircleTrigger: Bool { applicableCache?.drawn.circle == true }
    private var hasTriangleTrigger: Bool { applicableCache?.drawn.triangle == true }
    private var hasEdgeSlideTrigger: Bool { applicableCache?.drawn.edgeSlide == true }
    private var hasEdgeSwipeTrigger: Bool { applicableCache?.drawn.edgeSwipe == true }

    /// How far a finger must travel along an edge before the swipe fires.
    private let edgeSwipeStep: Float = 0.12

    private func startSuppressingMouse(for gesture: TrackpadGesture) {
        let suppress = UserDefaults.standard.object(forKey: "AOMSuppressMouseDuringDrawing") as? Bool ?? true

        // Only freeze the pointer when a drawing gesture is actually bound —
        // otherwise a plain drag gets swallowed by a tap nobody asked for.
        guard suppress, AutomationGate.isOn,
              TriggerSuppression.shared.allows(kind: .trackpad), !matchingTriggers(for: gesture).isEmpty else {
            stopSuppressingMouse()
            return
        }
        suppressionDeadline = ProcessInfo.processInfo.systemUptime + 0.15
        suppressedDrawingGesture = gesture
        guard !circleDrawingActive else { return }
        // Tests exercise ownership without creating a system-wide event tap.
        if !systemMonitoringEnabled {
            circleDrawingActive = true
            suppressedDrawingGesture = gesture
            return
        }
        Self.log.debug("Mouse suppression on")

        let eventMask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.rightMouseDragged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: { _, type, event, _ in
                guard let owner = TrackpadMonitor.mouseSuppressionOwner else { return .passUnretained(event) }
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    DispatchQueue.main.async { [weak owner] in owner?.stopSuppressingMouse() }
                    return .passUnretained(event)
                }
                // Nothing drawn for a moment: the pointer moves on without the tap.
                if ProcessInfo.processInfo.systemUptime >= owner.suppressionDeadline {
                    DispatchQueue.main.async { [weak owner] in
                        guard let owner, ProcessInfo.processInfo.systemUptime >= owner.suppressionDeadline else { return }
                        owner.stopSuppressingMouse()
                    }
                    return .passUnretained(event)
                }
                if !TriggerSuppression.shared.allows(kind: .trackpad) ||
                   event.getIntegerValueField(.eventSourceUserData) == SyntheticInput.selfTag || NSEvent.pressedMouseButtons & 1 == 0 {
                    return .passUnretained(event)
                }
                return nil
            },
            userInfo: nil
        ) else { return }

        circleDrawingActive = true
        TrackpadMonitor.mouseSuppressionOwner = self
        suppressedDrawingGesture = gesture
        mouseEventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        mouseEventTapRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

    }

    private func stopSuppressingMouse() {
        guard circleDrawingActive else { return }
        circleDrawingActive = false
        if TrackpadMonitor.mouseSuppressionOwner === self { TrackpadMonitor.mouseSuppressionOwner = nil }
        suppressionDeadline = 0
        suppressedDrawingGesture = nil
        Self.log.debug("Mouse suppression off")
        if let tap = mouseEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            // 7.27: invalidated too, so the mach port and WindowServer
            // registration go now instead of whenever the port is freed.
            CFMachPortInvalidate(tap)
            if let source = mouseEventTapRunLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            mouseEventTap = nil
            mouseEventTapRunLoopSource = nil
        }
    }

    // MARK: - Triangle gesture helpers

    private func trackTrianglePoint(x: Float, y: Float) {
        // Same reasoning as the circle detector: skip entirely when no triangle
        // trigger is bound.
        guard !triangleFired, hasTriangleTrigger else { return }

        if let last = trianglePoints.last, hypot(x - last.x, y - last.y) < 0.004 { return }
        trianglePoints.append((x: x, y: y))
        if trianglePoints.count > 128 {
            trianglePoints = rdpSimplify(trianglePoints, epsilon: 0.004)
            if trianglePoints.count > 128 { triangleFired = true; return }
        }
        // Don't check triangle if circle already fired this session.
        guard circleFireCount == 0, trianglePoints.count >= 12 else { return }
        if isTriangle() {
            // Suppress only once the path is actually a triangle. Suppressing at
            // the 20-point mark swallowed every ordinary drag that lasted longer
            // than about a third of a second, freezing the pointer.
            triangleFired = true
            startSuppressingMouse(for: .drawTriangle)
            resetCircleState()  // suppress circle since triangle won
            queueGesture(.drawTriangle)
        }
    }

    /// Detect if the drawn path forms a triangle:
    /// 1. Simplify the path using Ramer-Douglas-Peucker
    /// 2. Check if simplified path has ~3 corners
    /// 3. Verify the path is roughly closed
    private func isTriangle() -> Bool {
        let pts = trianglePoints
        guard pts.count >= 12 else { return false }

        // Path must span a minimum area (not just jitter)
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let span = max(maxX - minX, maxY - minY)
        guard span > 0.08 else { return false }

        // Reject if path looks circular (let circle detector handle it)
        if Self.isPathCircular(pts, centerX: (minX + maxX) / 2, centerY: (minY + maxY) / 2) { return false }

        // Check path is roughly closed (end near start)
        let startX = pts.first!.x, startY = pts.first!.y
        let endX = pts.last!.x, endY = pts.last!.y
        let closeDist = sqrt((endX - startX) * (endX - startX) + (endY - startY) * (endY - startY))
        guard closeDist < span * 0.4 else { return false }

        // Simplify path with RDP algorithm
        let simplified = rdpSimplify(pts, epsilon: span * 0.08)
        // A triangle simplifies to 3-5 points (3 corners + closure)
        // Remove last point if it's close to first (closure duplicate)
        var corners = simplified
        if corners.count >= 3 {
            let last = corners.last!, first = corners.first!
            let d = sqrt((last.x - first.x) * (last.x - first.x) + (last.y - first.y) * (last.y - first.y))
            if d < span * 0.15 {
                corners.removeLast()
            }
        }

        // Should have exactly 3 corners
        guard corners.count == 3 else { return false }

        // Verify angles at each corner are reasonable for a triangle (30°–150°)
        for i in 0..<3 {
            let a = corners[i]
            let b = corners[(i + 1) % 3]
            let c = corners[(i + 2) % 3]
            let angle = angleBetween(a: a, vertex: b, c: c)
            if angle < 0.5 || angle > 2.6 { return false } // ~30° to ~150°
        }

        return true
    }

    /// Ramer-Douglas-Peucker line simplification
    private func rdpSimplify(_ points: [(x: Float, y: Float)], epsilon: Float) -> [(x: Float, y: Float)] {
        guard points.count > 2 else { return points }

        // Find the point with maximum distance from the line between first and last
        let first = points.first!, last = points.last!
        var maxDist: Float = 0
        var maxIdx = 0
        for i in 1..<(points.count - 1) {
            let d = perpendicularDistance(point: points[i], lineStart: first, lineEnd: last)
            if d > maxDist {
                maxDist = d
                maxIdx = i
            }
        }

        if maxDist > epsilon {
            let left = rdpSimplify(Array(points[0...maxIdx]), epsilon: epsilon)
            let right = rdpSimplify(Array(points[maxIdx...]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [first, last]
        }
    }

    private func perpendicularDistance(point: (x: Float, y: Float), lineStart: (x: Float, y: Float), lineEnd: (x: Float, y: Float)) -> Float {
        let dx = lineEnd.x - lineStart.x
        let dy = lineEnd.y - lineStart.y
        let len = sqrt(dx * dx + dy * dy)
        guard len > 0.0001 else {
            return sqrt((point.x - lineStart.x) * (point.x - lineStart.x) + (point.y - lineStart.y) * (point.y - lineStart.y))
        }
        return abs(dy * point.x - dx * point.y + lineEnd.x * lineStart.y - lineEnd.y * lineStart.x) / len
    }

    private func angleBetween(a: (x: Float, y: Float), vertex: (x: Float, y: Float), c: (x: Float, y: Float)) -> Float {
        let v1x = a.x - vertex.x, v1y = a.y - vertex.y
        let v2x = c.x - vertex.x, v2y = c.y - vertex.y
        let dot = v1x * v2x + v1y * v2y
        let cross = v1x * v2y - v1y * v2x
        return abs(atan2(cross, dot))
    }

    private func resetTriangleState() {
        trianglePoints.removeAll()
        triangleFired = false
    }

    // MARK: - Edge drag detection

    private func trackEdgeDrag(x: Float, y: Float) {
        // Skip when no edge-slide trigger is bound — otherwise a plain drag that
        // happens to start near an edge is inspected every frame for nothing.
        guard hasEdgeSlideTrigger || hasEdgeSwipeTrigger else { return }

        // Determine if finger is on an edge. The swipe uses a wider band so the
        // top and bottom edges are reachable too, not just the sides.
        let onLeft = x < edgeSlideZoneWidth
        let onRight = x > (1.0 - edgeSlideZoneWidth)
        let onEdge = onLeft || onRight || y < edgeSlideZoneWidth || y > (1.0 - edgeSlideZoneWidth)

        guard onEdge else {
            resetEdgeDragState()
            return
        }

        // A one-finger swipe along any edge is a separate gesture from the
        // vertical slide. It fires once per drag, on the axis the edge implies,
        // so it does not compete with the stepping slide below.
        if hasEdgeSwipeTrigger {
            if edgeSwipeOrigin == nil { edgeSwipeOrigin = (x, y); edgeSwipeFired = false }
            if let origin = edgeSwipeOrigin, !edgeSwipeFired {
                let dx = x - origin.x, dy = y - origin.y
                if hypot(dx, dy) >= edgeSwipeStep,
                   let gesture = ContactGestureSession.edgeSwipe(origin: TouchPoint(id: 0, x: origin.x, y: origin.y, size: 0), dx: dx, dy: dy),
                   matchingTriggers(for: gesture).isEmpty == false {
                    edgeSwipeFired = true
                    queueGesture(gesture)
                }
            }
        }

        guard hasEdgeSlideTrigger, onLeft || onRight else {
            // Top and bottom edges carry the swipe only; the stepping slide is
            // a left/right-edge gesture. 9.3.1: with no trigger for the slide, a
            // swipe along the edge filled the log with steps nothing is set for.
            edgeSlideLastY = nil; edgeSlideEdge = nil
            return
        }
        let side: EdgeSide = onLeft ? .left : .right

        guard let lastY = edgeSlideLastY, edgeSlideEdge == side else {
            // Start tracking. Suppression begins only once the finger actually
            // slides along the edge: starting it here froze any plain drag that
            // happened to begin within the outer 15% of the trackpad, such as a
            // scrollbar or a window edge.
            edgeSlideLastY = y
            edgeSlideEdge = side
            return
        }

        let deltaY = y - lastY
        if abs(deltaY) >= edgeSlideStep {
            // Fire once per step, then advance the anchor
            let gesture: TrackpadGesture
            switch (side, deltaY > 0) {
            case (.left, true):   gesture = .leftEdgeSlideUp
            case (.left, false):  gesture = .leftEdgeSlideDown
            case (.right, true):  gesture = .rightEdgeSlideUp
            case (.right, false): gesture = .rightEdgeSlideDown
            }
            let steps = min(5, Int(abs(deltaY) / edgeSlideStep))
            edgeSlideLastY = lastY + Float(steps) * edgeSlideStep * (deltaY > 0 ? 1 : -1)
            startSuppressingMouse(for: gesture)
            for _ in 0..<steps { queueGesture(gesture) }
        }
    }

    private func resetEdgeDragState() {
        if let gesture = suppressedDrawingGesture,
           [.leftEdgeSlideUp, .leftEdgeSlideDown, .rightEdgeSlideUp, .rightEdgeSlideDown].contains(gesture) {
            stopSuppressingMouse()
        }
        edgeSlideLastY = nil
        edgeSlideEdge = nil
        edgeSwipeOrigin = nil
        edgeSwipeFired = false
    }

    // MARK: - Position click detection

    /// Corner zones as a fraction of the trackpad. Generous on purpose: the
    /// user has to land inside one while clicking, and a 12% square is a small
    /// target to hit blind.
    private static let cornerZoneW: Float = 0.18
    private static let cornerZoneH: Float = 0.18

    private func positionClickGesture(at pos: (x: Float, y: Float)) -> TrackpadGesture? {
        let x = pos.x
        let y = pos.y

        // Zone layout (normalized 0-1, origin bottom-left):
        // Corners: at the tips of the trackpad
        // Middle top/bottom: wider strip spanning more of the center edge
        let middleH: Float = 0.20   // middle strips extend further in than corners

        if x < Self.cornerZoneW && y > (1 - Self.cornerZoneH) {
            return .cornerClickTopLeft
        } else if x > (1 - Self.cornerZoneW) && y > (1 - Self.cornerZoneH) {
            return .cornerClickTopRight
        } else if x < Self.cornerZoneW && y < Self.cornerZoneH {
            return .cornerClickBottomLeft
        } else if x > (1 - Self.cornerZoneW) && y < Self.cornerZoneH {
            return .cornerClickBottomRight
        } else if y > (1 - middleH) {
            return .middleClickTop
        } else if y < middleH {
            return .middleClickBottom
        }
        return nil
    }

    /// Force-press corners reuse the corner zone map, so a force press and a
    /// plain click in the same spot resolve to the matching pair of gestures.
    private func forceCornerGesture(at pos: (x: Float, y: Float)) -> TrackpadGesture? {
        switch positionClickGesture(at: pos) {
        case .cornerClickTopLeft: return .cornerForceClickTopLeft
        case .cornerClickTopRight: return .cornerForceClickTopRight
        case .cornerClickBottomLeft: return .cornerForceClickBottomLeft
        case .cornerClickBottomRight: return .cornerForceClickBottomRight
        default: return nil
        }
    }

    /// Called on mouse-down. The touch position for the click may not have
    /// arrived yet — touches and the click come from different sources and the
    /// click can win the race — so if the position is not known yet, look for
    /// it over the next few frames instead of dropping the gesture.
    private func handlePositionClick() {
        guard !positionClickFired else { return }

        if let pos = lastSingleFingerPos, currentFingers == 1 {
            // 9.1: with no trigger for it, a single finger's place isn't
            // followed, and its click is only a click.
            if watchesOneFinger { firePositionClickIfAny(pos) }
            return
        }

        // Position not available yet. Give the multitouch callback a moment to
        // report it, then decide.
        positionClickGeneration = UUID()
        pendingPositionClickChecks = 3
        checkPendingPositionClick()
    }

    private func checkPendingPositionClick() {
        guard pendingPositionClickChecks > 0, !positionClickFired else {
            pendingPositionClickChecks = 0
            return
        }
        pendingPositionClickChecks -= 1
        if trackpadIsPressed, currentFingers == 2 || currentFingers == 3 {
            positionClickFired = true; pendingPositionClickChecks = 0
            sessions[lastContactDevice]?.state.consume()
            queueGesture(ContactGestureSession.clickGesture(fingers: currentFingers) ?? .twoFingerClick)
            return
        }
        if let pos = lastSingleFingerPos, currentFingers == 1 {
            if watchesOneFinger { firePositionClickIfAny(pos) } else { pendingPositionClickChecks = 0 }
            return
        }
        if pendingPositionClickChecks > 0 {
            let generation = positionClickGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                guard let self, self.positionClickGeneration == generation else { return }
                self.checkPendingPositionClick()
            }
        }
    }

    private func firePositionClickIfAny(_ pos: (x: Float, y: Float)) {
        guard let gesture = clickGesture(at: pos) else { return }
        positionClickFired = true
        pendingPositionClickChecks = 0
        queueGesture(gesture)
    }

    /// The one place that decides which gesture a click is, so the fire path
    /// and the suppression path can never disagree. A force press outranks the
    /// plain click it is built on, which is why pressure is checked first.
    private func clickGesture(at pos: (x: Float, y: Float)) -> TrackpadGesture? {
        if Self.forcePressEnabled, peakPressure >= Self.forcePressThreshold {
            return forceCornerGesture(at: pos) ?? .forceClick
        }
        return positionClickGesture(at: pos)
    }

    // MARK: - NSEvent monitors for scroll/pinch/rotate

    /// 9.1: the events worth asking for. The raw stream tells swipes, pinches
    /// and turns itself, so scrolling (a hundred events a second) and the
    /// zoom events are only wanted while it isn't running, or for a Scroll
    /// trigger; drags only for the press-and-drag triggers. With no trigger at
    /// all there is nothing to hear.
    static func monitoredEvents(for gestures: Set<TrackpadGesture>, rawStream: Bool) -> NSEvent.EventTypeMask {
        guard !gestures.isEmpty else { return [] }
        var mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        if !rawStream { mask.formUnion([.scrollWheel, .magnify, .rotate]) }
        if !gestures.isDisjoint(with: [.scrollUp, .scrollDown]) { mask.insert(.scrollWheel) }
        if !gestures.isDisjoint(with: [.twoFingerPressDragLeft, .twoFingerPressDragRight]) {
            mask.formUnion([.leftMouseDragged, .rightMouseDragged])
        }
        return mask
    }

    /// Installs the monitors for what is needed now; no change, no work.
    private func updateEventMonitors() {
        let mask = Self.monitoredEvents(for: Set(registeredTriggers.map(\.gesture)), rawStream: source.running)
        guard mask != monitoredMask else { return }
        removeEventMonitors()
        monitoredMask = mask
        guard !mask.isEmpty else { return }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.receiveMonitoredEvent(event)
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.receiveMonitoredEvent(event)
            return event
        }) {
            monitors.append(monitor)
        }
    }

    private func removeEventMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        monitoredMask = []
    }

    /// Global and local scopes are disjoint. Route each event exactly once;
    /// local events still pass through unchanged to AppKit.
    func receiveMonitoredEvent(_ event: NSEvent) {
        switch event.type {
        case .scrollWheel: handleScroll(event)
        case .magnify: handleMagnify(event)
        case .rotate: handleRotate(event)
        case .leftMouseDown, .rightMouseDown: handleMousePress(event)
        case .leftMouseUp, .rightMouseUp: handleMouseRelease(event)
        case .leftMouseDragged, .rightMouseDragged: handleDrag(event)
        default: break
        }
    }

    func handleMousePress(_ event: NSEvent? = nil) {
        // Mouse actions generated by AOM must not recursively trigger clicks.
        guard event?.cgEvent?.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return }
        if event?.type == .rightMouseDown {
            // Keep native context menus independent of primary-click zones.
            if currentFingers == 2 || currentFingers == 3 {
                let gesture: TrackpadGesture = ContactGestureSession.clickGesture(fingers: currentFingers) ?? .twoFingerClick
                if !matchingTriggers(for: gesture).isEmpty { sessions[lastContactDevice]?.state.consume(); queueGesture(gesture) }
            }
            return
        }
        trackpadIsPressed = true
        sessions[lastContactDevice]?.state.consume()
        if currentFingers >= 2 {
            pressDragDeltaX = 0
            pressDragActive = true
        }
        let forced = Self.forcePressEnabled && peakPressure >= Self.forcePressThreshold
        switch currentFingers {
        case 2: queueGesture(forced ? .forceClickTwoFinger : .twoFingerClick)
        case 3: queueGesture(forced ? .forceClickThreeFinger : .threeFingerClick)
        case 4: queueGesture(.fourFingerClick)
        case 5: queueGesture(.fiveFingerClick)
        default: handlePositionClick()
        }
    }

    func handleMouseRelease(_ event: NSEvent? = nil) {
        guard event?.cgEvent?.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return }
        handlePressDragEnd()
        trackpadIsPressed = false
        positionClickFired = false
        positionClickGeneration = UUID()
        pendingPositionClickChecks = 0
        resetCircleState()
        resetTriangleState()
        resetEdgeDragState()
        stopSuppressingMouse()
    }

    // MARK: - Press-drag handling

    private func handleDrag(_ event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return }
        // Accumulate while the drag is armed rather than while exactly two
        // fingers are down: the finger count dips as fingers lift mid-gesture,
        // and dropping those deltas loses most of the travel.
        processMouseDrag(deltaX: event.deltaX)
    }

    func processMouseDrag(deltaX: CGFloat) {
        guard pressDragActive else { return }
        pressDragDeltaX += deltaX
    }

    private func handlePressDragEnd() {
        // Do not require currentFingers == 2 here. The natural way to finish a
        // press-drag is to lift the fingers before releasing the click, which
        // drives the finger count to 0 and used to discard the whole gesture.
        guard pressDragActive else {
            pressDragDeltaX = 0; pressDragActive = false; return
        }
        let stored = UserDefaults.standard.double(forKey: "AOMPressDragThreshold")
        let threshold: CGFloat = stored > 0 ? CGFloat(stored) : 300
        if abs(pressDragDeltaX) > threshold {
            let gesture: TrackpadGesture = pressDragDeltaX > 0 ? .twoFingerPressDragRight : .twoFingerPressDragLeft
            fireGesture(gesture)
        }
        pressDragDeltaX = 0; pressDragActive = false
    }

    // MARK: - Scroll / Swipe handling

    private func handleScroll(_ event: NSEvent) {
        processScroll(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
            phase: event.phase, momentumPhase: event.momentumPhase,
            precise: event.hasPreciseScrollingDeltas, timestamp: event.timestamp)
    }

    /// "Scroll Up/Down (modifier key needed)": discrete steps from two-finger
    /// scrolling while the trigger's modifiers are held. Runs even when the raw
    /// multitouch source is active, because scrolling is not part of that stream.
    /// Direction follows the delivered delta: positive Y = Up.
    private func processScrollTrigger(deltaX: CGFloat, deltaY: CGFloat, momentumPhase: NSEvent.Phase, timestamp: TimeInterval,
                                      precise: Bool = true) {
        guard momentumPhase.isEmpty else { return }
        driveScrollValues(deltaY: deltaY, precise: precise)
        var wanted = Set<MouseTriggerKind>()
        for entry in applicableTriggers where valueBindings[entry.id] == nil {
            if entry.gesture == .scrollUp { wanted.insert(.scrollUp) }
            if entry.gesture == .scrollDown { wanted.insert(.scrollDown) }
        }
        guard !wanted.isEmpty,
              let kind = trackpadScroll.feed(dx: Double(deltaX), dy: Double(deltaY), time: timestamp, wanted: wanted) else { return }
        queueGesture(kind == .scrollUp ? .scrollUp : .scrollDown)
    }

    /// Value-bound Scroll Up/Down: every scroll along the axis moves the value,
    /// up for Scroll Up and down for Scroll Down, while the trigger's modifiers
    /// are held. Momentum (inertia) is ignored, like the discrete steps.
    private func driveScrollValues(deltaY: CGFloat, precise: Bool) {
        guard !valueBindings.isEmpty, deltaY != 0, deltaY.isFinite, AutomationGate.isOn,
              TriggerSuppression.shared.allows(kind: .trackpad) else { return }
        // A mouse-wheel line counts as 10 points of trackpad travel.
        let points = Double(deltaY) * (precise ? 1 : 10)
        for gesture in [TrackpadGesture.scrollUp, .scrollDown] {
            for entry in matchingTriggers(for: gesture) {
                guard let binding = valueBindings[entry.id] else { continue }
                let delta = points / 100 * binding.scrollSensitivity * (gesture == .scrollUp ? 1 : -1)
                continuousEngine.nudge(binding, by: delta, from: entry.id)
            }
        }
    }

    func processScroll(deltaX: CGFloat, deltaY: CGFloat, phase: NSEvent.Phase,
                       momentumPhase: NSEvent.Phase = [], precise: Bool = true, timestamp: TimeInterval) {
        processScrollTrigger(deltaX: deltaX, deltaY: deltaY, momentumPhase: momentumPhase, timestamp: timestamp, precise: precise)
        guard !source.running, ProcessInfo.processInfo.systemUptime >= rawOwnedUntil else { return }
        let now = Date(timeIntervalSince1970: timestamp)
        guard precise, momentumPhase.isEmpty else { return }
        if phase.contains(.cancelled) {
            scrollDeltaX = 0; scrollDeltaY = 0; scrollFingerCount = 0; scrollStartTime = nil
            return
        }

        if phase == .began || phase == .mayBegin {
            scrollDeltaX = 0; scrollDeltaY = 0
            scrollStartTime = now
            // Use multitouch finger count (reliable) instead of event.touches() (empty for global monitors)
            scrollFingerCount = max(currentFingers, 2)
        }

        // Update finger count from multitouch if more fingers landed or we missed .began
        if currentFingers > scrollFingerCount {
            scrollFingerCount = currentFingers
        } else if scrollFingerCount == 0 {
            scrollFingerCount = max(currentFingers, 2)
        }
        if scrollStartTime == nil {
            scrollStartTime = now
        }

        scrollDeltaX += deltaX
        scrollDeltaY += deltaY

        if phase.contains(.ended) {
            let duration = now.timeIntervalSince(scrollStartTime ?? now)
            // Decide before clearing the accumulators — the decision needs them.
            let decision = SwipeResolver.decide(
                deltaX: scrollDeltaX,
                deltaY: scrollDeltaY,
                fingerCount: scrollFingerCount,
                duration: duration,
                distanceThreshold: swipeThreshold,
                minVelocityFor: { [self] gesture in swipeMinVelocity(for: gesture) }
            )
            scrollDeltaX = 0; scrollDeltaY = 0; scrollFingerCount = 0; scrollStartTime = nil

            // Four-finger motion is owned by the raw recognizer. A scroll
            // event for the same hand movement must not also fire a swipe.
            guard let decision, ![TrackpadGesture.fourFingerSwipeUp, .fourFingerSwipeDown,
                                  .fourFingerSwipeLeft, .fourFingerSwipeRight].contains(decision.gesture) else { return }
            GestureLog.shared.logFromAnyThread(
                "Swipe velocity: \(Int(decision.velocity)) pts/sec (min: \(Int(decision.minVelocity)))",
                level: .detect
            )
            fireGesture(decision.gesture)
        }
    }

    // MARK: - Magnify

    private func handleMagnify(_ event: NSEvent) {
        processMagnify(delta: event.magnification, phase: event.phase)
    }

    func processMagnify(delta: CGFloat, phase: NSEvent.Phase) {
        guard !source.running, ProcessInfo.processInfo.systemUptime >= rawOwnedUntil else { return }
        if phase.contains(.cancelled) { magnification = 0; return }
        if phase == .began { magnification = 0 }
        magnification += delta
        if phase.contains(.ended) {
            if magnification > 0.1 { fireGesture(.twoFingerPinchOut) }
            else if magnification < -0.1 { fireGesture(.twoFingerPinchIn) }
            magnification = 0
        }
    }

    // MARK: - Rotate

    private func handleRotate(_ event: NSEvent) {
        processRotate(delta: CGFloat(event.rotation), phase: event.phase)
    }

    func processRotate(delta: CGFloat, phase: NSEvent.Phase) {
        guard !source.running, ProcessInfo.processInfo.systemUptime >= rawOwnedUntil else { return }
        if phase.contains(.cancelled) { rotation = 0; return }
        if phase == .began { rotation = 0 }
        rotation += delta
        if phase.contains(.ended) {
            if rotation > 5 { fireGesture(.twoFingerRotateRight) }
            else if rotation < -5 { fireGesture(.twoFingerRotateLeft) }
            rotation = 0
        }
    }

    // MARK: - Click Suppression CGEventTap

    private func setupClickSuppressionTap() {
        guard registeredTriggers.contains(where: {
            $0.suppressClick && $0.actions.contains(where: \.isEnabled) &&
            Self.clickSuppressionGestures.contains($0.gesture)
        }) else { return }
        TrackpadMonitor.activeTrackpadMonitor = self
        let mask = [CGEventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        clickSuppressEventTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
                guard let monitor = TrackpadMonitor.activeTrackpadMonitor else { return .passUnretained(event) }
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    monitor.suppressedButtons.removeAll()
                    monitor.inFlightNativeButtons.removeAll()
                    if let tap = monitor.clickSuppressEventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return .passUnretained(event)
                }
                if event.getIntegerValueField(.eventSourceUserData) == SyntheticInput.selfTag { return .passUnretained(event) }
                return monitor.shouldSuppressMouseEvent(type) ? nil : .passUnretained(event)
            }, userInfo: nil)
        if let tap = clickSuppressEventTap {
            clickSuppressRunLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), clickSuppressRunLoopSource, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    func shouldSuppressMouseEvent(_ type: CGEventType,
                                  at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let button = (type == .rightMouseDown || type == .rightMouseUp) ? 1 : 0
        if type == .leftMouseUp || type == .rightMouseUp {
            if inFlightNativeButtons.remove(button) != nil {
                // A native mouseDown was previously passed to the system for this button.
                // We MUST allow this mouseUp to pass through to the system to complete the click
                // and prevent the system from getting stuck in mouse-down/drag state.
                suppressedButtons.remove(button)
                return false
            }
            guard suppressedButtons.remove(button) != nil else { return false }
            handleMouseRelease(); return true
        }
        guard type == .leftMouseDown || type == .rightMouseDown else { return false }
        suppressedButtons.remove(button) // Resynchronize on a fresh down after a lost up.
        inFlightNativeButtons.remove(button)
        guard TriggerSuppression.shared.allows(kind: .trackpad) else {
            inFlightNativeButtons.insert(button)
            return false
        }
        let enabled = AutomationGate.isOn
        if enabled, type == .leftMouseDown, tipTapShield.consumeClick(at: now) {
            // Pair every residual click, including a delayed second click,
            // without turning the residual movement into another gesture.
            suppressedButtons.insert(button)
            suppressedTipTapClicks += 1
            return true
        }
        // The raw contact stream sees a real click as pressure. A finger merely
        // resting on the trackpad must never steal a physical mouse click in a
        // browser (including pages which perform heavy scripting on mousedown).
        // Unit tests inject the contact stream explicitly and bypass hardware
        // provenance; production uses the fail-open pressure/freshness check.
        if systemMonitoringEnabled && !Self.hasPhysicalTrackpadPress(
            fingers: currentFingers, pressure: livePressure,
            frameAge: now - (lastHardwareFrame ?? -.infinity)) {
            inFlightNativeButtons.insert(button)
            return false
        }
        if type == .rightMouseDown {
            // A native secondary tap may arrive after a contact has lifted.
            // Never let a stale corner position or TipTap shield eat it.
            guard currentFingers == 2 || currentFingers == 3 else {
                inFlightNativeButtons.insert(button)
                return false
            }
        }
        guard let gesture = clickGestureToSuppress() else {
            inFlightNativeButtons.insert(button)
            return false
        }
        suppressedButtons.insert(button)
        sessions[lastContactDevice]?.state.consume()
        trackpadIsPressed = true
        positionClickFired = true
        queueGesture(gesture)
        return true
    }

    /// Returns the click gesture to suppress if the current trackpad state matches a registered
    /// click gesture that has suppressClick enabled, or nil if no suppression should happen.
    func clickGestureToSuppress() -> TrackpadGesture? {
        let globalEnabled = AutomationGate.isOn
        guard globalEnabled, TriggerSuppression.shared.allows(kind: .trackpad) else { return nil }

        // Determine which gesture would fire based on finger count and position
        let gesture: TrackpadGesture?
        if currentFingers == 1, let pos = lastSingleFingerPos {
            // Same judgement the fire path uses, so a click cannot be
            // suppressed for one gesture and then fire a different one.
            gesture = clickGesture(at: pos)
        } else if let clicked = ContactGestureSession.clickGesture(fingers: currentFingers) {
            // Four and five fingers are plain clicks; the force variants only
            // exist for two and three.
            if Self.forcePressEnabled && peakPressure >= Self.forcePressThreshold {
                gesture = currentFingers == 2 ? .forceClickTwoFinger
                    : currentFingers == 3 ? .forceClickThreeFinger : clicked
            } else {
                gesture = clicked
            }
        } else {
            gesture = nil
        }

        guard let gesture = gesture else { return nil }

        return matchingTriggers(for: gesture).contains { $0.suppressClick && $0.actions.contains(where: \.isEnabled) } ? gesture : nil
    }

    private func tearDownClickSuppressionTap() {
        if let tap = clickSuppressEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap) // 7.27
            clickSuppressEventTap = nil
        }
        if let source = clickSuppressRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            clickSuppressRunLoopSource = nil
        }
        if TrackpadMonitor.activeTrackpadMonitor === self {
            TrackpadMonitor.activeTrackpadMonitor = nil
        }
        suppressedButtons.removeAll()
        inFlightNativeButtons.removeAll()
    }

    private func matchingTriggers(for gesture: TrackpadGesture) -> [(id: UUID, gesture: TrackpadGesture, actions: [TriggerAction], appBundleID: String?, suppressClick: Bool, hapticFeedback: Bool, requiredModifiers: UInt?, activationGroupID: UUID?)] {
        TriggerResolver.resolve(registeredTriggers, payload: gesture,
            frontBundleID: frontmostBundleID(), payloadOf: { $0.gesture }, appBundleIDOf: { $0.appBundleID }, modifiers: modifierFlagsProvider(), requiredModifiersOf: { $0.requiredModifiers }, groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
    }

    private func queueGesture(_ gesture: TrackpadGesture, deviceID: UInt64? = nil, longTouchDuration: Double? = nil) {
        guard TriggerSuppression.shared.allows(kind: .trackpad) else { return }
        let generation = registrationGeneration
        var targets = matchingTriggers(for: gesture)
        if let longTouchDuration {
            // Only the triggers that configured exactly this hold time fire now;
            // longer ones fire when their own time elapses.
            targets = targets.filter { abs((longTouchDurations[$0.id] ?? 0.5) - longTouchDuration) < 0.001 }
        }
        if [.tipTapLeft, .tipTapRight, .tipTapMiddle].contains(gesture),
           AutomationGate.isOn,
           targets.contains(where: { $0.suppressClick && $0.actions.contains(where: \.isEnabled) }) {
            // Arm synchronously, before the queued navigation action changes
            // the page. App-specific overrides and the suppression switch apply.
            tipTapShield.arm(device: deviceID ?? lastContactDevice, now: ProcessInfo.processInfo.systemUptime)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.registrationGeneration == generation else { return }
            self.fireGesture(gesture, targets: targets)
        }
    }

    // MARK: - Fire

    /// 7.40: gesture lines were NSLog, persisted for every swipe and tap.
    private static let log = AOMApp.log("trackpad")

    private func fireGesture(_ gesture: TrackpadGesture, targets: [Binding]? = nil) {
        recentDetections.append(gesture.rawValue)
        if recentDetections.count > 20 { recentDetections.removeFirst() }
        Self.log.debug("Detected gesture \(gesture.rawValue, privacy: .public)")

        // Record every detected gesture for statistics (always, even when paused)
        let matching = targets ?? matchingTriggers(for: gesture)
        if systemMonitoringEnabled {
            GestureStatistics.shared.recordDetectionFromAnyThread(gesture.rawValue, isBound: !matching.isEmpty)
        }

        // Check global toggle — detect but don't fire when disabled
        let globalEnabled = AutomationGate.isOn
        guard globalEnabled, TriggerSuppression.shared.allows(kind: .trackpad) else {
            if systemMonitoringEnabled {
                AutomationRuns.missed(matching.map(\.id), .paused, note: globalEnabled ? TriggerSuppression.shared.reason(for: .trackpad)?.inHistory : nil)
            }
            GestureLog.shared.logFromAnyThread("Gesture \(gesture.rawValue) — paused", level: .noMatch)
            return
        }

        // Value-bound triggers never run their actions; their input drives a value.
        let toFire = matching.filter { valueBindings[$0.id] == nil }
        // A two-finger gesture on a title bar the snap captured is the snap's
        // (3.3.2 review: both used to act on the same pinch or double tap).
        if !toFire.isEmpty, TitleBarWindowSnap.claimsNow(gesture) {
            GestureLog.shared.logFromAnyThread("Gesture \(gesture.rawValue) — left to the title-bar snap", level: .noMatch)
            return
        }
        // 3.3.3 (N333-08): so is one on the Dock, the menu bar, the app's own
        // menu or a Mission Control thumbnail to the gesture there.
        if !toFire.isEmpty, utilityClaims(gesture) {
            GestureLog.shared.logFromAnyThread("Gesture \(gesture.rawValue) — left to the Dock or menu-bar gesture", level: .noMatch)
            return
        }
        if systemMonitoringEnabled { GestureHaptics.shared.feedback(enabled: toFire.contains { $0.hapticFeedback && $0.actions.contains(where: \.isEnabled) }) }

        if toFire.isEmpty {
            if systemMonitoringEnabled, matching.isEmpty {
                // With the right keys held, in an app it isn't for.
                let held = modifierFlagsProvider() & TriggerResolver.modifierMask
                AutomationRuns.missedScope(registeredTriggers.filter { $0.gesture == gesture && ($0.requiredModifiers ?? held) & TriggerResolver.modifierMask == held }
                    .map { ($0.id, $0.appBundleID, $0.activationGroupID) })
            }
            GestureLog.shared.logFromAnyThread("Gesture \(gesture.rawValue) — no matching trigger", level: .noMatch)
        } else {
            for trigger in toFire {
                let actionNames = trigger.actions.map { $0.isRetired ? $0.displayName : $0.actionType.rawValue }.joined(separator: ", ")
                let scope = trigger.activationGroupID != nil ? "activation group" : (trigger.appBundleID != nil ? "app-specific" : "global")
                GestureLog.shared.logFromAnyThread("Fired: \(gesture.rawValue) → \(actionNames) (\(scope))", level: .fire)
                if systemMonitoringEnabled { GestureStatistics.shared.recordFireFromAnyThread(gesture.rawValue, triggerID: trigger.id) }
                ActionExecutor.fire(triggerID: trigger.id, fallbackActions: trigger.actions, fromTrackpad: true,
                    isHeld: { NSEvent.pressedMouseButtons & 1 != 0 })
                LiveTouchState.shared.flashTrigger(trigger.id)
                GestureHUDSignal.post(name: gesture.rawValue, actions: trigger.actions)
            }
            // 3.4.0 (N333-08, the other way round): a two-finger gesture the
            // utility layer could also answer ran the user's trigger, so the
            // rest of that touch is the trigger engine's.
            if UtilityTouchClaim.covers(gesture) { tellUtilityTheTouchIsTaken(gesture) }
        }
    }

    /// Test seam: called instead of the shared utility layer when a trigger
    /// took a touch the utility gestures could have answered (3.4.0).
    var utilityTookTouchOverride: ((TrackpadGesture) -> Void)?

    private func tellUtilityTheTouchIsTaken(_ gesture: TrackpadGesture) {
        if let override = utilityTookTouchOverride { override(gesture); return }
        guard systemMonitoringEnabled, !suspended, source.running else { return }
        MainActor.assumeIsolated { TrackpadUtilityGestures.shared.triggerEngineTookTouch() }
    }

    /// Test seam: answers in place of the shared utility layer whether a Dock,
    /// menu-bar or Mission Control gesture owns the touch (N333-08).
    var utilityClaimsOverride: ((TrackpadGesture) -> Bool)?

    /// Whether the utility gestures (`TrackpadUtilityGestures.claimsNow`) own
    /// the touch `gesture` came from. Only the stream this monitor feeds them
    /// reaches that layer, so a monitor that does not feed it (tests, the
    /// scroll and magnify events without the raw stream) never defers to it.
    private func utilityClaims(_ gesture: TrackpadGesture) -> Bool {
        if let override = utilityClaimsOverride { return override(gesture) }
        guard systemMonitoringEnabled, !suspended, source.running else { return false }
        return MainActor.assumeIsolated { TrackpadUtilityGestures.shared.claimsNow(gesture) }
    }

    private func invalidateRecognition() {
        source.invalidatePendingFrames()
        tipTapShield.reset()
        frameLock.lock(); registrationGeneration = UUID(); frameLock.unlock()
        pendingTaps.values.forEach { $0.item.cancel() }; pendingTaps.removeAll()
        sessions.removeAll(); activeDevice = nil; rawOwnedUntil = 0
        currentFingers = 0; lastSingleFingerPos = nil
        positionClickGeneration = UUID(); pendingPositionClickChecks = 0; positionClickFired = false
        trackpadIsPressed = false; pressDragActive = false; pressDragDeltaX = 0
        scrollDeltaX = 0; scrollDeltaY = 0; scrollFingerCount = 0; scrollStartTime = nil
        magnification = 0; rotation = 0
        stopSuppressingMouse(); resetCircleState(); resetTriangleState(); resetEdgeDragState()
    }
    private func stopHardware() {
        source.stop(); source.onFrame = nil
        tearDownClickSuppressionTap()
        removeEventMonitors()
        healthTimer?.invalidate(); healthTimer = nil
        deviceWatch = nil
        lifecycleObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        lifecycleObservers.removeAll()
        // 9.3.1: nothing is left to hear the wake. AOM turned off as the Mac went to
        // sleep (an automation can do that) and on again had no gestures until
        // the next sleep.
        restingFor.removeAll()
    }
    func unregisterAll() {
        invalidateRecognition(); stopHardware(); registeredTriggers.removeAll()
    }
    deinit {
        unregisterAll()
        if let observer = appActivationObserver { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}
