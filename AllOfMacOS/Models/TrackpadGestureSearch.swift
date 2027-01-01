import Foundation

/// 9.16: finding a gesture by its words in any order, in English ("swipe 3
/// left") or Korean ("세 손가락 왼쪽 쓸기").
extension TrackpadGesture {
    private static let korean: [String: String] = [
        "finger": "손가락 손가락으로", "fingers": "손가락 손가락으로", "1": "한", "single": "한 1", "2": "두", "3": "세", "4": "네", "5": "다섯",
        "swipe": "쓸기 쓸어 밀기 스와이프", "slide": "쓸기 밀기 미끄러지기", "pinch": "꼬집기 핀치", "in": "오므리기 모으기", "out": "벌리기 펴기",
        "rotate": "돌리기 회전", "tap": "탭 톡", "double": "더블 두번 연속", "click": "클릭 누르기", "press": "누른 누르고", "drag": "끌기 드래그",
        "up": "위 위로 위쪽", "down": "아래 아래로 아래쪽", "left": "왼쪽 왼쪽으로 좌", "right": "오른쪽 오른쪽으로 우", "top": "위 위쪽 상단",
        "bottom": "아래 아래쪽 하단", "middle": "가운데 중간", "edge": "가장자리 끝", "corner": "모서리 구석", "circle": "원 동그라미",
        "clockwise": "시계 방향", "counter-clockwise": "반시계 방향", "triangle": "삼각형 세모", "draw": "그리기", "force": "세게 꾹 포스",
        "long": "길게 오래", "touch": "대기 터치", "start": "시작", "release": "떼기", "last": "마지막", "scroll": "스크롤", "tiptap": "팁탭",
        "modifier": "보조", "key": "키",
    ]
    /// A one-letter number is that word, not the start of another ("세게").
    private static let numbers: Set<String> = ["한", "두", "세", "네", "1", "2", "3", "4", "5"]

    private static let words: [TrackpadGesture: Set<String>] = Dictionary(uniqueKeysWithValues: allCases.map { gesture in
        let own = gesture.rawValue.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map(String.init)
        return (gesture, Set(own + own.flatMap { (korean[$0] ?? "").split(separator: " ").map(String.init) }))
    })

    /// Every word typed begins one of the gesture's.
    func isFound(by query: String) -> Bool {
        if rawValue.localizedCaseInsensitiveContains(query) { return true }
        let typed = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return !typed.isEmpty && typed.allSatisfy(has)
    }

    func has(_ word: String) -> Bool {
        let own = Self.words[self] ?? []
        return own.contains(word) || (!Self.numbers.contains(word) && own.contains { $0.hasPrefix(word) })
    }

    static func found(_ query: String) -> [TrackpadGesture] {
        // "3손가락" and "세손가락" too.
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return allCases }
        return HangulLayoutConverter.found(query) { text in
            let spaced = text.replacingOccurrences(of: "([1-5]|한|두|세|네|다섯)(?=손)", with: "$1 ", options: .regularExpression)
            let typed = spaced.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
            return allCases.filter { gesture in
                gesture.rawValue.localizedCaseInsensitiveContains(spaced) || (!typed.isEmpty && typed.allSatisfy(gesture.has))
            }
        }
    }
}
