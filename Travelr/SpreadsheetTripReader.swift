import Foundation
import CoreXLSX

// MARK: - Reading

/// Turns a CSV, TSV, or .xlsx file into plain rows of strings, one array per
/// sheet. Knows nothing about trips — TripRowMapper does the interpreting.
nonisolated enum SpreadsheetTripReader {

    static func readSheets(at url: URL) throws -> [[[String]]] {
        switch url.pathExtension.lowercased() {
        case "xlsx":
            return try readXLSX(at: url)
        case "tsv":
            return [parseDelimited(try readText(at: url), delimiter: "\t")]
        default:
            let text = try readText(at: url)
            return [parseDelimited(text, delimiter: guessDelimiter(text))]
        }
    }

    // MARK: CSV / TSV

    private static func readText(at url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url) else {
            throw TripImportError.unreadableSpreadsheet
        }
        // Excel on Windows still writes CP-1252 CSVs; UTF-8 first, then that.
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        throw TripImportError.unreadableSpreadsheet
    }

    /// European Excel exports use ";" because "," is their decimal mark.
    static func guessDelimiter(_ text: String) -> Character {
        let header = text.prefix { !$0.isNewline }
        return header.filter { $0 == ";" }.count > header.filter { $0 == "," }.count ? ";" : ","
    }

    /// RFC 4180: quoted fields may contain the delimiter, newlines, and
    /// doubled quotes ("") standing for one quote.
    static func parseDelimited(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character? = nil

        func endField() { row.append(field); field = "" }
        func endRow() {
            endField()
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                rows.append(row)
            }
            row = []
        }

        while let c = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if c == "\"" {
                    let next = iterator.next()
                    if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                } else {
                    field.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                inQuotes = true
            } else if c == delimiter {
                endField()
            } else if c.isNewline {   // "\r\n" is a single Character in Swift
                endRow()
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        // Strip a UTF-8 byte-order mark Excel likes to prepend.
        if let first = rows.first?.first, first.hasPrefix("\u{FEFF}") {
            rows[0][0] = String(first.dropFirst())
        }
        return rows
    }

    // MARK: XLSX (CoreXLSX)

    private static func readXLSX(at url: URL) throws -> [[[String]]] {
        guard let file = XLSXFile(filepath: url.path) else {
            throw TripImportError.unreadableSpreadsheet
        }
        let sharedStrings = try? file.parseSharedStrings()
        guard let columnA = ColumnReference("A") else { return [] }

        var sheets: [[[String]]] = []
        for workbook in try file.parseWorkbooks() {
            for (_, path) in try file.parseWorksheetPathsAndNames(workbook: workbook) {
                let worksheet = try file.parseWorksheet(at: path)
                var rows: [[String]] = []
                for row in worksheet.data?.rows ?? [] {
                    // Cells are sparse — an empty cell is simply missing — so
                    // place each one by its column letter, not its position.
                    var values: [String] = []
                    for cell in row.cells {
                        let column = columnA.distance(to: cell.reference.column)
                        guard column >= 0, column < 200 else { continue }
                        if values.count <= column {
                            values += Array(repeating: "", count: column - values.count + 1)
                        }
                        values[column] = text(of: cell, sharedStrings: sharedStrings)
                    }
                    if values.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        rows.append(values)
                    }
                }
                if !rows.isEmpty { sheets.append(rows) }
            }
        }
        return sheets
    }

    private static func text(of cell: Cell, sharedStrings: SharedStrings?) -> String {
        if let inline = cell.inlineString?.text { return inline }
        if cell.type == .sharedString,
           let sharedStrings,
           let index = cell.value.flatMap(Int.init),
           sharedStrings.items.indices.contains(index) {
            let item = sharedStrings.items[index]
            // Cells with mixed formatting store their text as rich-text runs.
            return item.text ?? item.richText.compactMap(\.text).joined()
        }
        return cell.value ?? ""
    }
}

// MARK: - Interpreting

/// Maps labeled spreadsheet rows onto trip ideas. Pure and synchronous, so
/// it's covered directly by unit tests.
///
/// Expected columns (any order, flexible names, only Name is required):
/// Name · Region · Summary · Types · Best Months · OK Months · Kid Friendly ·
/// Driveable · Permit · Budget · Why Now · Latitude · Longitude
nonisolated enum TripRowMapper {

    enum Field: CaseIterable {
        case name, region, summary, types, bestMonths, okMonths
        case kidFriendly, driveable, permit, budget, whyNow, latitude, longitude

        /// Header spellings, compared after lowercasing and stripping
        /// everything but letters and digits ("Best Months" → "bestmonths").
        var headers: Set<String> {
            switch self {
            case .name:        ["name", "destination", "place", "trip", "tripname", "spot", "idea"]
            case .region:      ["region", "location", "where", "area", "country", "state"]
            case .summary:     ["summary", "description", "notes", "details", "about"]
            case .types:       ["types", "type", "triptype", "triptypes", "category", "categories", "kind", "style"]
            case .bestMonths:  ["bestmonths", "best", "prime", "primemonths", "peak", "peakmonths", "season",
                                "bestseason", "months", "when", "besttime", "besttimetogo"]
            case .okMonths:    ["okmonths", "okaymonths", "shoulder", "shouldermonths", "goodmonths", "alsook",
                                "secondarymonths"]
            case .kidFriendly: ["kidfriendly", "kids", "kidsok", "familyfriendly"]
            case .driveable:   ["driveable", "drivable", "drive", "canidrive"]
            case .permit:      ["permit", "permitrequired", "permits", "needspermit"]
            case .budget:      ["budget", "cost", "price", "budgettier"]
            case .whyNow:      ["whynow", "why", "pitch", "reason", "highlights"]
            case .latitude:    ["latitude", "lat"]
            case .longitude:   ["longitude", "lon", "lng", "long"]
            }
        }
    }

    /// nil when no header row with a Name column turns up in the first few
    /// rows — the caller then treats the sheet as free text.
    static func map(rows: [[String]]) -> [ImportedIdea]? {
        guard let (headerRow, columns) = findHeader(in: rows) else { return nil }

        return rows.dropFirst(headerRow + 1).compactMap { row -> ImportedIdea? in
            func value(_ field: Field) -> String {
                guard let index = columns[field], index < row.count else { return "" }
                return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let name = value(.name)
            guard !name.isEmpty else { return nil }

            let types = parseTypes(value(.types))
            var best = parseMonths(value(.bestMonths))
            var ok = parseMonths(value(.okMonths))
            // A row with no season at all is treated as workable year-round
            // rather than never recommended — and flagged so it gets fixed.
            let missingSeason = best.isEmpty && ok.isEmpty
            if missingSeason { ok = Array(1...12) }
            ok.removeAll { best.contains($0) }
            best.sort()

            var coordinate: Coordinate? = nil
            if let lat = Double(value(.latitude)), let lon = Double(value(.longitude)),
               (-90...90).contains(lat), (-180...180).contains(lon) {
                coordinate = Coordinate(latitude: lat, longitude: lon)
            }

            let destination = Destination(
                id: UUID().uuidString,
                name: name,
                region: value(.region),
                summary: value(.summary),
                tripTypes: types,
                monthFit: Destination.monthFit(prime: best, shoulder: ok),
                kidFriendly: parseBool(value(.kidFriendly)) ?? false,
                permitRequired: parseBool(value(.permit)) ?? false,
                driveableHint: parseBool(value(.driveable)) ?? false,
                budgetTier: parseBudget(value(.budget)) ?? 2,
                whyNow: value(.whyNow),
                coordinate: coordinate)
            return ImportedIdea(destination: destination,
                                needsReview: types.isEmpty || missingSeason)
        }
    }

    private static func findHeader(in rows: [[String]]) -> (Int, [Field: Int])? {
        for (rowIndex, row) in rows.prefix(5).enumerated() {
            var columns: [Field: Int] = [:]
            for (column, cell) in row.enumerated() {
                let key = normalize(cell)
                // First matching column wins, so a later "Notes" can't
                // displace an earlier "Description".
                if let field = Field.allCases.first(where: { $0.headers.contains(key) }),
                   columns[field] == nil {
                    columns[field] = column
                }
            }
            if columns[.name] != nil { return (rowIndex, columns) }
        }
        return nil
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    // MARK: Value parsers

    private static let monthPrefixes = ["jan", "feb", "mar", "apr", "may", "jun",
                                        "jul", "aug", "sep", "oct", "nov", "dec"]

    /// "May-Sep", "Nov–Mar" (wraps), "Jan, Feb", "3/4/5", "Spring",
    /// "late February", "year-round".
    static func parseMonths(_ text: String) -> [Int] {
        let lower = text.lowercased()
        let compact = normalize(lower)
        if ["yearround", "allyear", "anytime", "any", "all", "yearlong"].contains(compact)
            || compact.hasPrefix("yearround") || compact.hasPrefix("allyear") {
            return Array(1...12)
        }

        var months = Set<Int>()
        let unified = lower
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: " to ", with: "-")
            .replacingOccurrences(of: " through ", with: "-")
            .replacingOccurrences(of: " thru ", with: "-")
            .replacingOccurrences(of: " and ", with: ",")
        let tokens = unified.split(whereSeparator: { ",;/&+|".contains($0) })

        for token in tokens {
            let parts = token.split(separator: "-", omittingEmptySubsequences: true)
            if parts.count == 2, let start = month(in: parts[0]), let end = month(in: parts[1]) {
                var m = start
                while true {
                    months.insert(m)
                    if m == end { break }
                    m = m % 12 + 1          // wrap December → January
                }
            } else if let season = season(in: token) {
                months.formUnion(season)
            } else if let m = month(in: token) {
                months.insert(m)
            }
        }
        return months.sorted()
    }

    private static func month(in text: Substring) -> Int? {
        for word in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            if let n = Int(word), (1...12).contains(n) { return n }
            let w = word.lowercased()
            if w.count >= 3, let index = monthPrefixes.firstIndex(where: { w.hasPrefix($0) }) {
                return index + 1
            }
        }
        return nil
    }

    private static func season(in text: Substring) -> [Int]? {
        let w = normalize(String(text))
        switch w {
        case "spring": return [3, 4, 5]
        case "summer": return [6, 7, 8]
        case "fall", "autumn": return [9, 10, 11]
        case "winter": return [12, 1, 2]
        default: return nil
        }
    }

    /// nil = blank or unrecognized, so the caller's default applies.
    static func parseBool(_ text: String) -> Bool? {
        // Checkmark glyphs normalize to "", so look at the raw text first.
        if text.contains("✓") || text.contains("✔") { return true }
        switch normalize(text) {
        case "yes", "y", "true", "1", "x", "ok", "sure": return true
        case "no", "n", "false", "0": return false
        default: return nil
        }
    }

    static func parseBudget(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "$" }) { return min(trimmed.count, 3) }
        if let n = Int(trimmed) { return min(max(n, 1), 3) }
        switch normalize(text) {
        case "low", "cheap", "budget", "inexpensive": return 1
        case "mid", "medium", "moderate", "average": return 2
        case "high", "pricey", "expensive", "luxury", "splurge": return 3
        default: return nil
        }
    }

    private static let typeSynonyms: [TripType: [String]] = [
        .beach: ["beach", "coast", "ocean", "island"],
        .backpacking: ["backpack", "hiking", "hike", "trek", "camping", "thruhike"],
        .hotSprings: ["hotspring", "springs", "soak", "onsen"],
        .snow: ["snow", "ski", "snowboard"],
        .familyResort: ["familyresort", "resort", "family", "allinclusive"],
        .festival: ["festival", "fest", "concert", "music"],
        .roadTrip: ["roadtrip", "road", "drive", "scenicdrive"],
    ]

    static func parseTypes(_ text: String) -> [TripType] {
        var found: [TripType] = []
        for token in text.split(whereSeparator: { ",;/|&+".contains($0) }) {
            let key = normalize(String(token))
            guard !key.isEmpty else { continue }
            // Exact names first ("Road Trip"), then the looser synonyms.
            let match = TripType.allCases.first { normalize($0.rawValue) == key }
                ?? TripType.allCases.first { type in
                    typeSynonyms[type, default: []].contains { key.hasPrefix($0) }
                }
            if let match, !found.contains(match) { found.append(match) }
        }
        return found
    }
}
