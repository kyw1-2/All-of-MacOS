import AOMCore
import Foundation
import UserNotifications

protocol FileReturnAlerts: AnyObject {
    @MainActor func install(_ handler: @escaping (UUID, Int, Bool) -> Bool)
    @MainActor func permitted(ask: Bool) async -> Bool
    @MainActor func pending() async -> [UUID: Int]
    @MainActor func put(_ item: FileReturn) async throws
    @MainActor func remove(_ id: UUID)
}

/// A single request per file. The version travels with the response, never a path.
final class FileReturnNotifications: NSObject, FileReturnAlerts, UNUserNotificationCenterDelegate {
    private static let category = "com.kyw.allofmacos.file-return"
    private static let prefix = category + "."
    @MainActor private var center: UNUserNotificationCenter?
    @MainActor private var handle: ((UUID, Int, Bool) -> Bool)?
    private weak var previous: UNUserNotificationCenterDelegate?
    @MainActor private var asked = false

    @MainActor func install(_ handler: @escaping (UUID, Int, Bool) -> Bool) {
        guard center == nil, Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return }
        let service = UNUserNotificationCenter.current()
        handle = handler
        previous = service.delegate
        center = service
        service.delegate = self
    }

    @MainActor func permitted(ask: Bool) async -> Bool {
        guard let center else { return false }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined where ask && !asked:
            asked = true
            return (try? await center.requestAuthorization(options: [.alert, .sound])) == true
        default: return false
        }
    }

    private static func key(_ request: UNNotificationRequest) -> (UUID, Int)? {
        guard request.content.categoryIdentifier == category, request.identifier.hasPrefix(prefix),
              let id = UUID(uuidString: String(request.identifier.dropFirst(prefix.count))),
              let version = request.content.userInfo["version"] as? Int else { return nil }
        return (id, version)
    }

    @MainActor func pending() async -> [UUID: Int] {
        guard let center else { return [:] }
        var versions: [UUID: Int] = [:]
        for request in await center.pendingNotificationRequests() {
            if let (id, version) = Self.key(request) { versions[id] = version }
        }
        return versions
    }

    @MainActor func put(_ item: FileReturn) async throws {
        guard let center, item.due > Date() else { throw CocoaError(.featureUnsupported) }
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = Self.category
        // No name: this can stand on a locked screen.
        content.title = "A file is ready to revisit"
        content.body = "Click to show it in Finder."
        content.sound = .default
        content.userInfo = ["version": item.version]
        let identifier = Self.prefix + item.id.uuidString
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let when = Date(timeIntervalSinceReferenceDate: ceil(item.due.timeIntervalSinceReferenceDate))
        let parts = utc.dateComponents([.timeZone, .year, .month, .day, .hour, .minute, .second], from: when)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    @MainActor func remove(_ id: UUID) {
        let ids = [Self.prefix + id.uuidString]
        center?.removePendingNotificationRequests(withIdentifiers: ids)
        center?.removeDeliveredNotifications(withIdentifiers: ids)
    }

    // A center with no delegate presents the original notification. A delegate
    // that omits willPresent, in contrast, implicitly silences it.
    static func originalOptions(hasText: Bool, sound: Bool, badge: Bool) -> UNNotificationPresentationOptions {
        var options: UNNotificationPresentationOptions = hasText ? [.list, .banner] : []
        if sound { options.insert(.sound) }
        if badge { options.insert(.badge) }
        return options
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                           withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        guard let (id, version) = Self.key(notification.request) else {
            if let previous {
                if previous.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completion) == nil {
                    completion([])
                }
            } else {
                let content = notification.request.content
                let text = !content.title.isEmpty || !content.subtitle.isEmpty || !content.body.isEmpty
                completion(Self.originalOptions(hasText: text, sound: content.sound != nil, badge: content.badge != nil))
            }
            return
        }
        Task { @MainActor in
            completion(handle?(id, version, false) == true ? [.banner, .list, .sound] : [])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        previous?.userNotificationCenter?(center, openSettingsFor: notification)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                           withCompletionHandler completion: @escaping () -> Void) {
        guard let (id, version) = Self.key(response.notification.request) else {
            if previous?.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completion) == nil {
                completion()
            }
            return
        }
        let opened = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            if opened { _ = handle?(id, version, true) }
            completion()
        }
    }
}
