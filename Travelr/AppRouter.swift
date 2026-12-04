import SwiftUI
import AppIntents

/// Every tab: Travelr's Finder and idea list, plus the trip planner's
/// Trips, Family and Search (from We Should Go). `explore` is kept for the
/// planner's code, which reserves it for a later AI tab.
enum AppTab: Hashable {
    case finder, trips, ideas, family, search, explore
}

/// App-wide navigation state, so entry points outside a view — the
/// Action Button, widgets, Siri, `travelr://` links — can drive the UI.
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var selectedTab: AppTab = .finder
    var showQuickAdd = false
    var showSettings = false

    /// True while any sheet is up; the folder-import UI waits for it.
    var isPresentingSheet: Bool { showQuickAdd || showSettings }

    func open(_ screen: TravelrScreen) {
        switch screen {
        case .addIdea:
            showSettings = false
            showQuickAdd = true
        case .trips:
            // "Trip Ideas" in Shortcuts — the idea list.
            selectedTab = .ideas
        case .finder:
            selectedTab = .finder
        case .plan:
            // "Trip Plan" — the planned trips.
            selectedTab = .trips
        }
    }

    /// Set by `travelr://trip/<id>` (widgets, notifications); the trip
    /// planner opens it.
    var pendingTripID: UUID?

    /// travelr://add-idea, travelr://trips, travelr://finder, travelr://plan,
    /// travelr://trip/<uuid>
    func handle(_ url: URL) {
        guard url.scheme == "travelr" else { return }
        if url.host() == "trip", let id = UUID(uuidString: url.lastPathComponent) {
            selectedTab = .trips
            pendingTripID = id
            return
        }
        switch url.host() {
        case "add-idea": open(.addIdea)
        case "trips": open(.trips)
        case "finder": open(.finder)
        case "plan": open(.plan)
        default: break
        }
    }
}

/// Siri phrases and Shortcuts actions. Also what the Action Button offers
/// when set to "Shortcut" → Travelr.
struct TravelrShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenTravelrIntent(screen: .addIdea),
            phrases: [
                "Add a trip idea in \(.applicationName)",
                "New \(.applicationName) idea",
                "Save a trip idea to \(.applicationName)",
            ],
            shortTitle: "Add Trip Idea",
            systemImageName: "plus.circle")
        AppShortcut(
            intent: OpenTravelrIntent(screen: .trips),
            phrases: [
                "Show my trips in \(.applicationName)",
                "Open my \(.applicationName) trip ideas",
            ],
            shortTitle: "Trip Ideas",
            systemImageName: "map")
        AppShortcut(
            intent: OpenTravelrIntent(screen: .plan),
            phrases: [
                "Show my trip plan in \(.applicationName)",
                "What's next in \(.applicationName)",
            ],
            shortTitle: "Planned Trips",
            systemImageName: "suitcase")
    }
}
