import Foundation
import SwiftData

// MARK: - Status

/// Same lifecycle as the We Should Go spec's Trip.status, so planned trips
/// carry over unchanged when that app's features land here.
nonisolated enum PlanStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case idea
    case planning
    case booked
    case completed
    case cancelled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .idea: "Idea"
        case .planning: "Planning"
        case .booked: "Booked"
        case .completed: "Done"
        case .cancelled: "Cancelled"
        }
    }

    var icon: String {
        switch self {
        case .idea: "lightbulb"
        case .planning: "pencil.and.list.clipboard"
        case .booked: "checkmark.seal"
        case .completed: "flag.checkered"
        case .cancelled: "xmark.circle"
        }
    }

    /// Still worth reminding about.
    var isActive: Bool { self == .idea || self == .planning || self == .booked }
}

nonisolated enum BookingKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case flight, drive, stay, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flight: "Flight"
        case .drive: "Drive"
        case .stay: "Stay"
        case .other: "Other"
        }
    }

    var icon: String {
        switch self {
        case .flight: "airplane"
        case .drive: "car"
        case .stay: "bed.double"
        case .other: "ticket"
        }
    }
}

// MARK: - Planned trip

/// A trip being planned: dates, bookings, a day-by-day plan, packing and a
/// derived checklist. Ported from We Should Go's "Your Plan" / My Trips.
///
/// CloudKit-safe like TripIdea: every property has a default, nothing is
/// unique, and relationships are optional. The source idea is kept as a
/// snapshot (its id plus copied details) rather than a relationship, so a
/// plan survives the idea being deleted.
@Model
final class PlannedTrip {
    var planID: String = UUID().uuidString
    /// TripIdea.ideaID or a curated pick's id; empty for trips made by hand.
    var sourceID: String = ""
    var name: String = ""
    var destinationName: String = ""
    var startDate: Date? = nil
    var nights: Int = 3
    var partyRaw: String = TravelParty.family.rawValue
    var statusRaw: String = PlanStatus.planning.rawValue
    var travelModeRaw: String = ""
    /// One-way hours from home.
    var travelHours: Double = 0
    var bookAheadDays: Int = 0
    var anchorBooking: String = ""
    var international: Bool = false
    var notes: String = ""
    /// Keys of checklist items ticked off (see `checklist(today:)`).
    var checklistDone: [String] = []
    var createdAt: Date = Date.now
    /// Bumped by every change made through the helpers below, including
    /// changes to bookings, stops and packing, so "Date modified" sorting
    /// reflects them (We Should Go spec §3 rule).
    var modifiedAt: Date = Date.now

    @Relationship(deleteRule: .cascade, inverse: \TripBooking.trip)
    var bookings: [TripBooking]? = []
    @Relationship(deleteRule: .cascade, inverse: \TripStop.trip)
    var stops: [TripStop]? = []
    @Relationship(deleteRule: .cascade, inverse: \PackingItem.trip)
    var packing: [PackingItem]? = []

    init() {}

    /// Starts a plan from an idea or curated pick.
    static func make(from destination: Destination, start: Date?, nights: Int,
                     party: TravelParty, status: PlanStatus) -> PlannedTrip {
        let trip = PlannedTrip()
        trip.sourceID = destination.id
        trip.name = destination.name
        trip.destinationName = destination.region.isEmpty
            ? destination.name
            : "\(destination.name), \(destination.region)"
        trip.startDate = start.map { Calendar.current.startOfDay(for: $0) }
        trip.nights = max(1, nights)
        trip.party = party
        trip.status = start == nil ? .idea : status
        trip.travelMode = destination.travelMode
        trip.travelHours = destination.travelHours
        // Like We Should Go: a trip with no known lead time still gets a
        // "book lodging / flights" reminder 60 days out.
        trip.bookAheadDays = destination.bookAheadDays > 0 || !destination.anchorBooking.isEmpty
            ? destination.bookAheadDays : 60
        trip.anchorBooking = destination.anchorBooking
        trip.international = destination.international
        trip.notes = [destination.summary, destination.headsUp.isEmpty ? "" : "Heads up: \(destination.headsUp)"]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        return trip
    }

    // MARK: Typed accessors

    var status: PlanStatus {
        get { PlanStatus(rawValue: statusRaw) ?? .planning }
        set { statusRaw = newValue.rawValue }
    }

    var party: TravelParty {
        get { TravelParty(rawValue: partyRaw) ?? .family }
        set { partyRaw = newValue.rawValue }
    }

    var travelMode: TravelMode {
        get { TravelMode(rawValue: travelModeRaw) ?? .unknown }
        set { travelModeRaw = newValue.rawValue }
    }

    /// The day you come home.
    var endDate: Date? {
        startDate.flatMap { Calendar.current.date(byAdding: .day, value: nights, to: $0) }
    }

    /// Days in the day-by-day plan (start through return day), capped like
    /// We Should Go so a long trip doesn't make a huge screen.
    var dayCount: Int { min(nights + 1, 21) }

    var sortedBookings: [TripBooking] { (bookings ?? []).sorted { $0.order < $1.order } }
    var sortedPacking: [PackingItem] { (packing ?? []).sorted { $0.order < $1.order } }

    func plannedStops(onDay day: Int) -> [TripStop] {
        (stops ?? []).filter { $0.isPlanned && $0.day == day }
            .sorted { ($0.time, $0.order) < ($1.time, $1.order) }
    }

    /// Ideas for the trip not yet put on a day.
    var options: [TripStop] {
        (stops ?? []).filter { !$0.isPlanned }.sorted { $0.order < $1.order }
    }

    // MARK: Changes

    func touch() { modifiedAt = .now }

    func addBooking(kind: BookingKind, title: String, detail: String, code: String) {
        let booking = TripBooking()
        booking.kind = kind
        booking.title = title
        booking.detail = detail
        booking.confirmationCode = code
        booking.order = (bookings?.map(\.order).max() ?? -1) + 1
        if bookings == nil { bookings = [] }
        bookings?.append(booking)
        touch()
    }

    /// - Parameter day: nil adds it as an option, not yet on a day.
    func addStop(name: String, day: Int?, time: String = "") {
        let stop = TripStop()
        stop.name = name
        stop.isPlanned = day != nil
        stop.day = day ?? 1
        stop.time = time
        stop.order = (stops?.map(\.order).max() ?? -1) + 1
        if stops == nil { stops = [] }
        stops?.append(stop)
        touch()
    }

    func schedule(_ stop: TripStop, onDay day: Int) {
        stop.isPlanned = true
        stop.day = day
        touch()
    }

    func moveToOptions(_ stop: TripStop) {
        stop.isPlanned = false
        touch()
    }

    func addPackingItems(_ names: [String]) {
        let existing = Set((packing ?? []).map { $0.name.lowercased() })
        var next = (packing?.map(\.order).max() ?? -1) + 1
        if packing == nil { packing = [] }
        for name in names where !existing.contains(name.lowercased()) {
            let item = PackingItem()
            item.name = name
            item.order = next
            next += 1
            packing?.append(item)
        }
        touch()
    }

    /// Deletes a booking, stop or packing item and marks the trip changed.
    func remove<Child: PersistentModel>(_ child: Child) {
        modelContext?.delete(child)
        touch()
    }

    func setChecklist(_ key: String, done: Bool) {
        checklistDone.removeAll { $0 == key }
        if done { checklistDone.append(key) }
        touch()
    }

    /// A copy with no dates, as an Idea — for repeat trips.
    func duplicate() -> PlannedTrip {
        let copy = PlannedTrip()
        copy.sourceID = sourceID
        copy.name = name + " (Copy)"
        copy.destinationName = destinationName
        copy.nights = nights
        copy.partyRaw = partyRaw
        copy.status = .idea
        copy.travelModeRaw = travelModeRaw
        copy.travelHours = travelHours
        copy.bookAheadDays = bookAheadDays
        copy.anchorBooking = anchorBooking
        copy.international = international
        copy.notes = notes
        for booking in sortedBookings {
            copy.addBooking(kind: booking.kind, title: booking.title,
                            detail: booking.detail, code: "")
        }
        for stop in (stops ?? []).sorted(by: { $0.order < $1.order }) {
            copy.addStop(name: stop.name, day: stop.isPlanned ? stop.day : nil, time: stop.time)
        }
        copy.addPackingItems(sortedPacking.map(\.name))
        return copy
    }
}

// MARK: - Children

@Model
final class TripBooking {
    var kindRaw: String = BookingKind.flight.rawValue
    var title: String = ""
    var detail: String = ""
    var confirmationCode: String = ""
    var order: Int = 0
    var createdAt: Date = Date.now
    var trip: PlannedTrip? = nil

    init() {}

    var kind: BookingKind {
        get { BookingKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }
}

/// A stop or activity. Planned stops sit on a day; the rest are options.
@Model
final class TripStop {
    var name: String = ""
    var isPlanned: Bool = false
    var day: Int = 1
    /// Free text ("9:00", "after nap") — sorts as text within a day.
    var time: String = ""
    var notes: String = ""
    var order: Int = 0
    var createdAt: Date = Date.now
    var trip: PlannedTrip? = nil

    init() {}
}

@Model
final class PackingItem {
    var name: String = ""
    var isPacked: Bool = false
    var order: Int = 0
    var trip: PlannedTrip? = nil

    init() {}
}

// MARK: - Checklist & next actions

nonisolated struct ChecklistItem: Identifiable, Sendable {
    var key: String
    var title: String
    var due: Date
    var done: Bool
    var id: String { key }
}

extension PlannedTrip {
    /// The We Should Go trip checklist: derived from dates, lead time, party
    /// and destination, never stored — only the ticks are.
    func checklist(today: Date = .now) -> [ChecklistItem] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: today)
        func days(_ n: Int, from date: Date) -> Date {
            calendar.date(byAdding: .day, value: n, to: date) ?? date
        }
        var items: [(String, String, Date)] = []
        if let start = startDate {
            items.append(("block", "Block dates on the family calendar", today))
            if bookAheadDays > 0 {
                let what = anchorBooking.isEmpty ? "lodging / flights" : anchorBooking
                items.append(("anchor", "Book anchor: \(what)", days(-bookAheadDays, from: start)))
            }
            if international {
                items.append(("passports", "Check passports (6+ months validity for everyone)",
                              days(-120, from: start)))
            }
            if party == .couple {
                items.append(("childcare", "Lock in childcare for the kids", days(-60, from: start)))
            }
            items.append(("t30", "T-30: rental car, key reservations, confirmations", days(-30, from: start)))
            items.append(("t7", "T-7: pack (kids first), offline maps, travel cards", days(-7, from: start)))
        } else {
            items.append(("dates", "Pick target dates for this idea", days(14, from: today)))
        }
        return items.map { ChecklistItem(key: $0.0, title: $0.1, due: $0.2,
                                         done: checklistDone.contains($0.0)) }
    }
}

nonisolated struct NextAction: Identifiable, Sendable {
    var tripName: String
    var planID: String
    var item: ChecklistItem
    var id: String { planID + "|" + item.key }
}

nonisolated enum PlanAgenda {
    /// Open checklist items across active trips, soonest first — the
    /// "Do this next" strip.
    @MainActor
    static func nextActions(for trips: [PlannedTrip], today: Date = .now,
                            limit: Int = 5) -> [NextAction] {
        trips.filter { $0.status.isActive }
            .flatMap { trip in
                trip.checklist(today: today).filter { !$0.done }.map {
                    NextAction(tripName: trip.name.isEmpty ? "Untitled trip" : trip.name,
                               planID: trip.planID, item: $0)
                }
            }
            .sorted { $0.item.due < $1.item.due }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - Packing templates

nonisolated enum PackingTemplates {
    struct Item: Sendable {
        var name: String
        var perDay: Bool
    }

    struct Template: Identifiable, Sendable {
        var name: String
        var items: [Item]
        var id: String { name }

        init(_ name: String, _ items: [Item]) {
            self.name = name
            self.items = items
        }
    }

    /// From We Should Go's PACKING_TEMPLATES.
    static let all: [Template] = [
        Template("Toddler & Family", [
            Item(name: "Diapers (6/day)", perDay: true),
            Item(name: "Wipes (travel + full pack)", perDay: false),
            Item(name: "Kids' snacks & water bottles", perDay: false),
            Item(name: "Car seat(s) + FAA label", perDay: false),
            Item(name: "Travel stroller (gate-check bag)", perDay: false),
            Item(name: "White noise machine & travel crib", perDay: false),
            Item(name: "Kids' meds, thermometer, first aid", perDay: false),
            Item(name: "Outfits per kid (1.5/day)", perDay: true),
        ]),
        Template("Beach & Springs", [
            Item(name: "Swimsuits & cover-ups", perDay: false),
            Item(name: "Quick-dry towels & sand blanket", perDay: false),
            Item(name: "Reef-safe sunscreen & sun hats", perDay: false),
            Item(name: "Water shoes", perDay: false),
            Item(name: "Dry bag & headlamp (night soaks)", perDay: false),
        ]),
        Template("Snow & Mountain", [
            Item(name: "Tire chains + gloves", perDay: false),
            Item(name: "Waterproof snow boots & snowsuits", perDay: false),
            Item(name: "Base layers & wool socks", perDay: true),
            Item(name: "Sleds / snow toys", perDay: false),
            Item(name: "Lip balm & sunglasses", perDay: false),
        ]),
        Template("Festival / Burn", [
            Item(name: "Shade structure / tent + rebar stakes", perDay: false),
            Item(name: "Goggles, dust masks & electrolyte packets", perDay: true),
            Item(name: "LED lighting for bike & body", perDay: false),
            Item(name: "Festival outfits", perDay: true),
            Item(name: "5-gal water jugs & reusable cup", perDay: false),
        ]),
        Template("International", [
            Item(name: "Passports (all travelers, 6+ months validity)", perDay: false),
            Item(name: "Global Entry card / proof of pending renewal", perDay: false),
            Item(name: "Travel credit card + lounge card", perDay: false),
            Item(name: "Universal power adapter & eSIM", perDay: false),
        ]),
    ]

    /// Item names for a template, with per-day items scaled to the trip.
    static func items(named template: String, days: Int) -> [String] {
        guard let match = all.first(where: { $0.name == template }) else { return [] }
        return match.items.map { $0.perDay ? "\($0.name) × \(days) days" : $0.name }
    }
}

// MARK: - Export

nonisolated enum PlanExport {
    /// All-day events for every dated, not-cancelled trip (We Should Go's
    /// .ics export). DTEND is exclusive, so it's the day after you get home.
    @MainActor
    static func ics(for trips: [PlannedTrip], now: Date = .now) -> String {
        func day(_ date: Date) -> String {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        let stamp = ISO8601DateFormatter().string(from: now)
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Travelr//EN", "CALSCALE:GREGORIAN"]
        for trip in trips where trip.status != .cancelled {
            guard let start = trip.startDate, let end = trip.endDate,
                  let after = Calendar.current.date(byAdding: .day, value: 1, to: end) else { continue }
            lines += ["BEGIN:VEVENT",
                      "UID:\(trip.planID)@travelr",
                      "DTSTAMP:\(stamp)",
                      "DTSTART;VALUE=DATE:\(day(start))",
                      "DTEND;VALUE=DATE:\(day(after))",
                      "SUMMARY:\(escape(trip.name))"]
            if !trip.destinationName.isEmpty { lines.append("LOCATION:\(escape(trip.destinationName))") }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// A plain-text trip summary to share or print.
    @MainActor
    static func summary(for trip: PlannedTrip) -> String {
        var out = [trip.name]
        if let start = trip.startDate, let end = trip.endDate {
            out.append("\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted)) · \(trip.nights) nights")
        }
        if !trip.destinationName.isEmpty { out.append(trip.destinationName) }
        let bookings = trip.sortedBookings
        if !bookings.isEmpty {
            out.append("\nGETTING THERE & STAYS")
            for b in bookings {
                var line = "• \(b.kind.title): \(b.title)"
                if !b.detail.isEmpty { line += " — \(b.detail)" }
                if !b.confirmationCode.isEmpty { line += " (conf. \(b.confirmationCode))" }
                out.append(line)
            }
        }
        out.append("\nDAY BY DAY")
        for day in 1...trip.dayCount {
            let stops = trip.plannedStops(onDay: day)
            var label = "Day \(day)"
            if let start = trip.startDate,
               let date = Calendar.current.date(byAdding: .day, value: day - 1, to: start) {
                label += " · " + date.formatted(.dateTime.weekday(.abbreviated).month().day())
            }
            out.append(label)
            out += stops.isEmpty ? ["  (open)"]
                : stops.map { "  • " + ($0.time.isEmpty ? "" : "\($0.time) ") + $0.name }
        }
        if !trip.notes.isEmpty { out.append("\nNOTES\n" + trip.notes) }
        return out.joined(separator: "\n")
    }
}
