import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

public enum PaletteKeepAwakeChoices {
    public struct Choice: Equatable {
        public let id: String
        public let title: String
        public let minutes: Int?
        public let keepDisplay: Bool
        public let aliases: [String]
    }

    public static let all: [Choice] = [
        .init(id: "awake.15", title: "For 15 Minutes", minutes: 15, keepDisplay: false, aliases: ["15", "15m", "15분"]),
        .init(id: "awake.30", title: "For 30 Minutes", minutes: 30, keepDisplay: false, aliases: ["30", "30m", "30분"]),
        .init(id: "awake.60", title: "For 1 Hour", minutes: 60, keepDisplay: false, aliases: ["1h", "60", "1시간"]),
        .init(id: "awake.120", title: "For 2 Hours", minutes: 120, keepDisplay: false, aliases: ["2h", "120", "2시간"]),
        .init(id: "awake.240", title: "For 4 Hours", minutes: 240, keepDisplay: false, aliases: ["4h", "240", "4시간"]),
        .init(id: "awake.480", title: "For 8 Hours", minutes: 480, keepDisplay: false, aliases: ["8h", "480", "8시간"]),
        .init(id: "awake.forever", title: "Until Turned Off", minutes: nil, keepDisplay: false,
              aliases: ["indefinitely", "forever", "무기한", "계속"]),
        .init(id: "awake.display", title: "Keep the Display On Too", minutes: nil, keepDisplay: true,
              aliases: ["display", "screen", "화면 켜기", "화면 유지"]),
    ]
}
