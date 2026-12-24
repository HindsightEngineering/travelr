import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

/// Drives folder imports for the whole app: finds new files, asks (or
/// imports straight away when auto-import is on), and saves the ideas
/// through one dedup gate.
@Observable
final class TripImportCoordinator {

    /// New files waiting for the person's OK in TripFolderSheet.
    var pendingBatch: TripFolder.Batch?
    var isImporting = false
    var status: String?
    /// Shown in an alert once an import finishes with problems.
    var lastError: String?
    /// What a one-off import (photo, file, paste) added.
    var lastResult: String?

    func checkFolder(context: ModelContext) async {
        guard TripFolder.isConfigured, !isImporting, pendingBatch == nil else { return }
        let files = await TripFolder.scan()
        guard !files.isEmpty else { return }

        if UserDefaults.standard.bool(forKey: TripFolder.autoImportKey) {
            await importFiles(files, declined: [], context: context)
        } else {
            pendingBatch = TripFolder.Batch(files: files)
        }
    }

    func importFiles(_ chosen: [TripFolder.DiscoveredFile],
                     declined: [TripFolder.DiscoveredFile],
                     context: ModelContext) async {
        TripFolder.markSeen(declined.map(\.relativePath))
        guard !chosen.isEmpty, !isImporting else { return }

        // One security-scope bracket around the whole batch — child URLs
        // inherit the folder's grant while it's open.
        guard let root = TripFolder.beginAccess() else {
            lastError = TripFolder.FolderError.unavailable.localizedDescription
            return
        }
        defer { TripFolder.endAccess(root) }

        isImporting = true
        defer { isImporting = false; status = nil }

        var imported: [String] = []
        var failures: [String] = []
        for (index, file) in chosen.enumerated() {
            status = "Importing \(index + 1) of \(chosen.count)…"
            do {
                let temp = try await TripFolder.materialize(file)
                defer { TripFolder.discardTemp(temp) }
                let ideas = try await TripImportManager.importFile(at: temp, kind: file.kind)
                for idea in ideas {
                    await insertOrSkip(idea, sourceFile: file.relativePath, context: context)
                }
                imported.append(file.relativePath)
            } catch {
                failures.append("\(file.displayName): \(error.localizedDescription)")
            }
        }

        // Failed files are deliberately NOT marked seen, so they're offered
        // again next time (an iCloud download that timed out, say).
        TripFolder.markSeen(imported)
        try? context.save()
        if !failures.isEmpty {
            lastError = failures.joined(separator: "\n")
        }
    }

    // MARK: One-off imports

    /// What `fileImporter` offers: the same kinds of file the trip folder reads.
    static let fileTypes: [UTType] = [.pdf, .image, .commaSeparatedText, .tabSeparatedText]
        + [UTType(filenameExtension: "xlsx")].compactMap { $0 }

    func importPicked(_ urls: [URL], context: ModelContext) async {
        await importEach(urls, context: context, name: \.lastPathComponent) { url in
            guard let kind = TripFolder.fileKind(ofFileNamed: url.lastPathComponent) else { throw TripImportError.nothingFound }
            // Files picked outside the app's folder are only readable between these two calls.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try await TripImportManager.importFile(at: url, kind: kind)
        }
    }

    func importPhotos(_ photos: [PhotosPickerItem], context: ModelContext) async {
        await importEach(photos, context: context, name: { _ in String(localized: "Photo") }) { photo in
            guard let data = try await photo.loadTransferable(type: Data.self) else { throw TripImportError.unreadableImage }
            return try await TripImportManager.importPhoto(data: data, fallbackName: String(localized: "Photo idea"))
        }
    }

    func importText(_ text: String, context: ModelContext) async {
        await importEach([text], context: context, name: { _ in String(localized: "Pasted list") }) {
            try await TripImportManager.importText($0)
        }
    }

    private func importEach<Item>(_ items: [Item], context: ModelContext, name: (Item) -> String,
                                  read: (Item) async throws -> [ImportedIdea]) async {
        guard !items.isEmpty, !isImporting else { return }
        isImporting = true
        defer { isImporting = false; status = nil }

        var added = 0, skipped = 0
        var failures: [String] = []
        for (index, item) in items.enumerated() {
            status = items.count == 1 ? "Importing…" : "Importing \(index + 1) of \(items.count)…"
            do {
                for idea in try await read(item) {
                    if await insertOrSkip(idea, sourceFile: name(item), context: context) { added += 1 } else { skipped += 1 }
                }
            } catch {
                failures.append("\(name(item)): \(error.localizedDescription)")
            }
        }
        try? context.save()
        if failures.isEmpty {
            lastResult = Self.summary(added: added, skipped: skipped)
        } else {
            lastError = failures.joined(separator: "\n")
        }
    }

    static func summary(added: Int, skipped: Int) -> String {
        let new = added == 1 ? "1 idea added." : "\(added) ideas added."
        guard skipped > 0 else { return new }
        return new + (skipped == 1 ? " 1 was already on your list." : " \(skipped) were already on your list.")
    }

    /// Skips an idea whose name and region already exist, so re-saving a
    /// spreadsheet or re-importing the folder never duplicates trips.
    @discardableResult
    private func insertOrSkip(_ idea: ImportedIdea, sourceFile: String,
                              context: ModelContext) async -> Bool {
        let key = TripIdea.dedupKey(name: idea.destination.name,
                                    region: idea.destination.region)
        let existing = FetchDescriptor<TripIdea>(predicate: #Predicate { $0.dedupKey == key })
        guard (try? context.fetchCount(existing)) == 0 else { return false }

        var destination = idea.destination
        if destination.coordinate == nil {
            // Best effort: without a coordinate the source's own
            // "driveable" answer is used instead of distance from home.
            destination.coordinate = await PlaceLookup.coordinate(for: destination)
        }
        let saved = TripIdea(destination: destination,
                             sourceFile: sourceFile,
                             needsReview: idea.needsReview)
        if !idea.importNote.isEmpty { saved.notes = idea.importNote }
        context.insert(saved)
        return true
    }
}

// MARK: - Presentation

extension View {
    /// The review sheet, progress banner, and error alert for folder
    /// imports. Applied to every screen that can be on top (main screen
    /// and Settings) with `isActive` true only for the topmost, because
    /// SwiftUI can't present a sheet from a view that's already covered.
    func tripImportUI(_ importer: TripImportCoordinator, isActive: Bool = true) -> some View {
        modifier(TripImportUI(importer: importer, isActive: isActive))
    }
}

private struct TripImportUI: ViewModifier {
    let importer: TripImportCoordinator
    let isActive: Bool
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { isActive ? importer.pendingBatch : nil },
                set: { importer.pendingBatch = $0 })) { batch in
                TripFolderSheet(files: batch.files) { chosen, declined in
                    Task { await importer.importFiles(chosen, declined: declined, context: context) }
                }
            }
            .alert("Some files couldn't be imported",
                   isPresented: Binding(
                    get: { isActive && importer.lastError != nil },
                    set: { if !$0 { importer.lastError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importer.lastError ?? "")
            }
            .alert("Import Finished",
                   isPresented: Binding(
                    get: { isActive && importer.lastResult != nil },
                    set: { if !$0 { importer.lastResult = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importer.lastResult ?? "")
            }
            .safeAreaInset(edge: .bottom) {
                if isActive, let status = importer.status {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(status).font(.footnote)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 8)
                }
            }
    }
}
