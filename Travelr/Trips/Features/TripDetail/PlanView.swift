import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Day-by-day timeline built by `TimelineBuilder` (spec §5.2 Plan, §8.4).
struct PlanView: View {
    let trip: Trip
    let travelers: [Traveler]
    let model: TripDetailModel

    @Environment(AppModel.self) private var app
    @Environment(\.isTripReadOnly) private var isReadOnly

    private var today: LocalDate { .today(in: trip.timeZone) }

    var body: some View {
        let entries = trip.allTimelineEntries()
        let range: ClosedRange<LocalDate>? = trip.start.map { start in start...max(start, trip.end ?? start) }
        let children = trip.showNapBlocks ? travelers.map(\.info) : []
        let days = TimelineBuilder.build(
            entries: entries, filter: model.peopleFilter, tripRange: range,
            children: children, overlayTimeZoneID: trip.timeZoneID
        )
        let warnings = Dictionary(grouping: AssignmentChecker.warnings(
            entries: entries, travelers: travelers.map(\.info),
            tripTravelerIDs: trip.travelerIDs, napTimeZoneID: trip.timeZoneID
        ), by: \.entryID)
        let isToday = trip.isInProgress(today: today)

        ScrollViewReader { proxy in
            List {
                TripHeaderSection(trip: trip, travelers: travelers)

                WeatherSection(trip: trip)

                if isToday, let next = TimelineBuilder.nextUp(in: entries, after: .now, filter: model.peopleFilter) {
                    Section("Next up") {
                        NextUpCard(entry: next)
                            .onTapGesture { edit(next) }
                    }
                }

                if days.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing planned yet", systemImage: "calendar")
                    } description: {
                        Text("Add flights, drives, stays, stops and activities — they're merged into one day-by-day plan.")
                    }
                }

                ForEach(days) { day in
                    Section {
                        dayRows(day, warnings: warnings)
                    } header: {
                        Text(Fmt.dayHeader(day.key, tripStart: trip.start))
                            .id(day.key)
                    }
                }
            }
            .onAppear {
                // Today mode: open on today's slice of the plan.
                if isToday { proxy.scrollTo(TimelineDayKey.date(today), anchor: .top) }
            }
        }
    }

    @ViewBuilder
    private func dayRows(_ day: TimelineDay, warnings: [String: [AssignmentWarning]]) -> some View {
        let untimed = day.entries.filter { $0.start == nil }
        let timed = day.entries.filter { $0.start != nil }
        let rows = PlanRow.merge(timed: timed, overlays: day.overlays)

        if untimed.isEmpty, rows.isEmpty {
            Text("Free day")
                .foregroundStyle(.secondary)
        }

        // Untimed entries can be dragged into order.
        ForEach(untimed) { entry in
            entryRow(entry, warnings: warnings[entry.id] ?? [])
        }
        .onMove(perform: isReadOnly ? nil : { offsets, destination in
            var ids = untimed.map(\.sourceID)
            ids.move(fromOffsets: offsets, toOffset: destination)
            app.repository.reorder(ids, in: trip)
            app.repository.trySave()
        })

        ForEach(rows) { row in
            switch row {
            case .entry(let entry):
                entryRow(entry, warnings: warnings[entry.id] ?? [])
            case .overlay(let overlay):
                OverlayRow(overlay: overlay)
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: TimelineEntry, warnings: [AssignmentWarning]) -> some View {
        let row = TimelineEntryRow(entry: entry, travelers: travelers, warnings: warnings)
            .contentShape(Rectangle())
            .onTapGesture { edit(entry) }
        if isReadOnly {
            // View-only participants can open entries but not change them.
            row
        } else {
            row
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
                }
                .swipeActions(edge: .leading) {
                    Button("Edit", systemImage: "pencil") { edit(entry) }
                        .tint(.blue)
                }
                .contextMenu { entryMenu(entry) }
                .accessibilityAction(named: "Edit") { edit(entry) }
                .accessibilityAction(named: "Delete") { delete(entry) }
        }
    }

    @ViewBuilder
    private func entryMenu(_ entry: TimelineEntry) -> some View {
        Button("Edit", systemImage: "pencil") { edit(entry) }
        if let me = UUID(storage: UserDefaults.standard.string(forKey: DeviceSettingsKey.meTravelerID) ?? "") {
            Button("Only Me", systemImage: "person.crop.circle") { setAssignees(entry, [me]) }
        }
        Button("Everyone", systemImage: "person.3") { setAssignees(entry, []) }
        if let item = trip.itineraryItems.first(where: { $0.id == entry.sourceID }) {
            Button("Split Group…", systemImage: "arrow.triangle.branch") { model.splitItem = item }
        }
        if let dayCount = trip.dayCount, entry.kind == .activity || entry.kind == .stop {
            Menu("Move to Day", systemImage: "calendar") {
                ForEach(0..<dayCount, id: \.self) { index in
                    Button(dayLabel(index)) { move(entry, to: index) }
                }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
    }

    private func dayLabel(_ index: Int) -> String {
        guard let start = trip.start else { return String(localized: "Day \(index + 1)") }
        return Fmt.dayHeader(.date(start.adding(days: index)), tripStart: start)
    }

    // MARK: Actions

    private func target(for entry: TimelineEntry) -> EditTarget? {
        if let leg = trip.transports.first(where: { $0.id == entry.sourceID }) { return .transport(leg) }
        if let stay = trip.lodgings.first(where: { $0.id == entry.sourceID }) { return .lodging(stay) }
        if let place = trip.places.first(where: { $0.id == entry.sourceID }) { return .place(place) }
        if let item = trip.itineraryItems.first(where: { $0.id == entry.sourceID }) { return .item(item) }
        return nil
    }

    private func edit(_ entry: TimelineEntry) {
        model.editTarget = target(for: entry)
    }

    private func delete(_ entry: TimelineEntry) {
        switch target(for: entry) {
        case .transport(let model): app.context.delete(model)
        case .lodging(let model): app.context.delete(model)
        case .place(let model): app.context.delete(model)
        case .item(let model): app.context.delete(model)
        case nil: return
        }
        app.repository.trySave()
    }

    private func setAssignees(_ entry: TimelineEntry, _ ids: [UUID]) {
        switch target(for: entry) {
        case .transport(let model): model.assigneeIDs = ids
        case .lodging(let model): model.assigneeIDs = ids
        case .place(let model): model.assigneeIDs = ids
        case .item(let model): model.assigneeIDs = ids
        case nil: return
        }
        app.repository.trySave()
    }

    private func move(_ entry: TimelineEntry, to dayIndex: Int) {
        switch target(for: entry) {
        case .place(let model): model.dayIndex = dayIndex
        case .item(let model): model.dayIndex = dayIndex
        default: return
        }
        app.repository.trySave()
    }
}

/// Timed entries interleaved with nap/bedtime bands by start time.
private enum PlanRow: Identifiable {
    case entry(TimelineEntry)
    case overlay(TimelineOverlay)

    var id: String {
        switch self {
        case .entry(let entry): entry.id
        case .overlay(let overlay): overlay.id
        }
    }

    var start: Date {
        switch self {
        case .entry(let entry): entry.start ?? .distantPast
        case .overlay(let overlay): overlay.interval.start
        }
    }

    static func merge(timed: [TimelineEntry], overlays: [TimelineOverlay]) -> [PlanRow] {
        (timed.map(PlanRow.entry) + overlays.map(PlanRow.overlay))
            .enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
    }
}

struct TimelineEntryRow: View {
    let entry: TimelineEntry
    let travelers: [Traveler]
    var warnings: [AssignmentWarning] = []

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            timeColumn
                .frame(minWidth: 72, alignment: .leading)
            Image(systemName: entry.kind.symbol)
                .foregroundStyle(entry.kind.isTransport ? Color.accentColor : .secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.body.weight(entry.kind.isTransport ? .semibold : .regular))
                if entry.isMustDo {
                    StatusBadge(text: String(localized: "Must-do"), symbol: "star.fill", tint: .orange)
                }
                if let subtitle = entry.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                ForEach(warnings) { WarningLabel(warning: $0) }
            }
            Spacer(minLength: 0)
            AssigneeInitials(ids: entry.assigneeIDs, travelers: travelers)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var timeColumn: some View {
        if let start = entry.start {
            VStack(alignment: .leading, spacing: 1) {
                Text(Fmt.time(start, in: entry.timeZone))
                    .font(.subheadline.monospacedDigit())
                if let end = entry.end, end != start {
                    let endZone = TimeZone.resolved(entry.endTimeZoneID ?? entry.timeZoneID)
                    Text("→ \(Fmt.time(end, in: endZone))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let home = Fmt.homeTime(start, placeZone: entry.timeZone) {
                    Text(home)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        } else {
            Text("Anytime")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

private struct OverlayRow: View {
    let overlay: TimelineOverlay

    var body: some View {
        let zone = TimeZone.resolved(overlay.timeZoneID)
        let label = overlay.kind == .nap ? String(localized: "Nap") : String(localized: "Bedtime")
        HStack(spacing: 12) {
            Text(Fmt.time(overlay.interval.start, in: zone))
                .font(.subheadline.monospacedDigit())
                .frame(minWidth: 72, alignment: .leading)
            Image(systemName: overlay.kind == .nap ? "moon.zzz" : "bed.double")
                .frame(width: 24)
            Text("\(label) · \(overlay.travelerName)")
            if overlay.kind == .nap {
                Text("until \(Fmt.time(overlay.interval.end, in: zone))")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .listRowBackground(Color.indigo.opacity(0.08))
        .accessibilityElement(children: .combine)
    }
}

struct NextUpCard: View {
    let entry: TimelineEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.kind.symbol)
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(entry.title).font(.headline)
                if let start = entry.start {
                    Text("\(Fmt.time(start, in: entry.timeZone)) · \(start, style: .relative)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
