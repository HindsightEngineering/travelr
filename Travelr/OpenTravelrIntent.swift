import AppIntents

// Compiled into BOTH the app and TravelrWidgetExtension (see the target
// membership exception in the project). Controls need the intent in the
// extension to display, and in the app to actually run: an OpenIntent always
// performs in the app's process, after the system brings it to the front.

/// Where an "Open Travelr" request lands.
nonisolated enum TravelrScreen: String, AppEnum {
    case addIdea
    case trips
    case finder
    case plan

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Travelr Screen"
    static let caseDisplayRepresentations: [TravelrScreen: DisplayRepresentation] = [
        .addIdea: DisplayRepresentation(title: "Add Trip Idea", image: .init(systemName: "plus.circle")),
        .trips: DisplayRepresentation(title: "Trip Ideas", image: .init(systemName: "map")),
        .finder: DisplayRepresentation(title: "Trip Finder", image: .init(systemName: "magnifyingglass")),
        .plan: DisplayRepresentation(title: "Planned Trips", image: .init(systemName: "suitcase")),
    ]
}

/// Opens Travelr to a screen. Backs the Action Button / Control Center
/// control, the Shortcuts actions, and Siri phrases.
struct OpenTravelrIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Travelr"
    static let description = IntentDescription("Opens Travelr to add a trip idea, browse your trips, find a trip, or see your trip plan.")

    @Parameter(title: "Screen", default: .addIdea)
    var target: TravelrScreen

    init() {}

    init(screen: TravelrScreen) {
        self.target = screen
    }

    // perform() isn't main-actor work by contract — hop explicitly below.
    nonisolated func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        let screen = target
        await MainActor.run { AppRouter.shared.open(screen) }
        #endif
        return .result()
    }
}
