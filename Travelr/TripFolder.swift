import SwiftUI
import UniformTypeIdentifiers

/// ============================================================
/// TRIP FOLDER — adapted from Coriander's WatchedFolder (v3.10)
/// ============================================================
/// Trip ideas live in a folder OUTSIDE the app — spreadsheets, PDFs,
/// screenshots. The person points at that folder once, and every time
/// the app opens, anything new is offered for import.
///
/// Three things make this more than a directory listing:
///
///  • ACCESS. A folder picked with `fileImporter` is security-scoped, and
///    the grant does not survive a launch — only a bookmark does. So the
///    bookmark is what gets persisted, and every read re-resolves it and
///    brackets the work in start/stopAccessingSecurityScopedResource.
///
///  • iCLOUD. Files in that folder may not be on this device at all.
///    They surface either under their real name with a `.notDownloaded`
///    status, or as a `.Name.pdf.icloud` placeholder stub. Both are
///    normalized here, and reads go through NSFileCoordinator so the
///    importer never sees half a file.
///
///  • MEMORY. Without a record of what has already been offered, every
///    launch would re-present the same files forever. The ledger below
///    is what makes "new" mean new.
///
/// Reading a file is NOT done here: discovered files are handed to
/// TripImportManager, and TripImportCoordinator inserts the results
/// through its dedup gate.
nonisolated enum TripFolder {

    /// Not private: the library view binds it with `@AppStorage` so menu
    /// labels update the moment a folder is picked, instead of waiting
    /// for some unrelated redraw.
    static let bookmarkKey = "tripFolderBookmark"
    private static let seenKey = "tripFolderSeen"
    /// On = new files are imported as soon as they're found, without the
    /// review sheet. Bound with `@AppStorage` by the library view.
    static let autoImportKey = "tripFolderAutoImport"

    /// Max directory depth below the trip folder. Ideas filed by region
    /// or by year sit one or two levels down; past four we are almost
    /// certainly walking something that isn't a trip collection.
    private static let maxDepth = 4

    /// Hard stop, so a folder pointed at the root of iCloud Drive can't
    /// turn every app launch into a full filesystem walk.
    private static let maxEntries = 2000

    // MARK: - Types

    enum FileKind: String, Sendable, Hashable {
        case pdf, image, spreadsheet

        var icon: String {
            switch self {
            case .pdf: "doc.richtext"
            case .image: "photo"
            case .spreadsheet: "tablecells"
            }
        }
    }

    /// One importable file found in the watched folder. Sendable and
    /// free of any URL bookkeeping the UI shouldn't care about.
    struct DiscoveredFile: Identifiable, Sendable, Hashable {
        /// Path relative to the watched folder — also the ledger key, so
        /// moving a file to a different subfolder re-offers it (correct:
        /// that's a different location, and the dedup gate will catch it
        /// if the contents are already in the library).
        let relativePath: String
        let url: URL
        let displayName: String
        /// 0 when the file isn't downloaded yet and its size is unknown.
        let byteCount: Int
        let kind: FileKind

        var id: String { relativePath }

        /// Folders between the trip folder and the file; empty at the
        /// top level. Shown as a caption so two "Ideas.pdf"s in
        /// different subfolders are tellable apart.
        var subfolder: String {
            relativePath.split(separator: "/").dropLast()
                .joined(separator: " / ")
        }
    }

    /// Identifiable wrapper so a batch can drive an iOS 27
    /// `confirmationDialog(item:)` directly.
    struct Batch: Identifiable {
        let id = UUID()
        let files: [DiscoveredFile]
    }

    enum FolderError: LocalizedError {
        case unavailable
        case downloadTimedOut(String)

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "The trip folder couldn't be opened. Pick it again in Settings."
            case .downloadTimedOut(let name):
                "\"\(name)\" didn't finish downloading from iCloud in time."
            }
        }
    }

    // MARK: - Bookmark

    /// Cheap enough to call from a view body — it only checks for the
    /// presence of the bookmark, without paying to resolve it.
    static var isConfigured: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    /// Persists the picked folder and forgets the previous folder's
    /// ledger — "already offered" is only meaningful per folder.
    static func setFolder(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        // NOTE: `.withSecurityScope` is a macOS-only creation option. On
        // iOS a plain bookmark taken from a document-picker URL resolves
        // back security-scoped on its own.
        let data = try url.bookmarkData()
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: seenKey)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: seenKey)
    }

    /// The watched folder's name, for menu labels. nil when none is set.
    static var folderName: String? {
        resolve()?.lastPathComponent
    }

    private static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            return nil
        }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data,
                                 bookmarkDataIsStale: &isStale) else {
            return nil
        }
        // A stale bookmark still resolves; it just won't keep resolving.
        // Re-cut it now so a renamed or relocated folder doesn't quietly
        // stop being watched some launch later.
        if isStale {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData() {
                UserDefaults.standard.set(fresh, forKey: bookmarkKey)
            }
        }
        return url
    }

    /// Opens the folder's security scope. The returned URL MUST be passed
    /// to `endAccess` — an unbalanced start leaks a kernel resource, and
    /// enough leaks cost the app its ability to open scoped files at all.
    ///
    /// Child URLs inherit the parent folder's scope while it's open, so
    /// one bracket around a whole import batch covers every file in it.
    static func beginAccess() -> URL? {
        guard let url = resolve() else { return nil }
        return url.startAccessingSecurityScopedResource() ? url : nil
    }

    static func endAccess(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }

    // MARK: - "Already offered" ledger

    /// A path is offered exactly once, whether it was imported or
    /// declined. Deliberately NOT re-offered when the file is edited in
    /// place: re-importing would add a second library entry rather than
    /// update the first, which is worse than missing the edit.
    static func markSeen(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        var all = seenPaths()
        all.formUnion(paths)
        if let data = try? JSONEncoder().encode(all.sorted()) {
            UserDefaults.standard.set(data, forKey: seenKey)
        }
    }

    /// Makes every file eligible again ("Re-import Everything"). Safe
    /// because the import's dedup gate skips ideas already in the list.
    static func forgetSeen() {
        UserDefaults.standard.removeObject(forKey: seenKey)
    }

    private static func seenPaths() -> Set<String> {
        guard let data = UserDefaults.standard.data(forKey: seenKey),
              let list = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(list)
    }

    // MARK: - Scanning

    /// Walks the watched folder and returns importable files that haven't
    /// been offered before.
    ///
    /// The walk is synchronous, blocking file I/O — worse, on iCloud it
    /// can block on the file provider. So it goes to a global queue
    /// rather than a cooperative thread, the same way TripImportManager
    /// treats Vision's `perform()`. (Iterating an NSEnumerator directly
    /// from an async context is also unavailable in Swift 6.)
    static func scan() async -> [DiscoveredFile] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: walk())
            }
        }
    }

    private static func walk() -> [DiscoveredFile] {
        guard let root = beginAccess() else { return [] }
        defer { endAccess(root) }

        let keys: [URLResourceKey] = [
            .isDirectoryKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey
        ]

        // NOTE: `.skipsHiddenFiles` is deliberately NOT used. Undownloaded
        // iCloud files can appear as `.Name.pdf.icloud`, which that option
        // would hide — the exact files most worth surfacing. Dotfiles are
        // filtered by hand below instead.
        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]) else { return [] }

        let alreadySeen = seenPaths()
        let rootPath = root.standardizedFileURL.path
        var found: [DiscoveredFile] = []
        var inspected = 0

        for case let entry as URL in walker {
            inspected += 1
            if inspected > maxEntries { break }

            let values = try? entry.resourceValues(forKeys: Set(keys))

            if values?.isDirectory == true {
                if walker.level >= maxDepth { walker.skipDescendants() }
                continue
            }

            let name = realName(for: entry)
            guard !name.hasPrefix("."),                    // .DS_Store etc.
                  let kind = fileKind(ofFileNamed: name) else { continue }

            // For a placeholder, the importable item lives at the REAL
            // name — the dotted stub is just how it's stored on disk.
            let canonical = entry.deletingLastPathComponent()
                .appendingPathComponent(name)

            var relative = canonical.standardizedFileURL.path
            if relative.hasPrefix(rootPath) {
                relative = String(relative.dropFirst(rootPath.count))
            }
            relative = relative.trimmingCharacters(in: .init(charactersIn: "/"))
            guard !relative.isEmpty, !alreadySeen.contains(relative) else {
                continue
            }

            // Not on this device yet — ask for it now so the download has
            // a head start on the person tapping Import. The coordinated
            // read in copyToTemp blocks for the rest if it isn't done.
            let status = (try? canonical.resourceValues(
                forKeys: [.ubiquitousItemDownloadingStatusKey]))?
                .ubiquitousItemDownloadingStatus
            if status == .notDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(
                    at: canonical)
            }

            found.append(DiscoveredFile(
                relativePath: relative,
                url: canonical,
                displayName: name,
                byteCount: values?.fileSize ?? 0,
                kind: kind))
        }

        return found.sorted { $0.relativePath < $1.relativePath }
    }

    /// nil = not something we can import.
    ///
    /// Classified from the FILENAME rather than `.contentTypeKey`,
    /// because a `.icloud` placeholder's content type describes the stub,
    /// not the trip ideas inside it. Spreadsheets are matched by
    /// extension: only CSV, TSV, and .xlsx (via CoreXLSX) can be read —
    /// legacy .xls and Numbers files have no reader and are left alone.
    static func fileKind(ofFileNamed name: String) -> FileKind? {
        let ext = (name as NSString).pathExtension.lowercased()
        if ["csv", "tsv", "xlsx"].contains(ext) { return .spreadsheet }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else {
            return nil
        }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        return nil
    }

    /// Maps `.Chili.pdf.icloud` back to `Chili.pdf`; leaves any other
    /// name alone.
    private static func realName(for url: URL) -> String {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return name }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    // MARK: - Reading

    /// Gets one file out of the watched folder and into a local temp
    /// copy that ImportManager can read, or throws rather than waiting
    /// forever.
    ///
    /// Why a copy at all: TripImportManager reads with `Data(contentsOf:)`,
    /// which on an iCloud file that hasn't synced returns the
    /// placeholder stub without complaint — you'd get a trip idea with no
    /// content. The temp copy also keeps the original filename, which is
    /// the fallback name for an idea that can't be read.
    ///
    /// Why not just a coordinated read: the first version of this used
    /// `NSFileCoordinator.coordinate(readingItemAt:)` alone and WEDGED
    /// the import. That call blocks until the file provider produces the
    /// file, with no timeout and no cancellation — so one file that
    /// never downloads hangs the whole batch behind a modal spinner.
    /// Worse, the download it was waiting on had been requested during
    /// the scan and then abandoned when the scan closed its security
    /// scope, so nothing was driving it. Now the download is requested
    /// and awaited EXPLICITLY, on a deadline, inside the caller's scope.
    ///
    /// The caller must be holding the folder's security scope.
    static func materialize(_ file: DiscoveredFile,
                            timeout: Duration = .seconds(45)) async throws -> URL {
        try await ensureLocal(file, timeout: timeout)
        return try await copyOut(file, timeout: timeout)
    }

    /// Waits — bounded — for an iCloud file to actually exist on this
    /// device. Returns immediately for ordinary local files, which
    /// report no ubiquitous status at all.
    private static func ensureLocal(_ file: DiscoveredFile,
                                    timeout: Duration) async throws {
        func downloadingStatus() -> URLUbiquitousItemDownloadingStatus? {
            (try? file.url.resourceValues(
                forKeys: [.ubiquitousItemDownloadingStatusKey]))?
                .ubiquitousItemDownloadingStatus
        }

        // `.downloaded` means a complete but stale copy is present —
        // readable, so don't make the person wait for a newer one.
        func isReadable(_ status: URLUbiquitousItemDownloadingStatus?) -> Bool {
            status == nil || status == .current || status == .downloaded
        }

        if isReadable(downloadingStatus()) { return }

        try? FileManager.default.startDownloadingUbiquitousItem(at: file.url)

        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(250))
            if isReadable(downloadingStatus()) { return }
        }
        throw FolderError.downloadTimedOut(file.displayName)
    }

    /// The copy itself. Still coordinated — that's the correct way to
    /// read a file another process may be writing — but under a time
    /// limit, with a plain copy as the fallback, so coordination can
    /// never be the thing that hangs an import again.
    private static func copyOut(_ file: DiscoveredFile,
                                timeout: Duration) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        // The coordinated copy writes into its OWN subfolder. If it
        // times out it may still be copying in the background, so the
        // fallback must never hand back (or overwrite) that file — a
        // half-written PDF would be imported as a corrupt idea and
        // then marked seen for good.
        let staging = folder.appendingPathComponent("coordinated", isDirectory: true)
        try FileManager.default.createDirectory(
            at: staging, withIntermediateDirectories: true)
        let coordinatedTarget = staging.appendingPathComponent(file.displayName)
        let fallbackTarget = folder.appendingPathComponent(file.displayName)

        do {
            return try await coordinatedCopy(from: file.url,
                                             to: coordinatedTarget,
                                             timeout: timeout)
        } catch {
            // The coordinator is wedged or refused. The file is already
            // known to be local at this point, so an uncoordinated copy
            // to a separate path is a reasonable last resort — far
            // better than hanging.
            try FileManager.default.copyItem(at: file.url, to: fallbackTarget)
            return fallbackTarget
        }
    }

    /// Resumes a continuation exactly once, whichever side gets there
    /// first: the copy finishing, or the deadline.
    private final class OneShot<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, any Error>?
        init(_ continuation: CheckedContinuation<T, any Error>) {
            self.continuation = continuation
        }
        func resume(with result: Result<T, any Error>) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(with: result)
        }
    }

    /// `coordinate` blocks, so it gets a real thread rather than one of
    /// the cooperative pool's — the same reasoning as the Vision call in
    /// TripImportManager. A wedged coordinator can't be cancelled, so this
    /// races it against a deadline and returns on whichever comes
    /// first. (A task group can't do this: it waits for every child,
    /// including the uncancellable one, before returning.) A wedged
    /// coordinator leaks one thread; the deadline keeps the IMPORT moving.
    private static func coordinatedCopy(from source: URL,
                                        to target: URL,
                                        timeout: Duration) async throws -> URL {
        let name = source.lastPathComponent
        return try await withCheckedThrowingContinuation { continuation in
            let once = OneShot(continuation)
            let seconds = Double(timeout.components.seconds)
                + Double(timeout.components.attoseconds) / 1e18
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                once.resume(with: .failure(FolderError.downloadTimedOut(name)))
            }
            DispatchQueue.global(qos: .userInitiated).async {
                var coordinationError: NSError?
                var copyError: Error?
                NSFileCoordinator().coordinate(readingItemAt: source,
                                               options: .withoutChanges,
                                               error: &coordinationError) { readable in
                    do {
                        try FileManager.default.copyItem(at: readable, to: target)
                    } catch {
                        copyError = error
                    }
                }
                if let coordinationError {
                    once.resume(with: .failure(coordinationError))
                } else if let copyError {
                    once.resume(with: .failure(copyError))
                } else {
                    once.resume(with: .success(target))
                }
            }
        }
    }

    /// Removes a temp copy and the throwaway directory around it.
    static func discardTemp(_ url: URL) {
        var folder = url.deletingLastPathComponent()
        // Coordinated copies sit one level deeper (see copyOut).
        if folder.lastPathComponent == "coordinated" {
            folder = folder.deletingLastPathComponent()
        }
        try? FileManager.default.removeItem(at: folder)
    }
}

// ============================================================
// REVIEW SHEET
// ============================================================
/// What turned up in the trip folder, for confirmation before anything
/// is imported. A folder of travel stuff tends to accumulate things that
/// aren't trip ideas (tickets, receipts), so nothing is imported unasked.
struct TripFolderSheet: View {
    let files: [TripFolder.DiscoveredFile]

    /// (chosen, declined). Declined files are recorded as offered so they
    /// don't reappear on every launch; dismissing without importing
    /// records nothing and leaves the whole batch pending.
    let onImport: ([TripFolder.DiscoveredFile],
                   [TripFolder.DiscoveredFile]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>

    init(files: [TripFolder.DiscoveredFile],
         onImport: @escaping ([TripFolder.DiscoveredFile],
                              [TripFolder.DiscoveredFile]) -> Void) {
        self.files = files
        self.onImport = onImport
        // Everything checked by default — the common case is "yes, import
        // these," and unchecking the odd stray is less work than ticking
        // twelve boxes.
        _selected = State(initialValue: Set(files.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(files) { file in
                        row(file)
                    }
                } header: {
                    HStack {
                        Text("\(selected.count) of \(files.count) selected")
                        Spacer()
                        Button(selected.count == files.count ? "None" : "All") {
                            selected = selected.count == files.count
                                ? []
                                : Set(files.map(\.id))
                        }
                        .textCase(nil)
                        .font(.caption.weight(.semibold))
                    }
                } footer: {
                    Text("Files you leave unchecked won't be offered again. Trip ideas already in your list are skipped automatically.")
                }
            }
            .navigationTitle("New in Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not Now") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import (\(selected.count))") {
                        let chosen = files.filter { selected.contains($0.id) }
                        let declined = files.filter { !selected.contains($0.id) }
                        onImport(chosen, declined)
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
    }

    private func row(_ file: TripFolder.DiscoveredFile) -> some View {
        let isOn = selected.contains(file.id)
        return Button {
            if isOn { selected.remove(file.id) } else { selected.insert(file.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                    .imageScale(.large)
                Image(systemName: file.kind.icon)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.displayName)
                        .foregroundStyle(.primary)
                    if !file.subfolder.isEmpty || file.byteCount > 0 {
                        Text(caption(for: file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isOn ? "Double tap to skip this file"
                                : "Double tap to import this file")
    }

    private func caption(for file: TripFolder.DiscoveredFile) -> String {
        var parts: [String] = []
        if !file.subfolder.isEmpty { parts.append(file.subfolder) }
        if file.byteCount > 0 {
            parts.append(file.byteCount.formatted(.byteCount(style: .file)))
        }
        return parts.joined(separator: " · ")
    }
}
