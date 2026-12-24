import AppIntents
import SwiftUI
import WidgetKit
#if os(iOS)
import ActivityKit
#endif

// MARK: - Timeline

struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot?
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview ? .sample : WidgetSnapshot.load() ?? .sample))
    }

    /// Re-render at midnight (countdowns) and whenever an entry starts; the app reloads on every change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let now = Date.now
        var dates = [now]
        if let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 1), matchingPolicy: .nextTime) {
            dates.append(midnight)
        }
        dates += (snapshot?.upcomingEntries ?? []).compactMap(\.start).filter { $0 > now }.prefix(10)
        let entries = Array(Set(dates)).sorted().map { SnapshotEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - Countdown

struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Countdown", provider: SnapshotProvider()) { entry in
            CountdownView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(entry.snapshot?.nextTrip.map { URL(string: "travelr://trip/\($0.id)") } ?? nil)
        }
        .configurationDisplayName("Trip Countdown")
        .description("Days until your next trip.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        #else
        .supportedFamilies([.systemSmall, .systemMedium])
        #endif
    }
}

private struct CountdownView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    /// The next trip, unless it has ended since the app last ran.
    private var trip: WidgetSnapshot.TripSummary? {
        guard let trip = entry.snapshot?.nextTrip, trip.days(from: entry.date).toEnd >= 0 else { return nil }
        return trip
    }

    private var days: Int { trip?.days(from: entry.date).toStart ?? 0 }
    private var isInProgress: Bool { days <= 0 }

    var body: some View {
        if let trip {
            #if os(iOS)
            accessoryOrSystem(trip)
            #else
            system(trip)
            #endif
        } else {
            Text("Plan your next trip").font(.caption).foregroundStyle(.secondary)
        }
    }

    #if os(iOS)
    @ViewBuilder
    private func accessoryOrSystem(_ trip: WidgetSnapshot.TripSummary) -> some View {
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) {
                    if isInProgress {
                        Image(systemName: "airplane").font(.title2.bold())
                    } else {
                        Text("\(days)").font(.title2.bold())
                        Text(days == 1 ? "day" : "days").font(.caption2)
                    }
                }
                .widgetAccentable()
            case .accessoryInline:
                Text(isInProgress ? "\(trip.title) — now" : "\(trip.title) in \(days)d")
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Text(trip.title).font(.headline).lineLimit(1)
                    Text(countdownText).font(.caption)
                }
            default:
                system(trip)
            }
    }
    #endif

    private func system(_ trip: WidgetSnapshot.TripSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(countdownText)
                .font(family == .systemSmall ? .title2.bold() : .largeTitle.bold())
                .foregroundStyle(.tint)
                .minimumScaleFactor(0.6)
            Spacer()
            Text(trip.title).font(.headline).lineLimit(2)
            if !trip.destination.isEmpty {
                Text(trip.destination).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var countdownText: String {
        guard let trip else { return "" }
        switch days {
        case ..<0: return String(localized: "Happening now")
        case 0: return trip.days(from: entry.date).toEnd == 0 ? String(localized: "Today") : String(localized: "Starts today")
        case 1: return String(localized: "Tomorrow")
        case let n: return String(localized: "\(n) days")
        }
    }
}

// MARK: - Today's plan

struct TodayPlanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayPlan", provider: SnapshotProvider()) { entry in
            TodayPlanView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today's Plan")
        .description("What's next on your trip.")
        .supportedFamilies(Self.families)
    }

    /// Includes the iOS 27 extra-large iPhone size for a full-day timeline.
    static var families: [WidgetFamily] {
        var families: [WidgetFamily] = [.systemMedium, .systemLarge]
        #if os(iOS)
        if #available(iOS 27.0, *) { families.append(.systemExtraLargePortrait) }
        families.append(.accessoryRectangular)
        #else
        families.append(.systemExtraLarge)
        #endif
        return families
    }
}

private struct TodayPlanView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var isAccessory: Bool {
        #if os(iOS)
        family == .accessoryRectangular
        #else
        false
        #endif
    }

    private var limit: Int {
        if isAccessory { return 1 }
        switch family {
        case .systemMedium: return 3
        case .systemLarge: return 7
        default: return 14
        }
    }

    var body: some View {
        let upcoming = (entry.snapshot?.upcomingEntries ?? []).filter { ($0.end ?? $0.start ?? .distantPast) >= entry.date }.prefix(limit)
        VStack(alignment: .leading, spacing: 6) {
            if !isAccessory {
                Text(entry.snapshot?.todayTripTitle ?? entry.snapshot?.nextTrip?.title ?? String(localized: "Up next"))
                    .font(.headline)
            }
            if upcoming.isEmpty {
                Text("Nothing scheduled").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(upcoming)) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.symbol).frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title).font(.subheadline).lineLimit(1)
                        if let start = item.start {
                            Text(timeText(start, zoneID: item.timeZoneID)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Local time of the place; day name when it's not today.
    private func timeText(_ date: Date, zoneID: String) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        if !Calendar.current.isDate(date, inSameDayAs: entry.date) { style = style.weekday(.abbreviated) }
        style.timeZone = TimeZone(identifier: zoneID) ?? .current
        return date.formatted(style)
    }
}

// MARK: - Interactive packing

struct PackingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Packing", provider: SnapshotProvider()) { entry in
            PackingWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Packing")
        .description("Check items off without opening the app.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct PackingWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let packing = entry.snapshot?.packing {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(packing.listName).font(.headline)
                    Spacer()
                    Text("\(packing.packed)/\(packing.total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ForEach(packing.items.prefix(family == .systemLarge ? 8 : 3)) { item in
                    Button(intent: TogglePackingItemIntent(itemID: item.id)) {
                        Label(item.name, systemImage: item.isPacked ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline)
                            .strikethrough(item.isPacked)
                            .foregroundStyle(item.isPacked ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        } else {
            Text("Add a packing list to a trip to check items off here.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Travel stats

struct TravelStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TravelStats", provider: SnapshotProvider()) { entry in
            TravelStatsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Travel Stats")
        .description("Hours flying and driving this year.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct TravelStatsWidgetView: View {
    let entry: SnapshotEntry

    var body: some View {
        if let stats = entry.snapshot?.stats {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(String(stats.year)) so far").font(.headline)
                Label(hours(stats.flightSeconds), systemImage: "airplane")
                Label(hours(stats.driveSeconds), systemImage: "car.fill")
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func hours(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours], width: .abbreviated))
    }
}

// MARK: - Drive-day Live Activity

#if os(iOS)
struct DriveLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DriveActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 4) {
                Label(context.attributes.legTitle, systemImage: "car.fill").font(.headline)
                HStack {
                    Text("Next: \(context.state.nextStop)")
                    Spacer()
                    Text(context.state.eta, style: .time)
                }
                .font(.subheadline)
                if let option = context.state.nextOption {
                    Label("Ahead: \(option)", systemImage: "fork.knife").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.nextStop, systemImage: "car.fill").font(.caption)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.eta, style: .time).font(.caption.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let option = context.state.nextOption {
                        Label("Ahead: \(option)", systemImage: "fork.knife").font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: "car.fill")
            } compactTrailing: {
                Text(context.state.eta, style: .timer).monospacedDigit().frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "car.fill")
            }
        }
    }
}
#endif

#Preview(as: .systemSmall) {
    CountdownWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview(as: .systemLarge) {
    PackingWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}
