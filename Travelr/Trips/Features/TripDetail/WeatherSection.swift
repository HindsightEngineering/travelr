import CoreLocation
import SwiftUI
import WeatherKit
import WeShouldGoDomain

/// Destination forecast once the trip is inside the ~10-day forecast window (spec §5.2 item 5).
struct WeatherSection: View {
    let trip: Trip

    @State private var days: [DayWeather] = []
    @State private var attribution: WeatherAttribution?
    @State private var failed = false
    @Environment(\.colorScheme) private var colorScheme

    /// Destination, else the first stay, else the first planned place.
    private var location: CLLocation? {
        if let lat = trip.destinationLatitude, let lon = trip.destinationLongitude { return CLLocation(latitude: lat, longitude: lon) }
        if let stay = trip.lodgings.first(where: { $0.latitude != nil }), let lat = stay.latitude, let lon = stay.longitude {
            return CLLocation(latitude: lat, longitude: lon)
        }
        return nil
    }

    var body: some View {
        if let start = trip.start, let end = trip.end, location != nil, end >= .today(in: trip.timeZone) {
            let availableFrom = start.adding(days: -9)
            CollapsibleSection(id: "\(trip.id)-weather", title: "Weather", symbol: "cloud.sun") {
                if LocalDate.today(in: trip.timeZone) < availableFrom {
                    Text("Forecast available from \(Fmt.shortDate(availableFrom)).")
                        .foregroundStyle(.secondary)
                } else if failed {
                    Text("Weather isn't available right now.").foregroundStyle(.secondary)
                } else if days.isEmpty {
                    ProgressView()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(days.filter { day in
                                let local = LocalDate(day.date, in: trip.timeZone)
                                return local >= start && local <= end
                            }, id: \.date) { day in
                                VStack(spacing: 4) {
                                    Text(Fmt.day(LocalDate(day.date, in: trip.timeZone)))
                                        .font(.caption)
                                    Image(systemName: day.symbolName)
                                        .symbolRenderingMode(.multicolor)
                                        .font(.title2)
                                    Text(day.highTemperature.formatted(.measurement(width: .narrow, usage: .weather)))
                                        .font(.subheadline.weight(.semibold))
                                    Text(day.lowTemperature.formatted(.measurement(width: .narrow, usage: .weather)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if day.precipitationChance > 0.2 {
                                        Text(day.precipitationChance.formatted(.percent.precision(.fractionLength(0))))
                                            .font(.caption2)
                                            .foregroundStyle(.blue)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    attributionView
                }
            }
            .task(id: trip.id) { await load(from: availableFrom) }
        }
    }

    /// Apple Weather mark and legal link, as WeatherKit requires.
    @ViewBuilder
    private var attributionView: some View {
        if let attribution {
            HStack {
                AsyncImage(url: colorScheme == .dark ? attribution.combinedMarkDarkURL : attribution.combinedMarkLightURL) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Text(attribution.serviceName).font(.caption2)
                }
                .frame(height: 12)
                Link("Data sources", destination: attribution.legalPageURL)
                    .font(.caption2)
            }
        }
    }

    private func load(from availableFrom: LocalDate) async {
        guard let location, LocalDate.today(in: trip.timeZone) >= availableFrom else { return }
        do {
            let service = WeatherService.shared
            days = Array(try await service.weather(for: location, including: .daily))
            attribution = try await service.attribution
        } catch {
            failed = true
        }
    }
}
