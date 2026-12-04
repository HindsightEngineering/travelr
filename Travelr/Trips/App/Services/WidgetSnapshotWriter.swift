import Foundation
import SwiftData
import WeShouldGoDomain
import WidgetKit

/// Shared App Group files read by the widget extension.
enum AppGroup {
    static let identifier = "group.com.kylehamilton.weshouldgo"
    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
    static var snapshotURL: URL? { container?.appending(path: "widget-snapshot.json") }
    /// Packing items checked off from the interactive widget, applied by the app on next launch/foreground.
    static var checkoffsURL: URL? { container?.appending(path: "widget-checkoffs.json") }
}

/// Writes the widget snapshot after every save/sync and reloads only the affected kinds (spec §6.9).
@MainActor
final class WidgetSnapshotWriter: RepositoryObserver {
    private unowned let app: AppModel
    private var last: WidgetSnapshot?
    private var debounceTask: Task<Void, Never>?

    init(app: AppModel) {
        self.app = app
        last = Self.read()
    }

    func repositoryDidSave(_ summary: SaveSummary) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    func write() {
        let trips = (try? app.context.fetch(FetchDescriptor<Trip>())) ?? []
        let me = UUID(storage: UserDefaults.standard.string(forKey: DeviceSettingsKey.meTravelerID) ?? "")
        let snapshot = WidgetSnapshotBuilder.make(trips: trips.filter { !app.isPendingDeletion($0.id) }, me: me,
                                                  airports: ReferenceData.airports) { $0.symbol }
        let kinds = snapshot.changedKinds(from: last)
        guard !kinds.isEmpty, let url = AppGroup.snapshotURL else { return }
        do {
            try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
            last = snapshot
            for kind in kinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        } catch {
            print("Widget snapshot write failed: \(error)")
        }
    }

    /// Applies packing check-offs made in the widget.
    func applyWidgetCheckoffs() {
        guard let url = AppGroup.checkoffsURL, let data = try? Data(contentsOf: url),
              let toggled = try? JSONDecoder().decode([UUID: Bool].self, from: data), !toggled.isEmpty else { return }
        let ids = Array(toggled.keys)
        let items = (try? app.context.fetch(FetchDescriptor<PackingItem>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        for item in items {
            if let packed = toggled[item.id] { item.isPacked = packed }
        }
        try? FileManager.default.removeItem(at: url)
        app.repository.trySave()
    }

    private static func read() -> WidgetSnapshot? {
        guard let url = AppGroup.snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}
