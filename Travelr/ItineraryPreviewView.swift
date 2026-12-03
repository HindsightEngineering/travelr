import SwiftUI

/// What the itinerary preview plans.
struct ItineraryTarget: Identifiable, Hashable {
    let id = UUID()
    let destination: Destination
    /// Why it matched the description, from trip options.
    var fitReason: String = ""
    /// The person's own words; empty when planning straight from a pick.
    var notes: String = ""
    var start: Date?
    var nights: Int

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A day-by-day plan for one destination, then "Create Trip": the planner's
/// editor opens prefilled, and saving adds the days to the trip.
struct ItineraryPreviewView: View {
    let target: ItineraryTarget

    @Environment(AppModel.self) private var app
    @AppStorage(PlannerEngine.storageKey) private var engineRaw = PlannerEngine.onDevice.rawValue
    @AppStorage(FinderSettings.partyKey) private var defaultParty = TravelParty.family.rawValue

    @State private var hasDates = true
    @State private var start = Date.now
    @State private var nights = 4
    @State private var party = TravelParty.family
    @State private var itinerary: TripItinerary?
    /// The dates and party the current itinerary was planned for.
    @State private var plannedFor: PlanKey?
    @State private var isPlanning = false
    @State private var errorMessage: String?
    @State private var isCreating = false
    @State private var didLoad = false

    private struct PlanKey: Equatable {
        var start: Date?
        var nights: Int
        var party: TravelParty
    }

    private var engine: PlannerEngine { PlannerEngine(rawValue: engineRaw) ?? .onDevice }
    private var currentKey: PlanKey {
        PlanKey(start: hasDates ? Calendar.current.startOfDay(for: start) : nil, nights: nights, party: party)
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(target.destination.name).font(.title3.weight(.semibold))
                    let subtitle = [target.destination.region, target.destination.travelLabel].filter { !$0.isEmpty }
                    if !subtitle.isEmpty {
                        Text(subtitle.joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                    if !target.fitReason.isEmpty {
                        Text(target.fitReason).font(.callout).foregroundStyle(Color.accentColor)
                    }
                }
            }

            Section("When & who") {
                Toggle("Dates Picked", isOn: $hasDates)
                if hasDates {
                    DatePicker("Start", selection: $start, displayedComponents: .date)
                }
                Stepper("\(nights) night\(nights == 1 ? "" : "s")", value: $nights, in: 1...21)
                Picker("Who's Going", selection: $party) {
                    ForEach(TravelParty.allCases) { Text($0.title).tag($0) }
                }
                if itinerary != nil, plannedFor != currentKey {
                    Button("Re-plan for These Dates", systemImage: "arrow.clockwise") {
                        Task { await plan() }
                    }
                    .disabled(isPlanning)
                }
            }

            if isPlanning {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Planning the days with \(engine.shortName)…")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                    Button("Try Again") { Task { await plan() } }
                }
            }

            if let itinerary {
                itinerarySections(itinerary)
            }
        }
        .navigationTitle("Itinerary")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button("New Itinerary", systemImage: "sparkles") {
                    Task { await plan() }
                }
                .disabled(isPlanning)
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    isCreating = true
                } label: {
                    Text(itinerary == nil ? "Create Trip Without Itinerary" : "Create Trip")
                        .fontWeight(.semibold)
                }
                .disabled(isPlanning)
            }
        }
        .sheet(isPresented: $isCreating) {
            AddToPlanSheet(destination: target.destination,
                           suggestedStart: hasDates ? start : nil,
                           party: party,
                           nights: nights,
                           itinerary: itinerary)
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            start = target.start ?? RecommendationEngine.suggestedStart(for: target.destination) ?? .now
            hasDates = true
            nights = target.nights
            party = TravelParty(rawValue: defaultParty) ?? .family
            await plan()
        }
    }

    // MARK: Itinerary

    @ViewBuilder
    private func itinerarySections(_ plan: TripItinerary) -> some View {
        if let notice = plan.notice {
            Section {
                Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
            }
        }
        if !plan.stayArea.isEmpty {
            Section("Where to stay") {
                VStack(alignment: .leading, spacing: 2) {
                    Label(plan.stayArea, systemImage: "bed.double").font(.headline)
                    if !plan.stayReason.isEmpty {
                        Text(plan.stayReason).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        ForEach(plan.days) { day in
            Section {
                ForEach(day.stops) { stop in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(stop.minutes.map(timeText) ?? "Anytime")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 64, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Label(stop.title, systemImage: symbol(for: stop.category))
                            if !stop.placeName.isEmpty && stop.placeName != stop.title {
                                Text(stop.placeName).font(.subheadline).foregroundStyle(.secondary)
                            }
                            if !stop.note.isEmpty {
                                Text(stop.note).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text(dayHeader(day))
            }
        }
        if !plan.tips.isEmpty {
            Section("Tips") {
                ForEach(plan.tips, id: \.self) { Text($0).font(.subheadline) }
            }
        }
        if !plan.sources.isEmpty {
            Section("Sources") {
                ForEach(plan.sources, id: \.self) { source in
                    if let url = URL(string: source) {
                        Link(url.host() ?? source, destination: url).font(.subheadline)
                    }
                }
            }
        }
    }

    private func dayHeader(_ day: TripItinerary.Day) -> String {
        var label = "Day \(day.index + 1)"
        if hasDates, let date = Calendar.current.date(byAdding: .day, value: day.index, to: start) {
            label += " · " + date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return day.title.isEmpty ? label : "\(label) — \(day.title)"
    }

    private func timeText(_ minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func symbol(for category: String) -> String {
        switch category {
        case "food": "fork.knife"
        case "beach": "beach.umbrella"
        case "hike": "figure.hiking"
        case "sight": "binoculars"
        case "kidActivity": "figure.and.child.holdinghands"
        case "playground": "figure.play"
        default: "mappin"
        }
    }

    // MARK: Planning

    private func plan() async {
        isPlanning = true
        errorMessage = nil
        let key = currentKey
        let who = app.travelersSummary(for: party)
        let request = ItineraryRequest(destination: target.destination,
                                       notes: target.notes,
                                       start: key.start,
                                       nights: key.nights,
                                       travelers: who.text,
                                       homeName: app.homeName,
                                       hasNappers: who.hasNappers)
        do {
            itinerary = try await ItineraryPlanner.plan(request, engine: engine)
            plannedFor = key
        } catch {
            errorMessage = error.localizedDescription
        }
        isPlanning = false
    }
}
