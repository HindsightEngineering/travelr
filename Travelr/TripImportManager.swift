import Foundation
import UIKit
// The OCR request is created here and handed to exactly one background
// queue (see recognizeText), so Vision's missing Sendable marks are safe.
@preconcurrency import Vision
import PDFKit
import ImageIO

/// Errors surfaced to the UI — no silent nil returns.
nonisolated enum TripImportError: LocalizedError {
    case unreadableImage
    case unreadablePDF
    case unreadableSpreadsheet
    case nothingFound

    var errorDescription: String? {
        switch self {
        case .unreadableImage:       "That image couldn't be read."
        case .unreadablePDF:         "That PDF couldn't be opened."
        case .unreadableSpreadsheet: "That spreadsheet couldn't be read. Only CSV, TSV, and .xlsx are supported."
        case .nothingFound:          "No trip ideas were found in that file."
        }
    }
}

/// One idea read out of a file, not yet saved.
nonisolated struct ImportedIdea: Sendable {
    var destination: Destination
    var needsReview: Bool
    /// Cells that didn't parse cleanly, keyed by column label ("Best Months"
    /// → "spring (dates semi-secret)"); "(blank)" means the value is missing.
    /// ImportResolver asks the on-device model to fill these in.
    var unclear: [String: String] = [:]
    /// The row's other columns that no field reads, as extra context.
    var otherColumns: [String: String] = [:]
    /// What the on-device model inferred, saved to the idea's notes.
    var importNote: String = ""
}

/// Full import pipeline, adapted from Coriander's ImportManager:
/// file in → text (+ page image) → trip ideas out.
///
///  • Spreadsheets are read row-by-row by SpreadsheetTripReader — no
///    model needed when the columns are labeled.
///  • PDFs and photos go through the same text extraction Coriander uses
///    (embedded text layer, falling back to Vision OCR), then
///    AITripAnalyzer reads the page image and text together.
///
/// CONCURRENCY: `nonisolated` static methods run on the cooperative pool,
/// not the main actor (this target defaults to MainActor isolation), so
/// PDF rasterizing, OCR, and spreadsheet parsing stay off the main thread.
/// The caller inserts the results on the main actor.
nonisolated enum TripImportManager {

    static func importFile(at url: URL,
                           kind: TripFolder.FileKind) async throws -> [ImportedIdea] {
        let fallbackName = url.deletingPathExtension().lastPathComponent
        switch kind {
        case .spreadsheet:
            return try await importSpreadsheet(at: url, fallbackName: fallbackName)
        case .pdf:
            guard let data = try? Data(contentsOf: url) else { throw TripImportError.unreadablePDF }
            return try await importPDF(data: data, fallbackName: fallbackName)
        case .image:
            guard let data = try? Data(contentsOf: url) else { throw TripImportError.unreadableImage }
            return try await importPhoto(data: data, fallbackName: fallbackName)
        }
    }

    // MARK: - Spreadsheet import

    static func importSpreadsheet(at url: URL,
                                  fallbackName: String) async throws -> [ImportedIdea] {
        let sheets = try SpreadsheetTripReader.readSheets(at: url)

        var ideas: [ImportedIdea] = []
        var unlabeledText: [String] = []
        for rows in sheets {
            if let mapped = TripRowMapper.map(rows: rows) {
                // Cells the mapper couldn't read go to the on-device model.
                ideas += await ImportResolver.resolve(mapped)
            } else {
                // No recognizable header row — hand the sheet to the model
                // as plain text rather than dropping it.
                unlabeledText.append(rows.map { $0.joined(separator: " | ") }
                                         .joined(separator: "\n"))
            }
        }

        // Sheets without a header row are only worth reading when nothing
        // else in the file was — in a workbook that has a proper list, they're
        // notes, summaries or "how to use" tabs, not more trips.
        if ideas.isEmpty && !unlabeledText.isEmpty {
            let text = unlabeledText.joined(separator: "\n\n")
            ideas += await analyzed(image: nil, text: text, fallbackName: fallbackName)
        }

        guard !ideas.isEmpty else { throw TripImportError.nothingFound }
        return ideas
    }

    // MARK: - Photo import

    static func importPhoto(data: Data, fallbackName: String) async throws -> [ImportedIdea] {
        guard let cgImage = uprightImage(from: data) else { throw TripImportError.unreadableImage }
        let text = await recognizeText(in: cgImage)
        return await analyzed(image: cgImage, text: text, fallbackName: fallbackName)
    }

    /// The photo turned the right way up. iPhone photos are stored sideways with a rotation tag,
    /// which a bare CGImage ignores — so text in portrait photos was read lying on its side.
    private static func uprightImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - Pasted text

    /// A pasted list or note. Cells copied from a spreadsheet are read by column; anything else goes
    /// to the on-device model, and without one each line becomes an idea to review.
    static func importText(_ text: String) async throws -> [ImportedIdea] {
        let lines = listLines(in: text)
        guard !lines.isEmpty else { throw TripImportError.nothingFound }

        if text.contains("\t") {
            let rows = text.split(whereSeparator: \.isNewline).map { line in
                line.split(separator: "\t", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
            if let mapped = TripRowMapper.map(rows: rows), !mapped.isEmpty {
                return await ImportResolver.resolve(mapped)
            }
        }

        // The model reads a limited amount and returns at most 12 ideas, so long lists go in parts.
        var ideas: [ImportedIdea] = []
        for start in stride(from: 0, to: min(lines.count, 200), by: 10) {
            let part = Array(lines[start..<min(start + 10, lines.count)])
            if let read = await AITripAnalyzer.analyze(image: nil, text: part.joined(separator: "\n")), !read.isEmpty {
                ideas += read
            } else {
                ideas += part.map(placeholder)
            }
        }
        return ideas
    }

    /// Non-empty lines without their bullets, numbers or check boxes.
    static func listLines(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            var item = Substring(line.trimmingCharacters(in: .whitespaces))
            for box in ["- [ ]", "- [x]", "- [X]"] where item.hasPrefix(box) { item = item.dropFirst(box.count) }
            item = item.drop { "•◦▪‣–—-*☐☑✓".contains($0) || $0.isWhitespace }
            // "3. Zion" and "3) Zion", but not "49er Trail" or "4.5 mile loop".
            let digits = item.prefix { $0.isNumber }
            let rest = item.dropFirst(digits.count)
            if !digits.isEmpty, let mark = rest.first, mark == "." || mark == ")",
               rest.dropFirst().first?.isWhitespace ?? true {
                item = rest.dropFirst()
            }
            let cleaned = item.trimmingCharacters(in: .whitespaces)
            return cleaned.isEmpty ? nil : cleaned
        }
    }

    /// "Zion — go in spring" → an idea named Zion, with the whole line kept as its summary.
    private static func placeholder(for line: String) -> ImportedIdea {
        var name = line
        for separator in [" — ", " – ", " - ", ": "] {
            if let range = name.range(of: separator) { name = String(name[..<range.lowerBound]) }
        }
        let destination = Destination(
            id: UUID().uuidString, name: String(name.prefix(80)), region: "",
            summary: name == line ? "" : line, tripTypes: [], monthFit: [:],
            kidFriendly: false, permitRequired: false, driveableHint: false,
            budgetTier: 2, whyNow: "", coordinate: nil)
        return ImportedIdea(destination: destination, needsReview: true)
    }

    // MARK: - PDF import

    static func importPDF(data: Data, fallbackName: String) async throws -> [ImportedIdea] {
        guard let doc = PDFDocument(data: data) else {
            throw TripImportError.unreadablePDF
        }

        // Strategy 1: the embedded text layer. Instant, exact — works for
        // any digitally produced PDF.
        var text = doc.string ?? ""

        // Strategy 2: fewer than ~40 chars of text layer almost always means
        // a scan. Rasterize pages and OCR them instead.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 40 {
            text = await ocrScannedPDF(doc)
        }

        // Page 1 rasterized large enough for the model to read, same as
        // Coriander. Later pages still reach it through the text.
        let pageImage = doc.page(at: 0)?
            .thumbnail(of: CGSize(width: 1200, height: 1600), for: .mediaBox)
            .cgImage
        return await analyzed(image: pageImage, text: text, fallbackName: fallbackName)
    }

    // MARK: - Model pass, with a floor

    /// The model's reading when Apple Intelligence is available. Otherwise
    /// one idea named after the file, holding the text it found, flagged
    /// for review — so nothing in the folder silently vanishes.
    private static func analyzed(image: CGImage?, text: String,
                                 fallbackName: String) async -> [ImportedIdea] {
        if let ideas = await AITripAnalyzer.analyze(image: image, text: text),
           !ideas.isEmpty {
            return ideas
        }

        let summary = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(4)
            .joined(separator: " ")
        let destination = Destination(
            id: UUID().uuidString,
            name: fallbackName,
            region: "",
            summary: String(summary.prefix(280)),
            tripTypes: [],
            monthFit: [:],
            kidFriendly: false,
            permitRequired: false,
            driveableHint: false,
            budgetTier: 2,
            whyNow: "",
            coordinate: nil)
        return [ImportedIdea(destination: destination, needsReview: true)]
    }

    // MARK: - Vision OCR (from Coriander's ImportManager)

    /// Wraps VNRecognizeTextRequest in async/await. Every path resumes the
    /// continuation exactly once — a `try?` around `perform` once leaked it
    /// in Coriander and hung the import forever.
    private static func recognizeText(in cgImage: CGImage) async -> String {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                guard error == nil else {
                    continuation.resume(returning: "")
                    return
                }
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true

            // perform() is synchronous and can take seconds — run it on a
            // background queue rather than blocking a cooperative thread.
            DispatchQueue.global(qos: .userInitiated).async {
                let handler = VNImageRequestHandler(cgImage: cgImage)
                do {
                    try handler.perform([request])
                    // Success path resumes inside the request callback above.
                } catch {
                    // Failure path resumes HERE — the callback will not fire.
                    continuation.resume(returning: "")
                }
            }
        }
    }

    /// OCR fallback for scanned PDFs: rasterize each page and run text
    /// recognition. The page cap keeps a long scanned guidebook from
    /// taking minutes.
    private static func ocrScannedPDF(_ doc: PDFDocument, maxPages: Int = 10) async -> String {
        var pages: [String] = []
        for i in 0..<min(doc.pageCount, maxPages) {
            guard let cgImage = doc.page(at: i)?
                .thumbnail(of: CGSize(width: 1200, height: 1600), for: .mediaBox)
                .cgImage else { continue }
            pages.append(await recognizeText(in: cgImage))
        }
        return pages.joined(separator: "\n")
    }
}
