import Foundation
import SwiftData

public enum WeShouldGoSchema {
    /// Trips and household data.
    public static let mainModels: [any PersistentModel.Type] = [
        Trip.self, Transport.self, Lodging.self, Place.self, ItineraryItem.self,
        PackingList.self, PackingItem.self, Attachment.self, Note.self, Reminder.self,
        Traveler.self, PackingTemplate.self, HouseholdSettings.self,
    ]

    /// Travel IDs: kept in a separate store file, the local twin of the private "travel-ids" zone.
    public static let travelIDModels: [any PersistentModel.Type] = [
        TrustedTravelerProgram.self, LoyaltyAccount.self, PassportInfo.self, RedressNumber.self,
    ]

    public static var models: [any PersistentModel.Type] { mainModels + travelIDModels }

    /// Local stores only — sync is our own layer (DECISIONS.md D1), never SwiftData mirroring.
    /// `url` is the main store; Travel IDs go next to it in `TravelIDs.store`.
    public static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let main = Schema(mainModels)
        let ids = Schema(travelIDModels)
        let configurations: [ModelConfiguration]
        if inMemory {
            configurations = [
                ModelConfiguration("main", schema: main, isStoredInMemoryOnly: true, cloudKitDatabase: .none),
                ModelConfiguration("travel-ids", schema: ids, isStoredInMemoryOnly: true, cloudKitDatabase: .none),
            ]
        } else {
            let mainURL = url ?? URL.applicationSupportDirectory.appending(path: "default.store")
            let idsURL = mainURL.deletingLastPathComponent().appending(path: "TravelIDs.store")
            configurations = [
                ModelConfiguration("main", schema: main, url: mainURL, cloudKitDatabase: .none),
                ModelConfiguration("travel-ids", schema: ids, url: idsURL, cloudKitDatabase: .none),
            ]
            protect(idsURL)
        }
        return try ModelContainer(for: Schema(models), configurations: configurations)
    }

    /// Complete file protection for the Travel IDs store and its journal files (spec §4).
    public static func protect(_ storeURL: URL) {
        #if os(iOS)
        let manager = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            let path = storeURL.path() + suffix
            if manager.fileExists(atPath: path) {
                try? manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: path)
            }
        }
        #endif
    }
}
