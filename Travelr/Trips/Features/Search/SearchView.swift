import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Searches trips, places, bookings, notes and travelers (spec §5.0).
struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \Trip.startDate) private var trips: [Trip]
    @Query private var travelers: [Traveler]
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if !query.isEmpty {
                    let results = SearchResults(query: query, trips: trips.filter { !app.isPendingDeletion($0.id) }, travelers: travelers)
                    resultSection("Trips", results.trips) { trip in
                        NavigationLink(value: trip.id) {
                            TripRow(trip: trip, today: .today())
                        }
                    }
                    resultSection("Places", results.places) { hit in
                        NavigationLink(value: hit.tripID) {
                            hitLabel(hit, symbol: "mappin")
                        }
                    }
                    resultSection("Activities", results.activities) { hit in
                        NavigationLink(value: hit.tripID) {
                            hitLabel(hit, symbol: "star")
                        }
                    }
                    resultSection("Bookings", results.bookings) { hit in
                        NavigationLink(value: hit.tripID) {
                            hitLabel(hit, symbol: "doc.text")
                        }
                    }
                    resultSection("Notes", results.notes) { hit in
                        NavigationLink(value: hit.tripID) {
                            hitLabel(hit, symbol: "note.text")
                        }
                    }
                    resultSection("Travelers", results.travelers) { traveler in
                        NavigationLink {
                            TravelerEditor(traveler: traveler)
                        } label: {
                            HStack {
                                TravelerBadge(traveler: traveler)
                                Text(traveler.name)
                            }
                        }
                    }
                }
            }
            .overlay {
                if query.isEmpty {
                    ContentUnavailableView("Search everything", systemImage: "magnifyingglass", description: Text("Trips, places, confirmation codes, notes and people."))
                } else if SearchResults(query: query, trips: trips, travelers: travelers).isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("Search")
            .searchable(text: $query, placement: .automatic, prompt: "Trips, places, bookings…")
            .navigationDestination(for: UUID.self) { id in
                TripDestination(tripID: id)
            }
        }
    }

    @ViewBuilder
    private func resultSection<Item: Identifiable, Row: View>(_ title: LocalizedStringKey, _ items: [Item], @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { row($0) }
            }
        }
    }

    private func hitLabel(_ hit: SearchResults.Hit, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(hit.title)
                Text(hit.tripTitle).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
        }
    }
}

struct SearchResults {
    struct Hit: Identifiable {
        var id: UUID
        var title: String
        var tripID: UUID
        var tripTitle: String
    }

    var trips: [Trip] = []
    var places: [Hit] = []
    var activities: [Hit] = []
    var bookings: [Hit] = []
    var notes: [Hit] = []
    var travelers: [Traveler] = []

    init(query: String, trips allTrips: [Trip], travelers allTravelers: [Traveler]) {
        func matches(_ values: String...) -> Bool {
            values.contains { $0.localizedStandardContains(query) }
        }
        trips = allTrips.filter { matches($0.title, $0.destinationName, $0.targetWindow, $0.tags.joined(separator: " ")) }
        for trip in allTrips {
            places += trip.places.filter { matches($0.name, $0.address, $0.notes) }
                .map { Hit(id: $0.id, title: $0.name, tripID: trip.id, tripTitle: trip.title) }
            activities += trip.itineraryItems.filter { matches($0.title, $0.notes) }
                .map { Hit(id: $0.id, title: $0.title, tripID: trip.id, tripTitle: trip.title) }
            bookings += trip.transports.filter { matches($0.displayTitle, $0.confirmationCode, $0.airline, $0.flightNumber, $0.notes) }
                .map { Hit(id: $0.id, title: $0.displayTitle, tripID: trip.id, tripTitle: trip.title) }
            bookings += trip.lodgings.filter { matches($0.name, $0.address, $0.confirmationCode, $0.notes) }
                .map { Hit(id: $0.id, title: $0.name, tripID: trip.id, tripTitle: trip.title) }
            notes += trip.notes.filter { matches($0.body) }
                .map { Hit(id: $0.id, title: String($0.body.prefix(80)), tripID: trip.id, tripTitle: trip.title) }
        }
        travelers = allTravelers.filter { matches($0.name, $0.notes) }
    }

    var isEmpty: Bool {
        trips.isEmpty && places.isEmpty && activities.isEmpty && bookings.isEmpty && notes.isEmpty && travelers.isEmpty
    }
}
