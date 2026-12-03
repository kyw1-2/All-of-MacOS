import Foundation
import AppKit

public struct AppTarget: Identifiable, Codable, Hashable {
    public let id: UUID
    public var bundleID: String?
    public var name: String
    public var iconPath: String?

    public var isGlobal: Bool { bundleID == nil }

    public static let allApps = AppTarget(id: UUID(), bundleID: nil, name: "All Apps", iconPath: nil)


    public init(id: UUID, bundleID: String? = nil, name: String, iconPath: String? = nil) {
        self.id = id; self.bundleID = bundleID; self.name = name; self.iconPath = iconPath
    }
}
