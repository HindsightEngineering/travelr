import SwiftUI
import WeShouldGoDomain
#if os(iOS)
import EventKitUI
#endif

enum CalendarSpan: Int, CaseIterable, Identifiable {
    case day = 1, threeDay = 3, week = 7
    var id: Int { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .day: "Day"
        case .threeDay: "3 Days"
        case .week: "Week"
        }
    }
}

/// Day / 3-day / week hour grid in the trip's time zone (spec §6.23), with optional muted
/// personal events and parallel columns for split groups.
struct PlanCalendarView: View {
    let trip: Trip
    let travelers: [Traveler]
    let model: TripDetailModel

    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var span: CalendarSpan?
    @State private var firstDay: LocalDate?
    @State private var showsPersonal = false
    @State private var dismissedHints: Set<String> = []
    @State private var selectedEvent: PersonalEvent?

    private let hourHeight: CGFloat = 52
    private var zone: TimeZone { trip.timeZone }
    private var effectiveSpan: CalendarSpan { span ?? (sizeClass == .compact ? .threeDay : .week) }

    var body: some View {
        let start = firstDay ?? trip.start ?? .today(in: zone)
        let days = (0..<effectiveSpan.rawValue).map { start.adding(days: $0) }
        let entries = trip.allTimelineEntries().filter { model.peopleFilter.includes($0) && $0.start != nil }
        let rangeStart = start.date(atMinutes: 0, in: zone)
        let rangeEnd = start.adding(days: effectiveSpan.rawValue).date(atMinutes: 0, in: zone)
        let personal = showsPersonal ? app.calendarOverlay.events(from: rangeStart, to: rangeEnd) : []
        let hints = CalendarConflicts.hints(personal: personal, entries: entries, tripZone: zone).filter { !dismissedHints.contains($0.id) }

        VStack(spacing: 0) {
            header(start: start)
            ForEach(hints.prefix(3)) { hint in
                HStack {
                    Label(hint.message, systemImage: "calendar.badge.exclamationmark")
                        .font(.caption)
                    Spacer()
                    Button("Dismiss", systemImage: "xmark") { dismissedHints.insert(hint.id) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
                .background(.orange.opacity(0.1))
            }
            // Day headers stay pinned above the scrolling hours.
            HStack(spacing: 0) {
                Color.clear.frame(width: 60, height: 28)
                ForEach(days, id: \.self) { day in
                    Text(Fmt.day(day))
                        .font(.caption.weight(day == .today(in: zone) ? .bold : .semibold))
                        .foregroundStyle(day == .today(in: zone) ? Color.accentColor : .primary)
                        .frame(minWidth: 90, maxWidth: .infinity)
                }
            }
            .frame(height: 28)
            Divider()
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    hourLabels
                    ForEach(days, id: \.self) { day in
                        dayColumn(day, entries: entries, personal: personal)
                    }
                }
            }
            .defaultScrollAnchor(UnitPoint(x: 0, y: 7.0 / 24.0))
        }
        .onAppear { showsPersonal = app.calendarOverlay.isEnabled(for: trip.id) && app.calendarOverlay.hasAccess }
        #if os(iOS)
        .sheet(item: $selectedEvent) { event in
            PersonalEventView(eventID: event.id, store: app.calendarOverlay.store)
        }
        #endif
    }

    private func header(start: LocalDate) -> some View {
        HStack {
            Button("Previous", systemImage: "chevron.left") { firstDay = start.adding(days: -effectiveSpan.rawValue) }
                .labelStyle(.iconOnly)
            Picker("Span", selection: Binding(get: { effectiveSpan }, set: { span = $0 })) {
                ForEach(CalendarSpan.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Button("Next", systemImage: "chevron.right") { firstDay = start.adding(days: effectiveSpan.rawValue) }
                .labelStyle(.iconOnly)
            Spacer()
            Toggle(isOn: Binding(get: { showsPersonal }, set: { newValue in
                Task {
                    if newValue, !app.calendarOverlay.hasAccess { await app.calendarOverlay.requestAccess() }
                    showsPersonal = newValue && app.calendarOverlay.hasAccess
                    app.calendarOverlay.setEnabled(showsPersonal, for: trip.id)
                }
            })) {
                Label("My calendar", systemImage: "calendar.badge.plus")
            }
            .toggleStyle(.button)
            .font(.caption)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private var hourLabels: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Text(Fmt.clock(hour * 60))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(height: hourHeight, alignment: .top)
            }
        }
        .frame(width: 56)
        .padding(.trailing, 4)
        .accessibilityHidden(true)
    }

    private func dayColumn(_ day: LocalDate, entries: [TimelineEntry], personal: [PersonalEvent]) -> some View {
        let dayStart = day.date(atMinutes: 0, in: zone)
        let dayEnd = day.adding(days: 1).date(atMinutes: 0, in: zone)
        let mine = entries.filter { entry in
            guard let interval = entry.interval else { return false }
            return interval.start < dayEnd && max(interval.end, interval.start.addingTimeInterval(1800)) > dayStart
        }
        let events = personal.filter { !$0.isAllDay && $0.start < dayEnd && $0.end > dayStart }
        let blocks = mine.map { entry in (id: entry.id, interval: displayInterval(entry.interval!)) }
            + events.map { (id: "p-\($0.id)", interval: DateInterval(start: $0.start, end: max($0.end, $0.start.addingTimeInterval(1800)))) }
        let placements = CalendarLayout.columns(blocks)

        return VStack(spacing: 0) {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { _ in
                            Rectangle().fill(.quaternary).frame(height: 0.5)
                            Spacer().frame(height: hourHeight - 0.5)
                        }
                    }
                    ForEach(events) { event in
                        block(id: "p-\(event.id)", interval: DateInterval(start: event.start, end: max(event.end, event.start.addingTimeInterval(1800))),
                              dayStart: dayStart, width: proxy.size.width, placements: placements) {
                            Button {
                                selectedEvent = event
                            } label: {
                                Text(event.title)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                    .padding(3)
                                    .background(event.color.opacity(0.12), in: .rect(cornerRadius: 4))
                                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(event.color.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("\(event.calendarTitle): \(event.title)"))
                        }
                    }
                    ForEach(mine) { entry in
                        block(id: entry.id, interval: displayInterval(entry.interval!), dayStart: dayStart, width: proxy.size.width, placements: placements) {
                            VStack(alignment: .leading, spacing: 1) {
                                Label(entry.title, systemImage: entry.kind.symbol)
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(2)
                                AssigneeInitials(ids: entry.assigneeIDs, travelers: travelers)
                                    .scaleEffect(0.8, anchor: .leading)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(3)
                            .background(color(for: entry.kind).opacity(0.25), in: .rect(cornerRadius: 4))
                            .overlay(alignment: .leading) { Rectangle().fill(color(for: entry.kind)).frame(width: 3) }
                            .contentShape(Rectangle())
                            .onTapGesture { edit(entry) }
                        }
                    }
                }
            }
            .frame(height: hourHeight * 24)
        }
        .frame(minWidth: 90, maxWidth: .infinity)
    }

    @ViewBuilder
    private func block<Content: View>(id: String, interval: DateInterval, dayStart: Date, width: CGFloat,
                                      placements: [String: CalendarLayout.Placement], @ViewBuilder content: () -> Content) -> some View {
        let placement = placements[id] ?? CalendarLayout.Placement(id: id, column: 0, columnCount: 1)
        let top = max(0, interval.start.timeIntervalSince(dayStart)) / 3600 * hourHeight
        let bottom = min(24 * 3600, interval.end.timeIntervalSince(dayStart)) / 3600 * hourHeight
        let columnWidth = (width - 4) / CGFloat(placement.columnCount)
        content()
            .frame(width: max(columnWidth - 2, 10), height: max(bottom - top, 18))
            .offset(x: 2 + CGFloat(placement.column) * columnWidth, y: top)
    }

    /// Point-in-time entries (check-in/out) get a 30-minute block so they're visible.
    private func displayInterval(_ interval: DateInterval) -> DateInterval {
        interval.duration > 0 ? interval : DateInterval(start: interval.start, duration: 1800)
    }

    private func color(for kind: TimelineEntryKind) -> Color {
        switch kind {
        case .flight, .train, .ferry, .otherTransport: .blue
        case .drive: .teal
        case .checkIn, .checkOut: .purple
        case .stop: .orange
        case .activity: .green
        }
    }

    private func edit(_ entry: TimelineEntry) {
        if let leg = trip.transports.first(where: { $0.id == entry.sourceID }) { model.editTarget = .transport(leg) }
        else if let stay = trip.lodgings.first(where: { $0.id == entry.sourceID }) { model.editTarget = .lodging(stay) }
        else if let place = trip.places.first(where: { $0.id == entry.sourceID }) { model.editTarget = .place(place) }
        else if let item = trip.itineraryItems.first(where: { $0.id == entry.sourceID }) { model.editTarget = .item(item) }
    }
}

#if os(iOS)
/// System event view for a tapped personal event (read-only).
private struct PersonalEventView: UIViewControllerRepresentable {
    let eventID: String
    let store: EKEventStore

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = EKEventViewController()
        controller.event = store.event(withIdentifier: eventID)
        controller.allowsEditing = false
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}
#endif
