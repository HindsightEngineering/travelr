import SwiftData
import MapKit
import SwiftUI
import WeShouldGoDomain

/// Planned stops (solid) and saved options (hollow) on one map, filterable by day (spec §5.2 Map).
struct TripMapView: View {
    let trip: Trip
    let travelers: [Traveler]
    let model: TripDetailModel

    @Environment(AppModel.self) private var app
    @Environment(\.isTripReadOnly) private var isReadOnly
    @State private var dayFilter: Int?
    @State private var position: MapCameraPosition = .automatic

    private var visiblePlaces: [Place] {
        trip.places.filter { place in
            guard place.hasCoordinate, place.status != .skipped else { return false }
            if case .traveler(let id) = model.peopleFilter, !(place.assigneeIDs.isEmpty || place.assigneeIDs.contains(id)) { return false }
            guard let dayFilter else { return true }
            return place.status == .option || place.dayIndex == dayFilter
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            map
                .frame(minHeight: 280)
            placeList
        }
    }

    private var map: some View {
        Map(position: $position) {
            if let lat = trip.destinationLatitude, let lon = trip.destinationLongitude, trip.places.isEmpty, trip.lodgings.isEmpty {
                Marker(trip.destinationName, systemImage: "flag", coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
            }
            ForEach(trip.lodgings.filter { $0.latitude != nil && $0.longitude != nil }) { stay in
                if let lat = stay.latitude, let lon = stay.longitude {
                    Marker(stay.name, systemImage: "bed.double.fill", coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
                        .tint(.purple)
                }
            }
            ForEach(visiblePlaces) { place in
                if let lat = place.latitude, let lon = place.longitude {
                    Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)) {
                        PlacePin(place: place)
                            .onTapGesture { model.editTarget = .place(place) }
                    }
                }
            }
            ForEach(trip.orderedTransports) { leg in
                ForEach([leg.departPlace, leg.arrivePlace].filter(\.hasCoordinate), id: \.self) { point in
                    if let lat = point.latitude, let lon = point.longitude {
                        Marker(point.name, systemImage: leg.kind.symbol, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
                            .tint(.gray)
                    }
                }
            }
        }
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .overlay(alignment: .topLeading) {
            if let dayCount = trip.dayCount, dayCount > 1 {
                Menu {
                    Picker("Day", selection: $dayFilter) {
                        Text("All days").tag(Int?.none)
                        ForEach(0..<dayCount, id: \.self) { index in
                            Text("Day \(index + 1)").tag(Int?.some(index))
                        }
                    }
                } label: {
                    Label(dayFilter.map { String(localized: "Day \($0 + 1)") } ?? String(localized: "All days"), systemImage: "calendar")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding()
            }
        }
    }

    private var placeList: some View {
        let planned = trip.places.filter { $0.status == .planned || $0.status == .visited }
            .sorted { ($0.dayIndex ?? .max, $0.orderInDay) < ($1.dayIndex ?? .max, $1.orderInDay) }
        let options = trip.places.filter { $0.status == .option }

        return List {
            Section("Stops") {
                if planned.isEmpty {
                    Text("No stops yet").foregroundStyle(.secondary)
                }
                ForEach(planned) { place in
                    placeRow(place)
                }
            }
            // Options nearby (spec §5.2 3a): saved ideas, not stops.
            Section {
                if options.isEmpty {
                    Text("Save restaurants, playgrounds and other ideas here without changing the plan.")
                        .foregroundStyle(.secondary)
                }
                ForEach(options) { place in
                    placeRow(place)
                        .swipeActions(edge: .leading) {
                            if !isReadOnly {
                                Button("Make it a stop", systemImage: "mappin") {
                                    app.repository.makeStop(place)
                                    app.repository.trySave()
                                }
                                .tint(.green)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if !isReadOnly {
                                Button("Not for us", systemImage: "hand.thumbsdown") {
                                    place.status = .skipped
                                    app.repository.trySave()
                                }
                            }
                        }
                }
            } header: {
                Text("Options")
            }
        }
    }

    private func placeRow(_ place: Place) -> some View {
        HStack {
            PlacePin(place: place)
            VStack(alignment: .leading) {
                Text(place.name.isEmpty ? String(localized: "Unnamed place") : place.name)
                HStack(spacing: 6) {
                    Text(place.category.label)
                    if place.status == .option {
                        Text("Option").italic()
                    } else if let day = place.dayIndex {
                        Text("Day \(day + 1)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let url = MapsLink.url(name: place.name, latitude: place.latitude, longitude: place.longitude, address: place.address) {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right.square")
                }
                .accessibilityLabel("Open in Maps")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.editTarget = .place(place) }
    }
}

/// Solid for planned stops, hollow dashed for options (spec §8.4).
struct PlacePin: View {
    let place: Place

    var body: some View {
        let isOption = place.status == .option
        Image(systemName: place.category.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(isOption ? Color.accentColor : .white)
            .frame(width: 30, height: 30)
            .background {
                if isOption {
                    Circle().fill(.background)
                        .overlay(Circle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [4, 3])))
                } else {
                    Circle().fill(Color.accentColor)
                }
            }
            .accessibilityLabel(isOption ? Text("Option: \(place.name)") : Text("Stop: \(place.name)"))
    }
}
