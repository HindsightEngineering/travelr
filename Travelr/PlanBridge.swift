import SwiftUI
import SwiftData
import WeShouldGoAI
import WeShouldGoDomain

/// Where the Finder, trip options and idea list hand a destination to the
/// trip planner (the We Should Go trip model). "Add to Plan" opens the
/// planner's own New Trip editor, filled in from the destination, so a trip
/// gets everything the planner offers — travelers, drive legs from home,
/// reminders, sharing — instead of a lighter copy.
enum PlanBridge {

    /// The New Trip prefill for a destination.
    static func prefill(for destination: Destination, start: Date?, party: TravelParty) -> TripPrefill {
        var window: ClosedRange<LocalDate>?
        if let start {
            let first = LocalDate(start, in: .current)
            window = first...first.adding(days: destination.suggestedNights)
        }
        let mode: WeShouldGoAI.TravelMode?
        switch destination.travelMode {
        case .drive: mode = .drive
        case .nonstop, .connecting: mode = .fly
        case .unknown: mode = destination.driveableHint ? .drive : nil
        }
        var tags = destination.tripTypes.map { $0.rawValue.lowercased() }
        if destination.international { tags.append("international") }
        let name = destination.region.isEmpty
            ? destination.name
            : "\(destination.name), \(destination.region)"
        return TripPrefill(
            destination: name,
            latitude: destination.coordinate?.latitude,
            longitude: destination.coordinate?.longitude,
            timeZoneID: nil,
            window: window,
            departureAirports: [],
            title: destination.name,
            mode: mode,
            tags: tags,
            adultsOnly: party != .family,
            bookAheadDays: destination.bookAheadDays,
            anchorBooking: destination.anchorBooking)
    }

    /// Whether a planned trip already covers this destination, matched by
    /// name against trip titles and destinations.
    @MainActor
    static func isPlanned(_ destination: Destination, in app: AppModel) -> Bool {
        let name = normalized(destination.name)
        guard !name.isEmpty else { return false }
        let trips = (try? app.context.fetch(FetchDescriptor<Trip>())) ?? []
        return trips.contains { trip in
            trip.status != .cancelled
                && (normalized(trip.title).contains(name) || normalized(trip.destinationName).contains(name))
        }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// What the Add to Plan sheet is planning.
struct PlanTarget: Identifiable {
    let destination: Destination
    var id: String { destination.id }
}

/// The planner's New Trip editor, prefilled from a destination.
struct AddToPlanSheet: View {
    let destination: Destination
    let suggestedStart: Date?
    let party: TravelParty

    @Environment(AppModel.self) private var app
    @State private var isReady = false

    var body: some View {
        Group {
            if isReady {
                TripEditorSheet(trip: nil)
            } else {
                ProgressView()
            }
        }
        // Planner screens read the trip store, not Travelr's idea store.
        .modelContainer(app.container)
        .onAppear {
            guard !isReady else { return }
            app.newTripPrefill = PlanBridge.prefill(for: destination, start: suggestedStart, party: party)
            isReady = true
        }
    }
}
