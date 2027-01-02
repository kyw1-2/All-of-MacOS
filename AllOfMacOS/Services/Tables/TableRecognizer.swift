import AOMCore
import CoreGraphics
import Foundation
import Vision

/// 9.4 (Copy Table): the tables of a picture. macOS 26 and later has a reader
/// that returns rows and cells; before that, and when that reader sees no
/// table, the cells are worked out from where the text stands.
enum TableRecognizer {
    struct Reading: Equatable {
        var tables: [RecognizedTable]
        /// Worked out from positions, so a cell may be wrong.
        var isEstimate: Bool
    }

    static func read(_ image: CGImage, options: TextRecognitionOptions) async throws -> Reading {
        let languages = options.languages.isEmpty
            ? TextCaptureLanguages.priorityList(selected: [], automatic: true)
            : TextCaptureLanguages.priorityList(selected: options.languages, automatic: false)
        if #available(macOS 26.0, *), let tables = try? await documentTables(image, languages: languages), !tables.isEmpty {
            return Reading(tables: tables, isEstimate: false)
        }
        try Task.checkCancellation()
        let result = try await TextRecognitionService.recognize(image, options: options)
        let table = RecognizedTable(TableLayout.rows(result.lines))
        return Reading(tables: table.isEmpty ? [] : [table], isEstimate: true)
    }

    // MARK: macOS 26

    @available(macOS 26.0, *)
    static func documentTables(_ image: CGImage, languages: [String]) async throws -> [RecognizedTable] {
        var request = RecognizeDocumentsRequest()
        let supported = request.supportedRecognitionLanguages.map(\.minimalIdentifier)
        request.textRecognitionOptions.recognitionLanguages = usable(languages, supported: supported).map(Locale.Language.init(identifier:))
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        let observations = try await request.perform(on: image)
        return observations.flatMap { $0.document.tables }.map(table).filter { !$0.isEmpty }
    }

    /// The person's languages this Mac's reader knows, best first.
    static func usable(_ languages: [String], supported: [String]) -> [String] {
        let known = Set(supported)
        return languages.filter { known.contains(Locale.Language(identifier: $0).minimalIdentifier) }
    }

    /// A merged cell keeps its text in its first cell; the rest stay blank.
    @available(macOS 26.0, *)
    private static func table(_ found: DocumentObservation.Container.Table) -> RecognizedTable {
        let cells = found.rows.flatMap { $0 }
        let height = (cells.map(\.rowRange.upperBound).max() ?? -1) + 1
        let width = (cells.map(\.columnRange.upperBound).max() ?? -1) + 1
        var rows = [[String]](repeating: [String](repeating: "", count: width), count: height)
        for cell in cells { rows[cell.rowRange.lowerBound][cell.columnRange.lowerBound] = cell.content.text.transcript }
        return RecognizedTable(rows)
    }
}
