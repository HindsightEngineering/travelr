import Foundation

/// Device-local settings — never synced (spec §3).
enum DeviceSettingsKey {
    /// "This is me" traveler; fallback until the share-participant mapping exists (Phase 2).
    static let meTravelerID = "device.meTravelerID"
    static let tripSort = "device.tripSort"
    static let tripSortAscending = "device.tripSortAscending"
    static let hasCompletedOnboarding = "device.hasCompletedOnboarding"
    static let collapsedCards = "device.collapsedCards"
}

extension UUID {
    /// For @AppStorage strings that hold an optional UUID.
    init?(storage: String) {
        guard !storage.isEmpty else { return nil }
        self.init(uuidString: storage)
    }
}
