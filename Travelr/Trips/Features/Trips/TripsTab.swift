import SwiftData
import SwiftUI
import WeShouldGoDomain

/// iPhone: a stack with the zoom transition. iPad/Mac: list column + detail (spec §8.3).
struct TripsTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var path: [UUID] = []

    var body: some View {
        @Bindable var app = app
        Group {
            if sizeClass == .compact {
                NavigationStack(path: $path) {
                    TripListView(usesSelection: false)
                }
                // The iPhone stack has no selection, so "open this trip" becomes a push.
                .onChange(of: app.selectedTripID, initial: true) { _, id in
                    guard let id else { return }
                    app.selectedTripID = nil
                    if path != [id] { path = [id] }
                }
            } else {
                NavigationSplitView {
                    TripListView(usesSelection: true)
                        .navigationSplitViewColumnWidth(min: 300, ideal: 340)
                } detail: {
                    NavigationStack {
                        if let id = app.selectedTripID, !app.isPendingDeletion(id), let trip = app.trip(id: id) {
                            TripDetailView(trip: trip)
                                .id(id)
                        } else {
                            ContentUnavailableView("Pick a trip", systemImage: "suitcase", description: Text("Or press ⌘N to plan a new one."))
                        }
                    }
                }
            }
        }
        .onChange(of: sizeClass) { _, size in
            // Keep the open trip when an iPad window grows from compact to regular.
            // (Shrinking is handled by the stack's own `initial: true` above.)
            guard size != .compact else { return }
            if let id = path.last { app.selectedTripID = id }
            path = []
        }
        .sheet(isPresented: $app.isShowingNewTrip) {
            TripEditorSheet(trip: nil)
        }
    }
}

/// Resolves an ID to a trip for stack navigation.
struct TripDestination: View {
    let tripID: UUID
    @Environment(AppModel.self) private var app

    var body: some View {
        if let trip = app.trip(id: tripID), !app.isPendingDeletion(tripID) {
            TripDetailView(trip: trip)
        } else {
            ContentUnavailableView("Trip deleted", systemImage: "trash")
        }
    }
}
