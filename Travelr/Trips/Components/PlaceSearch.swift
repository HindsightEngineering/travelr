import MapKit
import SwiftUI

/// What a place search returns: enough to fill any location field and its time zone.
struct PlaceSearchResult: Hashable {
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var timeZoneID: String?
    var mapItemIdentifier: String?

    init(_ item: MKMapItem) {
        name = item.name ?? ""
        address = item.address?.fullAddress ?? item.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true) ?? ""
        latitude = item.location.coordinate.latitude
        longitude = item.location.coordinate.longitude
        timeZoneID = item.timeZone?.identifier
        mapItemIdentifier = item.identifier?.rawValue
    }
}

/// A "Search Maps" button that opens a sheet and hands back the chosen place.
struct PlaceSearchButton: View {
    var title: LocalizedStringKey = "Search Maps"
    var initialQuery = ""
    let onPick: (PlaceSearchResult) -> Void

    @State private var isPresented = false

    var body: some View {
        Button(title, systemImage: "magnifyingglass") { isPresented = true }
            .sheet(isPresented: $isPresented) {
                PlaceSearchSheet(initialQuery: initialQuery, onPick: onPick)
            }
    }
}

struct PlaceSearchSheet: View {
    var initialQuery: String
    let onPick: (PlaceSearchResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    ProgressView()
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.secondary)
                }
                ForEach(results, id: \.self) { item in
                    Button {
                        onPick(PlaceSearchResult(item))
                        dismiss()
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.name ?? "Unnamed place")
                            if let address = item.address?.shortAddress ?? item.address?.fullAddress {
                                Text(address).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .overlay {
                if results.isEmpty, !isSearching, errorMessage == nil {
                    ContentUnavailableView("Search Apple Maps", systemImage: "map", description: Text("Find a hotel, airport, trailhead or address."))
                }
            }
            .searchable(text: $query, prompt: "Place or address")
            .onSubmit(of: .search) { Task { await search() } }
            .navigationTitle("Find a Place")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if !initialQuery.isEmpty, query.isEmpty {
                    query = initialQuery
                    await search()
                }
            }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        do {
            results = try await MKLocalSearch(request: request).start().mapItems
            if results.isEmpty { errorMessage = String(localized: "No matches. Try a different name.") }
        } catch {
            results = []
            errorMessage = String(localized: "Search isn't available right now. You can type the address instead.")
        }
    }
}

enum MapsLink {
    /// Opens Apple Maps (live place card when we have its identifier).
    static func url(name: String, latitude: Double?, longitude: Double?, address: String = "") -> URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        var items: [URLQueryItem] = []
        if let latitude, let longitude {
            items.append(URLQueryItem(name: "ll", value: "\(latitude),\(longitude)"))
            items.append(URLQueryItem(name: "q", value: name.isEmpty ? address : name))
        } else {
            items.append(URLQueryItem(name: "q", value: [name, address].filter { !$0.isEmpty }.joined(separator: ", ")))
        }
        components?.queryItems = items
        return components?.url
    }
}
