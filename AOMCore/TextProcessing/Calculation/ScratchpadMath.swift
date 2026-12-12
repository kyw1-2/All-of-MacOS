import Foundation

/// Lines that end in "=" get their answer from AOM's calculator.
public enum ScratchpadMath {
    public struct Answer: Equatable {
        public let line: Int
        public let expression: String
        public let answer: String
    }

    public static func answers(in text: String) -> [Answer] {
        var result: [Answer] = []
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasSuffix("="), line.count > 1 else { continue }
            let expression = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
            guard let value = AOMCalculator.evaluate(expression) else { continue }
            result.append(Answer(line: index, expression: expression, answer: value.display))
        }
        return result
    }
}
