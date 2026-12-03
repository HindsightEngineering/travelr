import MapKit
import SwiftUI
import WeShouldGoDomain
import WeShouldGoReference

/// "Where can we fly nonstop?" — destinations with a direct flight from one or more chosen
/// airports during a date window. Route data comes from the Reference Pack; always verify.
struct NonstopExplorerView: View {
    var initialOrigins: Set<String> = []
    var initialWindow: ClosedRange<LocalDate>?
    let onPick: (NonstopDestination, ClosedRange<LocalDate>) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var origins: Set<String> = []
    @State private var start = LocalDate.today().adding(days: 30)
    @State private var end = LocalDate.today().adding(days: 60)
    @State private var query = ""
    @State private var didLoad = false

    private var window: ClosedRange<LocalDate> { start...max(start, end) }

    private var results: [NonstopDestination] {
        let all = NonstopFinder.destinations(from: origins, window: window, table: ReferenceData.nonstopTable, airports: ReferenceData.airports)
        guard !query.isEmpty else { return all }
        return all.filter { $0.airport.city.localizedStandardContains(query) || $0.airport.iata.localizedStandardContains(query) || $0.airport.name.localizedStandardContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(ReferenceData.nonstopTable.originCodes, id: \.self) { code in
                                let isOn = origins.contains(code)
                                Button {
                                    if isOn { origins.remove(code) } else { origins.insert(code) }
                                } label: {
                                    Text(code)
                                        .font(.subheadline.weight(.semibold).monospaced())
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 44)
                                        .background(isOn ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1), in: Capsule())
                                        .overlay(Capsule().stroke(isOn ? Color.accentColor : .clear))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(ReferenceData.airport(code)?.name ?? code))
                                .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                    }
                    DatePicker("From", selection: floating($start), displayedComponents: .date)
                    DatePicker("To", selection: floating($end), in: start.floatingDate..., displayedComponents: .date)
                } header: {
                    Text("Nonstop from")
                } footer: {
                    if let header = ReferenceData.nonstop?.header {
                        Text("Route list as of \(header.lastVerified)\(header.needsVerification() ? " — may be out of date" : ""). Seasonal routes show when they operate in your dates. Verify with the airline before booking.")
                    }
                }
                .environment(\.timeZone, .gmt)

                if origins.isEmpty {
                    Text("Pick at least one airport.").foregroundStyle(.secondary)
                } else {
                    Section("\(results.count) nonstop destinations") {
                        if !results.isEmpty {
                            Map {
                                ForEach(results.prefix(60)) { destination in
                                    Marker(destination.airport.iata, systemImage: "airplane",
                                           coordinate: CLLocationCoordinate2D(latitude: destination.airport.latitude, longitude: destination.airport.longitude))
                                }
                            }
                            .frame(height: 220)
                            .listRowInsets(EdgeInsets())
                        }
                        ForEach(results) { destination in
                            Button {
                                onPick(destination, window)
                                dismiss()
                            } label: {
                                NonstopRow(destination: destination)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "City or airport")
            .navigationTitle("Fly Nonstop")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                let home = Set(app.repository.householdSettings().homeAirports).intersection(ReferenceData.nonstopTable.originCodes)
                origins = initialOrigins.isEmpty ? (home.isEmpty ? ["SAN"] : home) : initialOrigins
                if let initialWindow {
                    start = initialWindow.lowerBound
                    end = initialWindow.upperBound
                }
            }
        }
    }

    private func floating(_ binding: Binding<LocalDate>) -> Binding<Date> {
        Binding(get: { binding.wrappedValue.floatingDate }, set: { binding.wrappedValue = LocalDate(floating: $0) })
    }
}

private struct NonstopRow: View {
    let destination: NonstopDestination

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(destination.airport.city).font(.headline)
                    Text(destination.airport.iata).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text("from \(destination.origins.joined(separator: ", "))")
                    if destination.isSeasonal {
                        StatusBadge(text: String(localized: "Seasonal"), symbol: "calendar", tint: .orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text("≈ \(Fmt.duration(destination.estimatedFlightSeconds))")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Starts a trip to \(destination.airport.city)")
    }
}
