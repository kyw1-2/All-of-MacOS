import Foundation

/// nettop observations are structured CSV; a quoted process name may
/// contain a comma. Reject malformed scope instead of attributing its
/// sockets to an earlier process.
enum NettopCSV {
    static func fields(_ line: Substring) -> [String]? {
        if !line.contains("\"") {
            return line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        }
        enum State: Equatable { case start, plain, quoted, closed }
        var state = State.start
        var field = "", fields: [String] = []
        for char in line {
            switch state {
            case .start:
                if char == "\"" { state = .quoted }
                else if char == "," { fields.append("") }
                else { state = .plain; field.append(char) }
            case .plain:
                if char == "," { fields.append(field); field = ""; state = .start }
                else if char == "\"" { return nil }
                else { field.append(char) }
            case .quoted:
                if char == "\"" { state = .closed } else { field.append(char) }
            case .closed:
                if char == "\"" { state = .quoted; field.append(char) }
                else if char == "," { fields.append(field); field = ""; state = .start }
                else { return nil }
            }
        }
        guard state != .quoted else { return nil }
        fields.append(field)
        return fields
    }

    static func process(_ first: String) -> (name: String, pid: Int)? {
        guard let dot = first.lastIndex(of: "."), dot != first.startIndex,
              let pid = Int(first[first.index(after: dot)...]), pid >= 0,
              Int32(exactly: pid) != nil else { return nil }
        return (String(first[..<dot]), pid)
    }
}
