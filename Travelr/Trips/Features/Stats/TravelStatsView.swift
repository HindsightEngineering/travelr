import Charts
import SwiftData
import SwiftUI
import WeShouldGoDomain

/// "✈︎ 11h 20m · 🚗 6h 40m" — per-trip line for the header and the summary PDF (spec §6.20).
struct TripStatsLine: View {
    let trip: Trip

    var body: some View {
        let stats = TravelStatsCalculator.stats(for: trip, airports: ReferenceData.airports)
        if stats.flightSeconds > 0 || stats.driveSeconds > 0 {
            HStack(spacing: 10) {
                if stats.flightSeconds > 0 {
                    Label(Fmt.duration(stats.flightSeconds), systemImage: "airplane")
                }
                if stats.driveSeconds > 0 {
                    Label(Fmt.duration(stats.driveSeconds), systemImage: "car.fill")
                }
                if stats.flightMeters + stats.driveMeters > 0 {
                    Text(Fmt.distance(stats.flightMeters + stats.driveMeters))
                }
                Text(stats.isActual ? "Actual" : "Planned")
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Year view: running totals, completed vs planned, monthly chart, per-traveler, vs last year.
struct TravelStatsView: View {
    @Query private var trips: [Trip]
    @Query(sort: [SortDescriptor(\Traveler.sortOrder)]) private var travelers: [Traveler]
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var traveler: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let stats = TravelStatsCalculator.year(year, trips: trips, airports: ReferenceData.airports, traveler: traveler)
        let previous = TravelStatsCalculator.year(year - 1, trips: trips, airports: ReferenceData.airports, traveler: traveler)
        NavigationStack {
            List {
                Section {
                    Picker("Year", selection: $year) {
                        ForEach(availableYears, id: \.self) { Text(String($0)).tag($0) }
                    }
                    Picker("Traveler", selection: $traveler) {
                        Text("Everyone").tag(UUID?.none)
                        ForEach(travelers) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }

                Section("\(String(year)) so far") {
                    totalRow("Flying", systemImage: "airplane", actual: stats.actual.flightSeconds, planned: stats.planned.flightSeconds, last: previous.total.flightSeconds)
                    totalRow("Driving", systemImage: "car.fill", actual: stats.actual.driveSeconds, planned: stats.planned.driveSeconds, last: previous.total.driveSeconds)
                    LabeledContent("Miles flown", value: Fmt.distance(stats.total.flightMeters))
                    LabeledContent("Miles driven", value: Fmt.distance(stats.total.driveMeters))
                    LabeledContent("Trips", value: "\(stats.tripCount)")
                    LabeledContent("Nights away", value: "\(stats.total.nights)")
                    if !stats.total.countries.isEmpty {
                        LabeledContent("Countries", value: stats.total.countries.sorted().map { Locale.current.localizedString(forRegionCode: $0) ?? $0 }.formatted(.list(type: .and)))
                    }
                }

                Section("By month") {
                    Chart {
                        ForEach(stats.months) { month in
                            BarMark(x: .value("Month", monthName(month.month)), y: .value("Hours", month.flightHours))
                                .foregroundStyle(by: .value("Kind", String(localized: "Flying")))
                            BarMark(x: .value("Month", monthName(month.month)), y: .value("Hours", month.driveHours))
                                .foregroundStyle(by: .value("Kind", String(localized: "Driving")))
                        }
                    }
                    .chartYAxisLabel("Hours")
                    .frame(minHeight: 220)
                    .accessibilityLabel("Monthly flying and driving hours")
                }
            }
            .navigationTitle("Travel Stats")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var availableYears: [Int] {
        let years = Set(trips.compactMap { $0.start?.year } + [Calendar.current.component(.year, from: .now)])
        return years.sorted(by: >)
    }

    private func monthName(_ month: Int) -> String {
        Calendar.current.shortMonthSymbols[month - 1]
    }

    private func totalRow(_ title: LocalizedStringKey, systemImage: String, actual: TimeInterval, planned: TimeInterval, last: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent {
                Text(Fmt.duration(actual + planned))
            } label: {
                Label(title, systemImage: systemImage)
            }
            Text("\(Fmt.duration(actual)) done + \(Fmt.duration(planned)) planned · last year \(Fmt.duration(last))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
