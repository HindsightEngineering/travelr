//
//  TravelrApp.swift
//  Travelr
//
//  Created by Kyle Hamilton on 7/20/26.
//

import SwiftUI
import SwiftData
import WeShouldGoDomain

@main
struct TravelrApp: App {
    #if os(iOS)
    // CloudKit pushes and share invitations for the trip planner.
    @UIApplicationDelegateAdaptor private var appDelegate: TravelrAppDelegate
    #endif

    @State private var importer = TripImportCoordinator()
    /// The trip planner (from We Should Go): its own SwiftData store, synced
    /// and shared through CloudKit zones, plus reminders, drive times and
    /// widgets.
    @State private var app = AppModel(container: AppModel.makeContainer(), usesCloudSync: true)

    /// Trip ideas — Travelr's own store.
    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            TripIdea.self,
        ])
        // Local only, as before. The app now has a CloudKit container (for trip
        // sync), so without `.none` SwiftData would start mirroring ideas to it.
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false,
                                                    cloudKitDatabase: .none)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(importer)
                .environment(AppRouter.shared)
                .environment(app)
                .task {
                    app.seedReferenceDataIfNeeded()
                    app.migrateTravelrHomeIfNeeded()
                    app.reminders.scheduleReplan()
                }
        }
        .modelContainer(sharedModelContainer)
        .commands {
            TripCommands(app: app)
        }

        // "Open in New Window" for a single trip (iPad, spec §8.3).
        WindowGroup("Trip", for: UUID.self) { $tripID in
            TripWindow(tripID: tripID)
                .environment(app)
                .modelContainer(app.container)
        }
    }
}

/// Keyboard shortcuts from We Should Go.
struct TripCommands: Commands {
    let app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Trip") {
                app.selectedTab = .trips
                app.isShowingNewTrip = true
            }
            .keyboardShortcut("n")
        }
        CommandGroup(after: .textEditing) {
            Button("Search Trips") {
                app.selectedTab = .search
            }
            .keyboardShortcut("f")
        }
    }
}

private struct TripWindow: View {
    let tripID: UUID?
    @Environment(AppModel.self) private var app

    var body: some View {
        if let tripID, let trip = app.trip(id: tripID) {
            NavigationStack {
                TripDetailView(trip: trip)
            }
        } else {
            ContentUnavailableView("Trip not found", systemImage: "suitcase")
        }
    }
}
