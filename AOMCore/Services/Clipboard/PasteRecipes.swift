import Foundation

/// 8.17 (utility spec v2, U01): Paste Recipe Studio. The six fixed rewrites of
/// 8.13 stay as built-in recipes; a person can now stack steps into recipes of
/// their own, try them on sample text, and have one applied by itself when
/// pasting into chosen apps.
///
/// After Pastebot's stacked filters with a live preview (R02), Pure Paste's
/// cleanup options — tracking, invisible characters, footnotes, quotes, line
/// endings, lists, mailto: (R08, R11, R12) — and PastePal's transforms (case,
/// whitespace, tracking; R13, R15). No step runs code the person writes:
/// every step is fixed, offline and deterministic. Find and Replace takes a
/// pattern, which is capped in length, refused when it nests quantifiers or
/// refers back, and stopped after half a second.
public enum PasteRecipeOperation: String, Codable, CaseIterable, Identifiable, Sendable {
    case builtIn
    case trimWhitespace
    case removeBlankLines
    case collapseSpaces
    case joinLines
    case normalizeLineEndings
    case normalizeQuotes
    case normalizeBullets
    case removeHiddenCharacters
    case removeFootnotes
    case removeMailto
    case removeTracking
    case cleanHTML
    case markdownLink
    case lowercase
    case uppercase
    case titleCase
    case sortLines
    case uniqueLines
    case prettyJSON
    case minifyJSON
    case slug
    case findReplace

    public var id: String { rawValue }

    /// The steps the library offers (built-in recipes are added by duplicating them).
    public static var library: [PasteRecipeOperation] { allCases.filter { $0 != .builtIn } }

    public var title: String {
        switch self {
        case .builtIn: return "Built-in Recipe"
        case .trimWhitespace: return "Trim Spaces at Start and End"
        case .removeBlankLines: return "Remove Empty Lines"
        case .collapseSpaces: return "Collapse Repeated Spaces"
        case .joinLines: return "Join Lines into One"
        case .normalizeLineEndings: return "Unix Line Endings"
        case .normalizeQuotes: return "Straight Quotes"
        case .normalizeBullets: return "Bullets as Markdown List"
        case .removeHiddenCharacters: return "Remove Hidden Characters"
        case .removeFootnotes: return "Remove Footnote Marks"
        case .removeMailto: return "Remove mailto:"
        case .removeTracking: return "Remove Link Tracking"
        case .cleanHTML: return "Remove HTML Tags and Entities"
        case .markdownLink: return "Markdown Link"
        case .lowercase: return "lowercase"
        case .uppercase: return "UPPERCASE"
        case .titleCase: return "Title Case"
        case .sortLines: return "Sort Lines A to Z"
        case .uniqueLines: return "Remove Duplicate Lines"
        case .prettyJSON: return "Format JSON"
        case .minifyJSON: return "Compact JSON"
        case .slug: return "URL Slug"
        case .findReplace: return "Find and Replace"
        }
    }

    public var help: String {
        switch self {
        case .builtIn: return "One of the six fixed rewrites"
        case .trimWhitespace: return "Removes spaces and line breaks around the text"
        case .removeBlankLines: return "Keeps only lines with something on them"
        case .collapseSpaces: return "Turns runs of spaces and tabs into one space"
        case .joinLines: return "Puts every line on one line, joined by a space"
        case .normalizeLineEndings: return "Turns Windows and old Mac line endings into \\n"
        case .normalizeQuotes: return "Turns “ ” ‘ ’ into \" and '"
        case .normalizeBullets: return "Turns •, ◦, ▪ and * at a line's start into \"- \""
        case .removeHiddenCharacters: return "Removes zero-width and text-direction characters"
        case .removeFootnotes: return "Removes [1], [12] and ¹²³ marks"
        case .removeMailto: return "mailto:name@example.com becomes name@example.com"
        case .removeTracking: return "Removes utm_, fbclid and other tracking parameters"
        case .cleanHTML: return "Removes tags and turns &amp; and the like into characters"
        case .markdownLink: return "Writes a link as [site](link)"
        case .lowercase: return "Every letter in lowercase"
        case .uppercase: return "Every letter in uppercase"
        case .titleCase: return "The First Letter of Each Word in Capitals"
        case .sortLines: return "Sorts lines A to Z, numbers in order, keeping duplicates"
        case .uniqueLines: return "Keeps the first of each line, in order"
        case .prettyJSON: return "Indents JSON and sorts its keys"
        case .minifyJSON: return "JSON on one line, keys sorted"
        case .slug: return "\"Hello, World!\" becomes hello-world"
        case .findReplace: return "Replaces text you name, or a pattern"
        }
    }

    public var symbol: String {
        switch self {
        case .builtIn: return "wand.and.stars"
        case .trimWhitespace, .collapseSpaces: return "text.alignleft"
        case .removeBlankLines, .joinLines, .normalizeLineEndings: return "return"
        case .normalizeQuotes: return "quote.opening"
        case .normalizeBullets: return "list.bullet"
        case .removeHiddenCharacters: return "eye.slash"
        case .removeFootnotes: return "textformat.superscript"
        case .removeMailto: return "envelope"
        case .removeTracking, .markdownLink: return "link"
        case .cleanHTML: return "chevron.left.forwardslash.chevron.right"
        case .lowercase, .uppercase, .titleCase: return "textformat"
        case .sortLines, .uniqueLines: return "arrow.up.arrow.down"
        case .prettyJSON, .minifyJSON: return "curlybraces"
        case .slug: return "minus"
        case .findReplace: return "magnifyingglass"
        }
    }
}

public struct PasteRecipeStep: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var operation: PasteRecipeOperation
    public var isEnabled: Bool
    /// For `.builtIn`.
    public var builtIn: ClipboardRecipe?
    /// For `.findReplace`.
    public var find: String?
    public var replace: String?
    public var usesPattern: Bool?

    public init(id: UUID = UUID(), _ operation: PasteRecipeOperation, isEnabled: Bool = true,
                builtIn: ClipboardRecipe? = nil, find: String? = nil, replace: String? = nil, usesPattern: Bool? = nil) {
        self.id = id; self.operation = operation; self.isEnabled = isEnabled; self.builtIn = builtIn
        self.find = find; self.replace = replace; self.usesPattern = usesPattern
    }

    public var title: String {
        switch operation {
        case .builtIn: return builtIn?.title ?? operation.title
        case .findReplace:
            guard let find, !find.isEmpty else { return operation.title }
            return "Replace “\(find)” with “\(replace ?? "")”"
        default: return operation.title
        }
    }
}

public struct PasteRecipe: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var note: String
    public var steps: [PasteRecipeStep]
    public var isEnabled: Bool

    public init(id: UUID = UUID(), name: String, note: String = "", steps: [PasteRecipeStep], isEnabled: Bool = true) {
        self.id = id; self.name = name; self.note = note; self.steps = steps; self.isEnabled = isEnabled
    }

    /// Fixed ids so a built-in keeps its identity in app rules.
    public static func builtInID(_ recipe: ClipboardRecipe) -> UUID {
        let ids: [ClipboardRecipe: String] = [
            .cleanText: "8A170000-0000-4000-8000-000000000001", .hiddenCharacters: "8A170000-0000-4000-8000-000000000002",
            .cleanLink: "8A170000-0000-4000-8000-000000000003", .markdownLink: "8A170000-0000-4000-8000-000000000004",
            .sortedLines: "8A170000-0000-4000-8000-000000000005", .prettyJSON: "8A170000-0000-4000-8000-000000000006",
            .spreadsheetCells: "8A170000-0000-4000-8000-000000000007",
        ]
        return UUID(uuidString: ids[recipe]!)!
    }

    /// The rewrites of 8.13 and 9.11, each a recipe of one step.
    public static let builtIns: [PasteRecipe] = ClipboardRecipe.allCases.map {
        PasteRecipe(id: builtInID($0), name: $0.title, note: $0.help,
                    steps: [PasteRecipeStep(id: builtInID($0), .builtIn, builtIn: $0)])
    }

    public var isBuiltIn: Bool { PasteRecipe.builtIns.contains { $0.id == id } }

    /// A copy to edit: new ids, "Name Copy".
    public func duplicate(existingNames: [String]) -> PasteRecipe {
        var name = self.name + " Copy"
        var number = 2
        while existingNames.contains(name) { name = self.name + " Copy \(number)"; number += 1 }
        return PasteRecipe(name: name, note: note, steps: steps.map {
            PasteRecipeStep($0.operation, isEnabled: $0.isEnabled, builtIn: $0.builtIn, find: $0.find,
                            replace: $0.replace, usesPattern: $0.usesPattern)
        })
    }
}

/// "When pasting into Terminal, apply Clean Code".
public struct PasteRecipeAppRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var appName: String
    public var recipeID: UUID

    public init(bundleID: String, appName: String, recipeID: UUID) {
        self.bundleID = bundleID; self.appName = appName; self.recipeID = recipeID
    }
}

public struct PasteRecipeLibrary: Codable, Equatable, Sendable {
    public var version = 1
    public var recipes: [PasteRecipe] = []
    public var appRules: [PasteRecipeAppRule] = []

    public init(recipes: [PasteRecipe] = [], appRules: [PasteRecipeAppRule] = []) {
        self.recipes = recipes; self.appRules = appRules
    }

    /// The built-ins first, then the person's own.
    public var all: [PasteRecipe] { PasteRecipe.builtIns + recipes }

    public func recipe(_ id: UUID) -> PasteRecipe? { all.first { $0.id == id } }

    /// The recipe to apply by itself when pasting into `bundleID`, if any.
    /// A deleted, turned-off or broken recipe means plain old pasting.
    public func autoRecipe(for bundleID: String?) -> PasteRecipe? {
        guard let bundleID, let rule = appRules.first(where: { $0.bundleID == bundleID }),
              let recipe = recipe(rule.recipeID), recipe.isEnabled, PasteRecipeEngine.problem(in: recipe) == nil else { return nil }
        return recipe
    }

    /// Rules pointing at a recipe that no longer exists are dropped.
    public mutating func deleteRecipe(_ id: UUID) {
        recipes.removeAll { $0.id == id }
        appRules.removeAll { $0.recipeID == id }
    }

    /// Back in its place, with the apps that used it unless they use another now.
    public mutating func restoreRecipe(_ recipe: PasteRecipe, from before: PasteRecipeLibrary) {
        guard !recipes.contains(where: { $0.id == recipe.id }) else { return }
        let index = before.recipes.firstIndex { $0.id == recipe.id } ?? recipes.count
        recipes.insert(recipe, at: min(index, recipes.count))
        for rule in before.appRules where rule.recipeID == recipe.id && !appRules.contains(where: { $0.bundleID == rule.bundleID }) {
            setRule(bundleID: rule.bundleID, appName: rule.appName, recipeID: recipe.id)
        }
    }

    public mutating func setRule(bundleID: String, appName: String, recipeID: UUID?) {
        appRules.removeAll { $0.bundleID == bundleID }
        if let recipeID { appRules.append(PasteRecipeAppRule(bundleID: bundleID, appName: appName, recipeID: recipeID)) }
        appRules.sort { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }
}

public enum PasteRecipeError: Error, Equatable, LocalizedError {
    case tooManySteps(limit: Int)
    case noSteps
    case emptyOutput
    case emptyFind
    case patternTooLong(limit: Int)
    case unsafePattern
    case invalidPattern
    case tooSlow
    case step(ClipboardRecipeError)
    case notJSON

    public var errorDescription: String? {
        switch self {
        case .tooManySteps(let limit): return "a recipe can have \(limit) steps at most"
        case .noSteps: return "it has no steps turned on"
        case .emptyOutput: return "the recipe returned no text; choose another recipe"
        case .emptyFind: return "Find and Replace has nothing to find"
        case .patternTooLong(let limit): return "the pattern is longer than \(limit) characters"
        case .unsafePattern: return "the pattern repeats a repeated group or refers back, which can run without end"
        case .invalidPattern: return "the pattern isn't a valid regular expression"
        case .tooSlow: return "the pattern took too long on this text"
        case .step(let error): return error.localizedDescription
        case .notJSON: return "it isn't JSON"
        }
    }
}

/// One step's result in the editor's preview.
public struct PasteRecipeTrace: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case changed, unchanged, off, failed(String), notRun }
    public let stepID: UUID
    public let status: Status
}

public enum PasteRecipeEngine {
    public static let maxSteps = 24
    public static let maxPatternLength = 200
    public static let patternTimeLimit: TimeInterval = 0.5

    /// Why a recipe can't be used at all (shown in the editor; such a recipe
    /// is greyed out in Paste As and never applied by an app rule).
    public static func problem(in recipe: PasteRecipe) -> PasteRecipeError? {
        if recipe.steps.count > maxSteps { return .tooManySteps(limit: maxSteps) }
        let enabled = recipe.steps.filter(\.isEnabled)
        if enabled.isEmpty { return .noSteps }
        for step in enabled {
            if let problem = problem(in: step) { return problem }
        }
        return nil
    }

    public static func problem(in step: PasteRecipeStep) -> PasteRecipeError? {
        switch step.operation {
        case .builtIn: return step.builtIn == nil ? .noSteps : nil
        case .findReplace:
            guard let find = step.find, !find.isEmpty else { return .emptyFind }
            guard step.usesPattern == true else { return nil }
            if find.count > maxPatternLength { return .patternTooLong(limit: maxPatternLength) }
            if isUnsafePattern(find) { return .unsafePattern }
            if AOMRegexCache.regex(find) == nil { return .invalidPattern }
            return nil
        default: return nil
        }
    }

    /// Back-references, and a group that repeats something repeated ("(a+)+",
    /// "(\w*)*", "(x+){2,}") — the shapes that can take exponential time.
    static func isUnsafePattern(_ pattern: String) -> Bool {
        if pattern.range(of: #"\\[1-9]|\\k<"#, options: .regularExpression) != nil { return true }
        return pattern.range(of: #"\((?:[^()\\]|\\.)*[+*}](?:[^()\\]|\\.)*\)\s*(?:[+*]|\{\d*,)"#,
                             options: .regularExpression) != nil
    }

    public static func apply(_ recipe: PasteRecipe, to input: String) throws -> String {
        if let problem = problem(in: recipe) { throw problem }
        var text = input
        for step in recipe.steps where step.isEnabled { text = try apply(step, to: text) }
        return text
    }

    /// The editor's preview: the output (nil if a step failed) and what each step did.
    public static func preview(_ recipe: PasteRecipe, input: String) -> (output: String?, trace: [PasteRecipeTrace]) {
        var text = input
        var trace: [PasteRecipeTrace] = []
        // Too many run nowhere, so none is run here (9.6.2).
        var failed = recipe.steps.count > maxSteps
        for step in recipe.steps {
            // A newer edit asks for another one.
            if Task.isCancelled { return (nil, trace) }
            guard step.isEnabled else { trace.append(.init(stepID: step.id, status: .off)); continue }
            guard !failed else { trace.append(.init(stepID: step.id, status: .notRun)); continue }
            do {
                if let problem = problem(in: step) { throw problem }
                let next = try apply(step, to: text)
                trace.append(.init(stepID: step.id, status: next == text ? .unchanged : .changed))
                text = next
            } catch {
                failed = true
                trace.append(.init(stepID: step.id, status: .failed(error.localizedDescription)))
            }
        }
        if !recipe.steps.contains(where: \.isEnabled) { failed = true }
        return (failed ? nil : text, trace)
    }

    public static func apply(_ step: PasteRecipeStep, to input: String) throws -> String {
        guard input.utf8.count <= ClipboardRecipeEngine.maxInputBytes else {
            throw PasteRecipeError.step(.tooLarge(limit: ClipboardRecipeEngine.maxInputBytes))
        }
        typealias Engine = ClipboardRecipeEngine
        switch step.operation {
        case .builtIn:
            guard let builtIn = step.builtIn else { throw PasteRecipeError.noSteps }
            do { return try Engine.apply(builtIn, to: input) } catch let error as ClipboardRecipeError { throw PasteRecipeError.step(error) }
        case .trimWhitespace: return input.trimmingCharacters(in: .whitespacesAndNewlines)
        case .removeBlankLines:
            return Engine.normalizeLineEndings(input).components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
        case .collapseSpaces:
            return input.replacingOccurrences(of: "[\t \u{00A0}\u{3000}]+", with: " ", options: .regularExpression)
        case .joinLines:
            return Engine.normalizeLineEndings(input).components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        case .normalizeLineEndings: return Engine.normalizeLineEndings(input)
        case .normalizeQuotes:
            return input.replacingOccurrences(of: "[“”„‟″]", with: "\"", options: .regularExpression)
                .replacingOccurrences(of: "[‘’‚‛′]", with: "'", options: .regularExpression)
        case .normalizeBullets:
            return input.replacingOccurrences(of: "(?m)^([ \t]*)[•◦▪▫‣⁃●○■□*·][ \t\u{00A0}\u{3000}]+", with: "$1- ", options: .regularExpression)
        case .removeHiddenCharacters: return Engine.removeHiddenCharacters(input)
        case .removeFootnotes:
            return input.replacingOccurrences(of: "\\[\\d{1,3}\\]|[¹²³⁴⁵⁶⁷⁸⁹⁰]+", with: "", options: .regularExpression)
        case .removeMailto:
            return input.replacingOccurrences(of: "(?i)\\bmailto:", with: "", options: .regularExpression)
        case .removeTracking: return Engine.stripTrackers(in: input)
        case .cleanHTML: return Engine.decodeEntities(Engine.removeHTMLTags(input))
        case .markdownLink:
            guard let link = Engine.markdownLink(from: input) else { throw PasteRecipeError.step(.notALink) }
            return link
        case .lowercase: return input.lowercased()
        case .uppercase: return input.uppercased()
        case .titleCase: return input.capitalized
        case .sortLines:
            let normalized = Engine.normalizeLineEndings(input)
            let trailing = normalized.hasSuffix("\n")
            let lines = (trailing ? String(normalized.dropLast()) : normalized).components(separatedBy: "\n")
            let sorted = lines.enumerated().sorted { lhs, rhs in
                let order = lhs.element.compare(rhs.element, options: [.caseInsensitive, .numeric])
                return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
            }.map(\.element)
            return sorted.joined(separator: "\n") + (trailing ? "\n" : "")
        case .uniqueLines:
            var seen = Set<String>()
            return Engine.normalizeLineEndings(input).components(separatedBy: "\n")
                .filter { $0.isEmpty || seen.insert($0).inserted }.joined(separator: "\n")
        case .prettyJSON:
            do { return try Engine.prettyJSON(input) } catch { throw PasteRecipeError.notJSON }
        case .minifyJSON:
            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = trimmed.first, first == "{" || first == "[", let data = trimmed.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let output = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
                  let string = String(data: output, encoding: .utf8) else { throw PasteRecipeError.notJSON }
            return string
        case .slug:
            let folded = input.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .lowercased()
            var slug = ""
            var dash = false
            for scalar in folded.unicodeScalars {
                if CharacterSet.alphanumerics.contains(scalar) { slug.unicodeScalars.append(scalar); dash = false }
                else if !dash, !slug.isEmpty { slug.append("-"); dash = true }
            }
            while slug.hasSuffix("-") { slug.removeLast() }
            return slug
        case .findReplace:
            guard let find = step.find, !find.isEmpty else { throw PasteRecipeError.emptyFind }
            let replacement = step.replace ?? ""
            guard step.usesPattern == true else { return input.replacingOccurrences(of: find, with: replacement) }
            if let problem = problem(in: step) { throw problem }
            return try replacePattern(find, with: replacement, in: input)
        }
    }

    /// A pattern replacement that gives up after `patternTimeLimit`.
    static func replacePattern(_ pattern: String, with template: String, in input: String,
                               deadline: Date = Date().addingTimeInterval(patternTimeLimit)) throws -> String {
        guard let regex = AOMRegexCache.regex(pattern) else { throw PasteRecipeError.invalidPattern }
        let source = input as NSString
        var ranges: [NSTextCheckingResult] = []
        var timedOut = false
        regex.enumerateMatches(in: input, options: [.reportProgress], range: NSRange(location: 0, length: source.length)) { match, _, stop in
            if Date() > deadline { timedOut = true; stop.pointee = true; return }
            if let match { ranges.append(match) }
        }
        if timedOut { throw PasteRecipeError.tooSlow }
        let output = NSMutableString(string: input)
        for match in ranges.reversed() {
            output.replaceCharacters(in: match.range, with: regex.replacementString(for: match, in: input, offset: 0, template: template))
        }
        return output as String
    }
}

/// The paste path's choice: one of the six fixed rewrites, or a recipe.
public enum ClipboardRewrite: Equatable, Sendable {
    case builtIn(ClipboardRecipe)
    case recipe(PasteRecipe)

    public var title: String {
        switch self {
        case .builtIn(let recipe): return recipe.title
        case .recipe(let recipe): return recipe.name
        }
    }

    public func apply(to text: String) throws -> String {
        let output: String
        switch self {
        case .builtIn(let recipe): output = try ClipboardRecipeEngine.apply(recipe, to: text)
        case .recipe(let recipe): output = try PasteRecipeEngine.apply(recipe, to: text)
        }
        // Only a final rewrite goes to the clipboard. An intermediate step can
        // still yield an empty string for the next step in the editor.
        guard !output.isEmpty else { throw PasteRecipeError.emptyOutput }
        return output
    }
}
