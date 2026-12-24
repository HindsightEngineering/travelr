import SwiftData
import SwiftUI
import WeShouldGoDomain
import WeShouldGoSync

/// Hero header + Overview strip, shown at the top of Plan, Bookings and Lists.
struct TripHeaderSection: View {
    let trip: Trip
    let travelers: [Traveler]

    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                if let image = Image(data: trip.coverImageData) {
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(height: 180)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .clipShape(.rect(cornerRadius: 16))
                        .backgroundExtensionEffect()
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if !trip.destinationName.isEmpty {
                        Text(trip.destinationName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { headerFacts }
                        VStack(alignment: .leading, spacing: 4) { headerFacts }
                    }
                    TripStatsLine(trip: trip)
                    HStack {
                        if !travelers.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(travelers) { TravelerBadge(traveler: $0) }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("Travelers: \(travelers.map(\.name).formatted(.list(type: .and)))"))
                        }
                        Spacer()
                        if let info = app.zoneInfo(for: trip), info.isShared {
                            Label(info.isOwnedByMe ? String(localized: "Shared") : String(localized: "Shared with me"),
                                  systemImage: "person.2.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ParticipantInitials(names: info.participantNames)
                            if info.permission == .readOnly {
                                StatusBadge(text: String(localized: "View only"), symbol: "eye", tint: .secondary)
                            }
                        }
                    }
                }
                OverviewStrip(trip: trip, travelers: travelers)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
        }
    }

    @ViewBuilder
    private var headerFacts: some View {
        if let range = Fmt.dateRange(start: trip.start, end: trip.end) {
            Text(range).font(.headline)
            if trip.datesAreTentative {
                StatusBadge(text: String(localized: "Tentative"), symbol: "questionmark.circle", tint: .orange)
            }
        } else {
            Text(trip.targetWindow.isEmpty ? String(localized: "No dates yet") : trip.targetWindow)
                .font(.headline)
        }
        if let countdown = Fmt.countdown(TripCountdown(start: trip.start, end: trip.end, today: .today())) {
            Text(countdown).foregroundStyle(.tint)
        }
        TripStatusChip(status: trip.status)
    }
}

/// The 3–4 most important facts right now (spec §5.2).
struct OverviewStrip: View {
    let trip: Trip
    let travelers: [Traveler]

    var body: some View {
        let facts = Self.facts(for: trip, travelers: travelers, now: .now)
        if !facts.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(facts) { fact in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(fact.title, systemImage: fact.symbol)
                                .font(.caption)
                                .foregroundStyle(fact.isWarning ? Color.orange : Color.secondary)
                            Text(fact.value)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(minWidth: 140, maxWidth: 240, alignment: .leading)
                        .background(.background.secondary, in: .rect(cornerRadius: 12))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    struct Fact: Identifiable {
        var id: String
        var title: String
        var value: String
        var symbol: String
        var isWarning = false
    }

    static func facts(for trip: Trip, travelers: [Traveler], now: Date) -> [Fact] {
        var facts: [Fact] = []
        let today = LocalDate.today(in: trip.timeZone, now: now)

        let upcomingLeg = trip.orderedTransports.first { ($0.effectiveArriveAt ?? $0.departAt ?? .distantFuture) >= now }
        if let leg = upcomingLeg {
            var value = leg.displayTitle.isEmpty ? leg.kind.label : leg.displayTitle
            if let depart = leg.departAt {
                value += " · " + Fmt.dateTime(depart, in: leg.departTimeZone)
            }
            facts.append(Fact(id: "leg", title: String(localized: "Next leg"), value: value, symbol: leg.kind.symbol))
        }

        let night = trip.isInProgress(today: today) ? today : trip.start
        if let night {
            let noon = night.date(atMinutes: 23 * 60, in: trip.timeZone)
            if let stay = trip.lodgings.first(where: { ($0.checkIn ?? .distantFuture) <= noon && noon <= ($0.checkOut ?? .distantPast) }) {
                let title = trip.isInProgress(today: today) ? String(localized: "Tonight") : String(localized: "First night")
                facts.append(Fact(id: "stay", title: title, value: stay.name, symbol: "bed.double.fill"))
            }
        }

        let items = trip.packingLists.flatMap(\.items)
        if !items.isEmpty {
            let open = items.count(where: { !$0.isPacked })
            facts.append(Fact(
                id: "packing", title: String(localized: "Packing"),
                value: open == 0 ? String(localized: "All packed") : String(localized: "\(open) to pack"),
                symbol: "checklist"
            ))
        }

        if let deadline = trip.lodgings.compactMap(\.freeCancellationUntil).filter({ $0 > now }).min(),
           deadline.timeIntervalSince(now) < 14 * 24 * 3600 {
            facts.append(Fact(
                id: "cancel", title: String(localized: "Free cancellation ends"),
                value: deadline.formatted(date: .abbreviated, time: .omitted), symbol: "calendar.badge.exclamationmark", isWarning: true
            ))
        }

        let costs = trip.bookedCosts
        if !costs.isEmpty {
            facts.append(Fact(
                id: "cost", title: String(localized: "Booked so far"),
                value: costs.map { $0.total.formatted(.currency(code: $0.currencyCode).precision(.fractionLength(0))) }.joined(separator: " + "),
                symbol: "creditcard"
            ))
        }

        let warnings = AssignmentChecker.warnings(
            entries: trip.allTimelineEntries(), travelers: travelers.map(\.info),
            tripTravelerIDs: trip.travelerIDs, napTimeZoneID: trip.timeZoneID
        ).filter { !$0.isPositive }
        if !warnings.isEmpty {
            facts.append(Fact(
                id: "warnings", title: String(localized: "Check the plan"),
                value: String(localized: "\(warnings.count) warnings"), symbol: "exclamationmark.triangle", isWarning: true
            ))
        }
        return facts
    }
}
