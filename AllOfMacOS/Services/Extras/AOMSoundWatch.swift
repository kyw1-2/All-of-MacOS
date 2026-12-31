import AOMCore
import CoreAudio
import Foundation

/// 9.4: says when some app starts or stops playing or recording: CoreAudio's own
/// notices, for as long as this is kept. Who it is, `AOMInUse.sound()` tells.
@MainActor
final class AOMSoundWatch {
    private let selectors: [AudioObjectPropertySelector]
    private let told: @MainActor () -> Void
    private var list: AOMAudioWatch?
    private var restart: NSObjectProtocol?
    private var apps: [AudioObjectID: [AOMAudioWatch]] = [:]
    private var isTelling = false

    /// - selectors: `kAudioProcessPropertyIsRunningOutput`, `…IsRunningInput` or both.
    init?(_ selectors: [AudioObjectPropertySelector], told: @escaping @MainActor () -> Void) {
        guard #available(macOS 14.2, *) else { return nil }
        self.selectors = selectors
        self.told = told
        listen()
        guard list != nil else { return nil }
        AudioServiceRestart.watch()
        restart = NotificationCenter.default.addObserver(forName: AudioServiceRestart.didRestart, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.listen()
                self?.tell()
            }
        }
    }

    deinit {
        if let restart { NotificationCenter.default.removeObserver(restart) }
    }

    @available(macOS 14.2, *)
    private func listen() {
        // A reused object number needs a fresh listener too.
        apps.removeAll()
        list = AOMAudioWatch(kAudioHardwarePropertyProcessObjectList) { [weak self] in
            self?.follow()
            self?.tell()
        }
        follow()
    }

    private func follow() {
        guard #available(macOS 14.2, *), let now = AppAudioEngine.readProcessObjectList() else { return }
        let gone = Set(apps.keys).subtracting(now)
        gone.forEach { apps[$0] = nil }
        for object in now where apps[object] == nil {
            apps[object] = selectors.compactMap { AOMAudioWatch($0, of: object) { [weak self] in self?.tell() } }
        }
    }

    /// One start is told by several notices.
    private func tell() {
        guard !isTelling else { return }
        isTelling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated {
                self?.isTelling = false
                self?.told()
            }
        }
    }
}
