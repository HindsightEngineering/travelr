import AppIntents
import Foundation
import WidgetKit
#if os(iOS)
import ActivityKit
#endif

// ⚠️ Mirrors of app types. Keep in sync with:
//   - WeShouldGoDomain/Timeline/WidgetSnapshot.swift (WidgetSnapshot)
//   - WeShouldGo/App/Services/DriveLiveActivity.swift (DriveActivityAttributes)
//   - WeShouldGo/App/Services/WidgetSnapshotWriter.swift (AppGroup paths)
// TODO: link WeShouldGoDomain into this target and delete the snapshot mirror.

enum AppGroup {
    static let identifier = "group.com.kylehamilton.weshouldgo"
    static var container: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) }
    static var snapshotURL: URL? { container?.appending(path: "widget-snapshot.json") }
    static var checkoffsURL: URL? { container?.appending(path: "widget-checkoffs.json") }
}

struct WidgetSnapshot: Codable {
    struct TripSummary: Codable {
        var id: UUID
        var title: String
        var destination: String
        var startDate: Date
        var endDate: Date
        var isInProgress: Bool
        var coverThumbnail: Data?

        /// Whole days from `date` (here) to the start and to the end. The app may not have run since
        /// the snapshot was written, so the widget works these out itself instead of trusting it.
        func days(from date: Date) -> (toStart: Int, toEnd: Int) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let today = calendar.date(from: Calendar.current.dateComponents([.year, .month, .day], from: date)) ?? date
            return (calendar.dateComponents([.day], from: today, to: startDate).day ?? 0,
                    calendar.dateComponents([.day], from: today, to: endDate).day ?? 0)
        }
    }

    struct Entry: Codable, Identifiable {
        var id: String
        var title: String
        var symbol: String
        var start: Date?
        var end: Date?
        var timeZoneID: String
    }

    struct PackingItem: Codable, Identifiable {
        var id: UUID
        var name: String
        var isPacked: Bool
    }

    struct Packing: Codable {
        var tripTitle: String
        var listName: String
        var packed: Int
        var total: Int
        var items: [PackingItem]
    }

    struct Stats: Codable {
        var year: Int
        var flightSeconds: Double
        var driveSeconds: Double
    }

    var version: Int
    var generatedAt: Date
    var nextTrip: TripSummary?
    var todayTripTitle: String?
    var upcomingEntries: [Entry]
    var packing: Packing?
    var stats: Stats?

    static func load() -> WidgetSnapshot? {
        guard let url = AppGroup.snapshotURL, let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data), snapshot.version == 1 else { return nil }
        return snapshot
    }

    func save() {
        guard let url = AppGroup.snapshotURL, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static let sample = WidgetSnapshot(
        version: 1, generatedAt: .now,
        nextTrip: TripSummary(id: UUID(), title: "Maui spring break", destination: "Maui, Hawaii",
                              startDate: Calendar.current.date(byAdding: .day, value: 23, to: .now) ?? .now,
                              endDate: Calendar.current.date(byAdding: .day, value: 29, to: .now) ?? .now,
                              isInProgress: false, coverThumbnail: nil),
        todayTripTitle: nil,
        upcomingEntries: [
            Entry(id: "1", title: "Alaska AS 819 · SAN → OGG", symbol: "airplane", start: .now.addingTimeInterval(3600), end: nil, timeZoneID: "America/Los_Angeles"),
            Entry(id: "2", title: "Check in · Kaanapali condo", symbol: "bed.double.fill", start: .now.addingTimeInterval(5 * 3600), end: nil, timeZoneID: "Pacific/Honolulu"),
        ],
        packing: Packing(tripTitle: "Maui", listName: "Beach", packed: 3, total: 8, items: [
            PackingItem(id: UUID(), name: "Swimsuits", isPacked: false),
            PackingItem(id: UUID(), name: "Reef-safe sunscreen", isPacked: false),
            PackingItem(id: UUID(), name: "Sun hats", isPacked: true),
        ]),
        stats: Stats(year: Calendar.current.component(.year, from: .now), flightSeconds: 38 * 3600, driveSeconds: 52 * 3600)
    )
}

/// Checks off a packing item from the interactive widget (spec §6.9). The app applies the
/// change to the store the next time it becomes active; the widget updates immediately.
struct TogglePackingItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Packing Item"
    static let isDiscoverable = false

    @Parameter(title: "Item") var itemID: String

    init() {}
    init(itemID: UUID) { self.itemID = itemID.uuidString }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: itemID), var snapshot = WidgetSnapshot.load(), var packing = snapshot.packing,
              let index = packing.items.firstIndex(where: { $0.id == id }) else { return .result() }
        packing.items[index].isPacked.toggle()
        let isPacked = packing.items[index].isPacked
        packing.packed += isPacked ? 1 : -1
        snapshot.packing = packing
        snapshot.save()

        var pending: [UUID: Bool] = [:]
        if let url = AppGroup.checkoffsURL, let data = try? Data(contentsOf: url) {
            pending = (try? JSONDecoder().decode([UUID: Bool].self, from: data)) ?? [:]
        }
        pending[id] = isPacked
        if let url = AppGroup.checkoffsURL, let data = try? JSONEncoder().encode(pending) {
            try? data.write(to: url, options: .atomic)
        }
        return .result()
    }
}

#if os(iOS)
struct DriveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var nextStop: String
        var eta: Date
        var nextOption: String?
    }

    var legTitle: String
    var tripTitle: String
}
#endif
