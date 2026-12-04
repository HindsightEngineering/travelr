import SwiftUI
import SwiftData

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

    /// Skips an idea whose name and region already exist, so re-saving a
    /// spreadsheet or re-importing the folder never duplicates trips.
    private func insertOrSkip(_ idea: ImportedIdea, sourceFile: String,
                              context: ModelContext) async {
        let key = TripIdea.dedupKey(name: idea.destination.name,
                                    region: idea.destination.region)
        let existing = FetchDescriptor<TripIdea>(predicate: #Predicate { $0.dedupKey == key })
        guard (try? context.fetchCount(existing)) == 0 else { return }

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
