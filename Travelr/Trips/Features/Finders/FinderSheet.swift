import MapKit
import SwiftData
import SwiftUI
import WeShouldGoDomain
import WeShouldGoMaps

/// What a finder was opened from (spec §6.13/§6.14).
struct FinderRequest: Identifiable {
    enum Mode { case kid, food, foodAlongRoute }

    var id = UUID()
    var mode: Mode
    var title: String
    var coordinate: WeShouldGoMaps.Coordinate
    var destination: WeShouldGoMaps.Coordinate?
    var departAt: Date?
    var timeZoneID: String = TimeZone.current.identifier
    var anchorLodgingID: UUID?
    var anchorPlaceID: UUID?
    var anchorTransportID: UUID?
    var anchorAirport: String?
}

struct FinderSheet: View {
    let request: FinderRequest
    let trip: Trip

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var results: [FoundPlace] = []
    @State private var breakPoints: [BreakPoint] = []
    @State private var minutes = 15
    @State private var categories: Set<FinderCategory> = []
    @State private var textFilter = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var savedIDs: Set<String> = []
    @State private var nested: FinderRequest?

    private var isRoute: Bool { request.mode == .foodAlongRoute }
    private var allCategories: [FinderCategory] { request.mode == .kid ? FinderCategory.kid : FinderCategory.food }

    private var filtered: [FoundPlace] {
        categories.isEmpty ? results : results.filter { categories.contains($0.category) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Map {
                    Marker(request.title, systemImage: "flag", coordinate: request.coordinate.clCoordinate)
                    ForEach(filtered) { place in
                        Annotation(place.name, coordinate: place.coordinate.clCoordinate) {
                            Image(systemName: place.category.symbol)
                                .font(.caption)
                                .padding(6)
                                .background(savedIDs.contains(place.id) ? Color.accentColor : Color.secondary, in: Circle())
                                .foregroundStyle(.white)
                        }
                    }
                    ForEach(breakPoints) { point in
                        Marker("Break · \(point.minutesIntoDrive) min", systemImage: "figure.and.child.holdinghands", coordinate: point.coordinate.clCoordinate)
                            .tint(.orange)
                    }
                }
                .frame(height: 260)

                List {
                    controls
                    if isLoading { ProgressView().frame(maxWidth: .infinity) }
                    if let errorMessage { Text(errorMessage).foregroundStyle(.secondary) }
                    if !breakPoints.isEmpty {
                        Section("Kid breaks") {
                            ForEach(breakPoints) { point in
                                Button {
                                    nested = FinderRequest(mode: .kid, title: String(localized: "Break at \(point.minutesIntoDrive) min"),
                                                           coordinate: point.coordinate, anchorTransportID: request.anchorTransportID)
                                } label: {
                                    Label("\(point.minutesIntoDrive) min in · ~\(Fmt.time(point.eta, in: .resolved(request.timeZoneID))) — kid stuff + food near here", systemImage: "figure.and.child.holdinghands")
                                }
                            }
                        }
                    }
                    Section(isRoute ? "Along the way" : "Nearby") {
                        if !isLoading, filtered.isEmpty, errorMessage == nil {
                            Text("Nothing found yet. Try a wider radius or another filter.").foregroundStyle(.secondary)
                        }
                        ForEach(filtered) { place in
                            FoundPlaceRow(place: place, isRoute: isRoute, timeZoneID: request.timeZoneID, isSaved: savedIDs.contains(place.id)) {
                                save(place)
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if !savedIDs.isEmpty {
                    ToolbarItem(placement: .status) {
                        Text("Saved \(savedIDs.count) options").font(.caption)
                    }
                }
            }
            // Not on `textFilter`: a search per keystroke runs into MapKit's request limit.
            .task(id: minutes) { await load() }
            .sensoryFeedback(.success, trigger: savedIDs.count)
            .sheet(item: $nested) { inner in
                FinderSheet(request: inner, trip: trip)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private var title: String {
        switch request.mode {
        case .kid: String(localized: "Kid stuff near \(request.title)")
        case .food: String(localized: "Food near \(request.title)")
        case .foodAlongRoute: String(localized: "Food along the way")
        }
    }

    @ViewBuilder
    private var controls: some View {
        Section {
            if !isRoute {
                Picker("Within", selection: $minutes) {
                    Text("5 min").tag(5)
                    Text("15 min").tag(15)
                    Text("30 min").tag(30)
                }
                .pickerStyle(.segmented)
            }
            if request.mode != .kid {
                TextField("Filter: tacos, pizza, healthy…", text: $textFilter)
                    .submitLabel(.search)
                    .onSubmit { Task { await load() } }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(allCategories, id: \.self) { category in
                        let isOn = categories.contains(category)
                        Button {
                            if isOn { categories.remove(category) } else { categories.insert(category) }
                        } label: {
                            Label(category.label, systemImage: category.symbol)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(isOn ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        switch request.mode {
        case .kid:
            results = await Finders.near(request.coordinate, minutes: minutes, categories: FinderCategory.kid)
        case .food:
            results = await Finders.near(request.coordinate, minutes: minutes, categories: FinderCategory.food, textFilter: textFilter)
        case .foodAlongRoute:
            guard let destination = request.destination else { return }
            let kidBreak = app.travelers().filter { trip.travelerIDs.contains($0.id) && $0.info.isChild(on: .today()) }
                .map(\.driveBreakEveryMinutes).min() ?? 0
            do {
                let route = try await Finders.foodAlongRoute(
                    from: request.coordinate, to: destination, departAt: request.departAt ?? .now,
                    timeZone: .resolved(request.timeZoneID), textFilter: textFilter, breakEveryMinutes: kidBreak
                )
                results = route.places
                breakPoints = route.breakPoints
            } catch {
                errorMessage = String(localized: "Couldn't get the route. Check the leg's start and end places.")
            }
        }
    }

    /// ☆ saves as an option — never a stop, never changes the plan or drive time.
    private func save(_ found: FoundPlace) {
        guard !savedIDs.contains(found.id) else { return }
        let place = app.repository.addPlace(to: trip, name: found.name, status: .option)
        place.category = found.category.placeCategory
        place.foundVia = request.mode == .kid ? .kidFinder : .foodFinder
        place.latitude = found.coordinate.latitude
        place.longitude = found.coordinate.longitude
        place.address = found.address
        place.phone = found.phone
        place.urlString = found.url
        place.mapItemIdentifier = found.mapItemIdentifier
        place.anchorLodgingID = request.anchorLodgingID
        place.anchorPlaceID = request.anchorPlaceID
        place.anchorTransportID = request.anchorTransportID
        place.anchorAirport = request.anchorAirport
        place.distanceFromAnchorMeters = found.straightLineMeters
        place.routeMile = found.routeMeters.map { $0 / 1609.344 }
        place.etaAtPlace = found.etaAtPlace
        place.detourMinutes = found.detourSeconds.map { $0 / 60 }
        if request.mode == .kid { place.isKidFriendly = .yes }
        app.repository.trySave()
        savedIDs.insert(found.id)
    }
}

private struct FoundPlaceRow: View {
    let place: FoundPlace
    let isRoute: Bool
    let timeZoneID: String
    let isSaved: Bool
    let onSave: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: place.category.symbol)
                .frame(width: 24)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                // Time/detour first, name second (spec §8.4).
                Text(lead)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.tint)
                Text(place.name)
                if !place.address.isEmpty {
                    Text(place.address).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    if let url = MapsLink.url(name: place.name, latitude: place.coordinate.latitude, longitude: place.coordinate.longitude) {
                        Link("Open in Maps", destination: url)
                    }
                    if !place.phone.isEmpty, let tel = URL(string: "tel:\(place.phone.filter { $0.isNumber || $0 == "+" })") {
                        Link(place.phone, destination: tel)
                    }
                }
                .font(.caption)
            }
            Spacer()
            Button(isSaved ? "Saved" : "Save as option", systemImage: isSaved ? "star.fill" : "star", action: onSave)
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(isSaved ? Color.yellow : .secondary)
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: isSaved ? "Saved" : "Save as option", onSave)
    }

    private var lead: String {
        if isRoute {
            var parts: [String] = []
            if let meters = place.routeMeters { parts.append(String(localized: "Mile \(Int(meters / 1609.344))")) }
            if let eta = place.etaAtPlace { parts.append("~\(Fmt.time(eta, in: .resolved(timeZoneID)))") }
            if let detour = place.detourSeconds { parts.append(String(localized: "+\(Int(detour / 60)) min detour")) }
            if place.nearPark { parts.append(String(localized: "near a park ✓")) }
            return parts.joined(separator: " · ")
        }
        if let seconds = place.driveSeconds { return String(localized: "\(Fmt.duration(seconds)) drive") }
        return Fmt.distance(place.straightLineMeters)
    }
}

extension FinderCategory {
    var label: String {
        switch self {
        case .playground: String(localized: "Playgrounds")
        case .park: String(localized: "Parks")
        case .zoo: String(localized: "Zoos")
        case .aquarium: String(localized: "Aquariums")
        case .beach: String(localized: "Beaches")
        case .amusementPark: String(localized: "Amusement parks")
        case .museum: String(localized: "Museums")
        case .library: String(localized: "Libraries")
        case .swimming: String(localized: "Swimming")
        case .miniGolf: String(localized: "Mini golf")
        case .restroom: String(localized: "Restrooms")
        case .restaurant: String(localized: "Restaurants")
        case .cafe: String(localized: "Cafes")
        case .bakery: String(localized: "Bakeries")
        case .foodMarket: String(localized: "Markets")
        }
    }

    var symbol: String {
        switch self {
        case .playground: "figure.and.child.holdinghands"
        case .park: "tree"
        case .zoo: "pawprint"
        case .aquarium: "fish"
        case .beach: "beach.umbrella"
        case .amusementPark: "ferriswheel"
        case .museum: "building.columns"
        case .library: "books.vertical"
        case .swimming: "figure.pool.swim"
        case .miniGolf: "figure.golf"
        case .restroom: "toilet"
        case .restaurant: "fork.knife"
        case .cafe: "cup.and.saucer"
        case .bakery: "birthday.cake"
        case .foodMarket: "basket"
        }
    }

    var placeCategory: PlaceCategory {
        switch self {
        case .playground, .park: .playground
        case .zoo, .aquarium, .amusementPark, .museum, .library, .swimming, .miniGolf: .kidActivity
        case .beach: .beach
        case .restroom: .restroom
        case .restaurant, .cafe, .bakery, .foodMarket: .food
        }
    }
}
