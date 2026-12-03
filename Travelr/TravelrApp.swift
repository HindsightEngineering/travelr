//
//  TravelrApp.swift
//  Travelr
//
//  Created by Kyle Hamilton on 7/20/26.
//

import SwiftUI
import SwiftData

@main
struct TravelrApp: App {
    @State private var importer = TripImportCoordinator()

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            TripIdea.self,
            PlannedTrip.self,
            TripBooking.self,
            TripStop.self,
            PackingItem.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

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
        }
        .modelContainer(sharedModelContainer)
    }
}
