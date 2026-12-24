import SwiftUI
import SwiftData

// MARK: - Results

/// Ranked picks, We Should Go style: score bar, reasons, cost, book-by date,
/// heads-up, and Add to Plan right on the card.
struct ResultsView: View {
    let results: RankedResults
    let party: TravelParty
    let pool: FinderPool

    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Query private var ideas: [TripIdea]
    @State private var itineraryTarget: ItineraryTarget?

    var body: some View {
        let savedKeys = Set(ideas.map(\.dedupKey))
        let planned = PlanBridge.plannedNames(in: app)
        let topScore = max(results.matches.first?.score ?? 1, 1)

        List {
            if !results.matches.isEmpty {
                Section {
                    ForEach(results.matches) { item in
                        DestinationCard(
                            item: item,
                            party: party,
                            topScore: topScore,
                            isPlanned: planned.covers(item.destination),
                            canSave: pool == .curated,
                            isSaved: savedKeys.contains(TripIdea.dedupKey(name: item.destination.name,
                                                                          region: item.destination.region)),
                            onPlan: {
                                itineraryTarget = ItineraryTarget(destination: item.destination,
                                                                  start: item.suggestedStart,
                                                                  nights: item.destination.suggestedNights)
                            },
                            onSave: { save(item.destination) })
                    }
                } header: {
                    Text(results.matches.count == 1 ? "1 match" : "\(results.matches.count) matches")
                }
            }

            if !results.laterWhenKidsOlder.isEmpty {
                Section {
                    ForEach(results.laterWhenKidsOlder) { pick in
                        LabeledContent(pick.destination.name,
                                       value: "Youngest ~\(pick.neededAge)+")
                    }
                } header: {
                    Text("Fits once the kids are older")
                } footer: {
                    Text("These match everything else. They're held back because the youngest would be under the suggested age on the trip date.")
                }
            }
        }
        .overlay {
            if results.matches.isEmpty && results.laterWhenKidsOlder.isEmpty {
                ContentUnavailableView(
                    "No matches",
                    systemImage: "airplane.circle",
                    description: Text("Try more months, fewer trip types, or a looser budget or travel limit.")
                )
            }
        }
        .navigationTitle("Recommendations")
        .navigationDestination(item: $itineraryTarget) { target in
            ItineraryPreviewView(target: target)
        }
    }

    /// Copies a curated pick into the person's own trip list.
    private func save(_ destination: Destination) {
        let copy = destination.withNewID()
        let idea = TripIdea(destination: copy)
        if !destination.link.isEmpty { idea.sourceLinks = [destination.link] }
        context.insert(idea)
    }
}

// MARK: - Card

struct DestinationCard: View {
    let item: ScoredDestination
    var party: TravelParty = .family
    var topScore: Int = 1
    var isPlanned = false
    var canSave = false
    var isSaved = false
    var onPlan: () -> Void = {}
    var onSave: () -> Void = {}

    private var destination: Destination { item.destination }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(destination.name)
                    .font(.headline)
                Spacer()
                if (1...12).contains(item.bestMonth) {
                    Text("Best in \(Calendar.current.shortMonthSymbols[item.bestMonth - 1])")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.15))
                        .clipShape(Capsule())
                }
            }

            let subtitle = [destination.region, destination.travelLabel].filter { !$0.isEmpty }
            if !subtitle.isEmpty {
                Text(subtitle.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: Double(max(item.score, 0)), total: Double(topScore))
                .tint(.accentColor)
                .accessibilityLabel("Match strength")

            if !item.reasons.isEmpty {
                Text(item.reasons.joined(separator: " · "))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }

            if !destination.summary.isEmpty {
                Text(destination.summary)
                    .font(.body)
            }
            if !destination.whyNow.isEmpty {
                Text("Why now: \(destination.whyNow)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .italic()
            }

            planningFacts

            if !destination.headsUp.isEmpty {
                Label(destination.headsUp, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 12) {
                if destination.permitRequired {
                    Label("Permit", systemImage: "doc.badge.clock").font(.caption2)
                }
                if item.isDriveable {
                    Label("Driveable", systemImage: "car").font(.caption2)
                }
                if destination.kidFriendly {
                    Label("Kid-friendly", systemImage: "figure.and.child.holdinghands").font(.caption2)
                }
                if destination.comfort == .celebrated || destination.comfort == .welcome {
                    Label(destination.comfort.title, systemImage: "heart").font(.caption2)
                }
            }
            .foregroundStyle(.secondary)

            HStack {
                if isPlanned {
                    Label("In your plan", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                } else {
                    Button("Add to Plan", systemImage: "calendar.badge.plus", action: onPlan)
                        .buttonStyle(.borderedProminent)
                }
                if canSave {
                    if isSaved {
                        Label("Saved", systemImage: "bookmark.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Save to Ideas", systemImage: "bookmark", action: onSave)
                            .buttonStyle(.bordered)
                    }
                }
                Spacer()
                if let url = URL(string: destination.link), !destination.link.isEmpty {
                    Link(destination: url) {
                        Image(systemName: "safari")
                    }
                    .accessibilityLabel("Website")
                }
            }
            .controlSize(.small)
            // Each button acts on its own instead of the whole row.
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var planningFacts: some View {
        let cost = destination.cost(for: party)
        if cost != nil || item.bookBy != nil || destination.maxDays > 0 {
            VStack(alignment: .leading, spacing: 2) {
                if let cost {
                    Label("\(dollars(cost.lowerBound))–\(dollars(cost.upperBound)) · \(party.shortTitle.lowercased())",
                          systemImage: "dollarsign.circle")
                }
                if destination.maxDays > 0 {
                    Label("\(destination.minDays)–\(destination.maxDays) days", systemImage: "clock")
                }
                if let bookBy = item.bookBy {
                    if item.isBookingLate {
                        Label("Book now — the usual \(destination.bookAheadDays)-day lead time has passed",
                              systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    } else {
                        Label("Book by \(bookBy.formatted(date: .abbreviated, time: .omitted))"
                              + (destination.anchorBooking.isEmpty ? "" : ": \(destination.anchorBooking)"),
                              systemImage: "calendar.badge.clock")
                    }
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func dollars(_ amount: Int) -> String {
        amount.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}
