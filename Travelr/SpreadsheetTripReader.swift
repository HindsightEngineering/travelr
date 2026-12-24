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
///
/// Also reads the master destination list's layout: "Destination / Event",
/// Distance Tier (1 short drive · 2 long drive · 3 nonstop · 4 multi-stop),
/// one ✓ column per kind of trip (♨️ Springs, 🌊 Swim, 👙 Cloth-Opt,
/// 🔥 Event, 🏕 Wild, 🎨 Art, 👨‍👩‍👧 Family), 🌈 Femme, and Link.
nonisolated enum TripRowMapper {

    enum Field: CaseIterable {
        case name, region, summary, types, bestMonths, okMonths
        case kidFriendly, driveable, permit, budget, whyNow, latitude, longitude
        // Master-list columns
        case distanceTier, comfort, link
        case springsFlag, swimFlag, clothingOptionalFlag, eventFlag, wildFlag, artFlag

        /// The trip-type flag columns.
        static let flags: [Field] = [.springsFlag, .swimFlag, .clothingOptionalFlag,
                                     .eventFlag, .wildFlag, .artFlag]

        /// Header spellings, compared after lowercasing and stripping
        /// everything but letters and digits ("Best Months" → "bestmonths").
        var headers: Set<String> {
            switch self {
            case .name:        ["name", "destination", "place", "trip", "tripname", "spot", "idea",
                                "destinationevent", "destinationorevent", "placeorevent"]
            case .region:      ["region", "location", "where", "area", "country", "state",
                                "regiongroup", "group"]
            case .summary:     ["summary", "description", "notes", "details", "about"]
            case .types:       ["types", "type", "triptype", "triptypes", "category", "categories", "kind", "style"]
            case .bestMonths:  ["bestmonths", "best", "prime", "primemonths", "peak", "peakmonths", "season",
                                "bestseason", "months", "when", "besttime", "besttimetogo"]
            case .okMonths:    ["okmonths", "okaymonths", "shoulder", "shouldermonths", "goodmonths", "alsook",
                                "secondarymonths"]
            case .kidFriendly: ["kidfriendly", "kids", "kidsok", "familyfriendly", "family"]
            case .driveable:   ["driveable", "drivable", "drive", "canidrive"]
            case .permit:      ["permit", "permitrequired", "permits", "needspermit"]
            case .budget:      ["budget", "cost", "price", "budgettier"]
            case .whyNow:      ["whynow", "why", "pitch", "reason", "highlights"]
            case .latitude:    ["latitude", "lat"]
            case .longitude:   ["longitude", "lon", "lng", "long"]
            case .distanceTier: ["distancetier", "tier", "distance", "traveltier"]
            case .comfort:     ["femme", "femmerating", "femmescale", "comfort", "comfortrating"]
            case .link:        ["link", "url", "website", "web", "links"]
            // Emoji in headers drop out in `normalize`, so "♨️ Springs" → "springs".
            case .springsFlag: ["springs", "hotsprings", "hotspring"]
            case .swimFlag:    ["swim", "swimming", "beachswim", "water"]
            case .clothingOptionalFlag: ["clothopt", "clothingoptional", "naturist", "nude", "co"]
            case .eventFlag:   ["event", "events", "festival", "festivals", "fest"]
            case .wildFlag:    ["wild", "wilderness", "outdoors"]
            case .artFlag:     ["art", "arts", "culture", "artculture"]
            }
        }
    }

    /// nil when no header row with a Name column turns up in the first few
    /// rows — the caller then treats the sheet as free text.
    static func map(rows: [[String]]) -> [ImportedIdea]? {
        guard let (headerRow, columns) = findHeader(in: rows) else { return nil }
        // Labelled columns no field reads ("Vibe", "Who with") — passed along
        // as context when a row needs the on-device model.
        let mapped = Set(columns.values)
        let otherHeaders: [(Int, String)] = rows[headerRow].enumerated().compactMap { index, cell in
            let label = cell.trimmingCharacters(in: .whitespacesAndNewlines)
            return mapped.contains(index) || normalize(label).isEmpty ? nil : (index, label)
        }

        return rows.dropFirst(headerRow + 1).compactMap { row -> ImportedIdea? in
            func value(_ field: Field) -> String {
                guard let index = columns[field], index < row.count else { return "" }
                return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let name = value(.name)
            guard !name.isEmpty else { return nil }

            var types = parseTypes(value(.types))
            for type in flagTypes(columns: columns, value: value,
                                  text: name + " " + value(.summary)) where !types.contains(type) {
                types.append(type)
            }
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

            let tier = parseTier(value(.distanceTier))
            let rawLink = value(.link)
            let destination = Destination(
                id: UUID().uuidString,
                name: name,
                region: value(.region),
                summary: value(.summary),
                tripTypes: types,
                monthFit: Destination.monthFit(prime: best, shoulder: ok),
                kidFriendly: parseBool(value(.kidFriendly)) ?? false,
                permitRequired: parseBool(value(.permit)) ?? false,
                driveableHint: parseBool(value(.driveable)) ?? (tier?.mode == .drive),
                budgetTier: parseBudget(value(.budget)) ?? 2,
                whyNow: value(.whyNow),
                coordinate: coordinate,
                travelLabel: tier?.label ?? "",
                travelMode: tier?.mode ?? .unknown,
                comfort: parseComfort(value(.comfort)),
                // "Link" cells are often display text over a hyperlink, which
                // isn't read here — keep only real URLs typed into the cell.
                link: rawLink.hasPrefix("http://") || rawLink.hasPrefix("https://") ? rawLink : "")
            // Anything typed that didn't parse, or missing that the
            // recommender needs, is handed to the on-device model.
            var unclear: [String: String] = [:]
            func flag(_ field: Field, _ label: String, when failed: Bool) {
                let raw = value(field)
                if !raw.isEmpty && failed { unclear[label] = raw }
            }
            flag(.bestMonths, "Best Months", when: best.isEmpty)
            flag(.okMonths, "OK Months", when: parseMonths(value(.okMonths)).isEmpty)
            if missingSeason && value(.bestMonths).isEmpty && value(.okMonths).isEmpty {
                unclear["Best Months"] = "(blank)"
            }
            let unknownTypes = unrecognizedTypeTokens(value(.types))
            if !unknownTypes.isEmpty { unclear["Trip Types"] = unknownTypes.joined(separator: ", ") }
            if types.isEmpty && unclear["Trip Types"] == nil { unclear["Trip Types"] = "(blank)" }
            flag(.distanceTier, "Distance Tier", when: tier == nil)
            flag(.comfort, "Femme / Comfort", when: destination.comfort == .unknown)
            flag(.budget, "Budget", when: parseBudget(value(.budget)) == nil)
            flag(.kidFriendly, "Kid Friendly", when: parseBool(value(.kidFriendly)) == nil)
            flag(.permit, "Permit", when: parseBool(value(.permit)) == nil)
            flag(.driveable, "Driveable", when: parseBool(value(.driveable)) == nil)

            var otherColumns: [String: String] = [:]
            for (index, label) in otherHeaders where index < row.count {
                let text = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { otherColumns[label] = String(text.prefix(200)) }
            }

            return ImportedIdea(destination: destination,
                                needsReview: types.isEmpty || missingSeason,
                                unclear: unclear,
                                otherColumns: otherColumns)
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

    private static let monthNames = ["january", "february", "march", "april", "may", "june",
                                     "july", "august", "september", "october", "november", "december"]

    /// "May-Sep", "Nov–Mar" (wraps), "Jan, Feb", "3/4/5", "Spring",
    /// "late February", "year-round", "mid-Aug–Dec (low water)",
    /// "Jun–Sep or Dec–Mar", "Memorial Day weekend", "holidays".
    static func parseMonths(_ text: String) -> [Int] {
        let lower = text.lowercased()
        let compact = normalize(lower)
        if ["yearround", "allyear", "anytime", "any", "all", "yearlong"].contains(compact)
            || compact.hasPrefix("yearround") || compact.hasPrefix("allyear") {
            return Array(1...12)
        }

        // Parenthetical notes ("(permit)", "(Feb = Nude Festival)") qualify
        // the season rather than define it, and their hyphens ("year-round
        // locals") would break range parsing.
        var stripped = lower.replacingOccurrences(of: #"\([^)]*\)"#, with: " ",
                                                  options: .regularExpression)
        if stripped.trimmingCharacters(in: .whitespaces).isEmpty { stripped = lower }

        var months = Set<Int>()
        let unified = stripped
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: " to ", with: "-")
            .replacingOccurrences(of: " through ", with: "-")
            .replacingOccurrences(of: " thru ", with: "-")
            .replacingOccurrences(of: " and ", with: ",")
            .replacingOccurrences(of: " or ", with: ",")
        let tokens = unified.split(whereSeparator: { ",;/&+|".contains($0) })

        for token in tokens {
            // "mid-Aug–Dec" splits into three parts; the range runs from the
            // first month named to the last.
            let parts = token.split(separator: "-", omittingEmptySubsequences: true)
            let named = parts.compactMap { month(in: $0) }
            if named.count >= 2, let start = named.first, let end = named.last {
                var m = start
                while true {
                    months.insert(m)
                    if m == end { break }
                    m = m % 12 + 1          // wrap December → January
                }
            } else if let only = named.first {
                months.insert(only)
            } else if let season = season(in: token) {
                months.formUnion(season)
            }
        }
        return months.sorted()
    }

    /// A month named by number, abbreviation ("Sep", "Sept") or full name —
    /// but not words that merely start like one ("Mardi Gras", "Marathon").
    private static func month(in text: Substring) -> Int? {
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        // A name beats a number: "1 June" is June, not January.
        for word in words {
            let w = word.lowercased()
            guard w.count >= 3 else { continue }
            if let index = monthNames.firstIndex(where: { $0.hasPrefix(w) }) {
                return index + 1
            }
        }
        return words.lazy.compactMap { Int($0) }.first { (1...12).contains($0) }
    }

    /// Seasons and the holidays events are usually pinned to, by word.
    private static func season(in text: Substring) -> [Int]? {
        var found = Set<Int>()
        for word in text.split(whereSeparator: { !$0.isLetter }).map({ $0.lowercased() }) {
            switch word {
            case "spring": found.formUnion([3, 4, 5])
            case "summer": found.formUnion([6, 7, 8])
            case "fall", "autumn": found.formUnion([9, 10, 11])
            case "winter": found.formUnion([12, 1, 2])
            case "memorial": found.insert(5)
            case "labor", "labour": found.insert(9)
            case "thanksgiving": found.insert(11)
            case "christmas", "xmas": found.insert(12)
            case "holiday", "holidays": found.formUnion([11, 12])
            default: break
            }
        }
        return found.isEmpty ? nil : found.sorted()
    }

    // MARK: Master-list columns

    /// "1 · Short road trip" → drive, labelled "Short road trip".
    static func parseTier(_ text: String) -> (mode: TravelMode, label: String)? {
        // The leading number, whole — so a "Distance" column of miles ("120")
        // isn't read as tier 1.
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let tier = Int(String(trimmed.prefix(while: \.isNumber))),
              (1...4).contains(tier) else { return nil }
        let afterDot = text.split(separator: "·", maxSplits: 1).dropFirst().first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let defaults = ["Short road trip", "Long road trip", "Nonstop flight", "Multi-stop flight"]
        let mode: TravelMode = tier <= 2 ? .drive : tier == 3 ? .nonstop : .connecting
        return (mode, afterDot.isEmpty ? defaults[tier - 1] : afterDot)
    }

    static func parseComfort(_ text: String) -> ComfortRating {
        switch normalize(text) {
        case "celebrated": .celebrated
        case "welcome", "welcoming", "accepted": .welcome
        case "mixed": .mixed
        case "nottypical", "notwelcome": .notTypical
        default: .unknown
        }
    }

    /// A ✓, an emoji, or any other mark counts — only blank or an explicit
    /// "no" doesn't.
    static func isMarked(_ text: String) -> Bool {
        if let bool = parseBool(text) { return bool }
        return !text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static let beachWords: Set<String> = [
        "beach", "beaches", "cove", "coves", "coast", "bay", "island", "islands", "sea",
        "ocean", "playa", "cala", "calas", "reef", "atoll", "shore", "strand", "sandbar"]

    /// Trip types from the ✓ columns. 🌊 Swim becomes Beach when the row
    /// sounds coastal and Swim & Lakes otherwise; snow is picked up from the
    /// name or summary, since the master list has no snow column.
    static func flagTypes(columns: [Field: Int], value: (Field) -> String,
                          text: String) -> [TripType] {
        guard Field.flags.contains(where: { columns[$0] != nil }) else { return [] }
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        var types: [TripType] = []
        if isMarked(value(.springsFlag)) { types.append(.hotSprings) }
        if isMarked(value(.swimFlag)) {
            types.append(words.isDisjoint(with: beachWords) ? .lakes : .beach)
        }
        if isMarked(value(.clothingOptionalFlag)) { types.append(.clothingOptional) }
        if isMarked(value(.eventFlag)) { types.append(.festival) }
        if isMarked(value(.wildFlag)) {
            types.append(.hiking)
            if words.contains(where: { $0.hasPrefix("backpack") || $0 == "overnight" || $0 == "trek" }) {
                types.append(.backpacking)
            }
        }
        if isMarked(value(.artFlag)) { types.append(.culture) }
        if words.contains("snow") || words.contains("ski") || words.contains("sledding") {
            types.append(.snow)
        }
        return types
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
        .backpacking: ["backpack", "trek", "camping", "thruhike"],
        .hiking: ["hike", "hiking", "dayhike", "trail"],
        .lakes: ["lake", "swim"],
        .culture: ["culture", "food", "art"],
        .familyVisit: ["visitfamily", "relatives"],
        .clothingOptional: ["clothopt", "naturist", "nude"],
        .hotSprings: ["hotspring", "springs", "soak", "onsen"],
        .snow: ["snow", "ski", "snowboard"],
        .familyResort: ["familyresort", "resort", "family", "allinclusive"],
        .festival: ["festival", "fest", "concert", "music"],
        .roadTrip: ["roadtrip", "road", "drive", "scenicdrive"],
    ]

    /// Pieces of a Types cell that match no trip type ("museum").
    static func unrecognizedTypeTokens(_ text: String) -> [String] {
        text.split(whereSeparator: { ",;/|&+".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !normalize($0).isEmpty && parseTypes($0).isEmpty }
    }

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
