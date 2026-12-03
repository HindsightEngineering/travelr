import SwiftUI
import SwiftData

/// Several destinations matching a described trip. The person picks which
/// to save to My Trips, or plans one straight away.
///
/// Used from the Finder's "Describe a trip" box and from Quick Add.
struct TripOptionsView: View {
    let notes: String
    /// Shown as a Done button when set (Quick Add closes its sheet).
    var onDone: (() -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Query private var ideas: [TripIdea]
    @Query private var plans: [PlannedTrip]
    @AppStorage(PlannerEngine.storageKey) private var engineRaw = PlannerEngine.onDevice.rawValue
    @AppStorage(HomeSettings.nameKey) private var homeName = ""
    @AppStorage(HomeSettings.isSetKey) private var homeIsSet = false
    @AppStorage(HouseholdSettings.partyKey) private var defaultParty = TravelParty.family.rawValue

    @State private var options: [TripPlan] = []
    @State private var notice: String?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var selected: Set<String> = []
    /// Option id → the idea it was saved as, this session.
    @State private var saved: [String: TripIdea] = [:]
    @State private var isSaving = false
    @State private var planTarget: PlanTarget?

    private var engine: PlannerEngine { PlannerEngine(rawValue: engineRaw) ?? .onDevice }

    var body: some View {
        List {
            Section("You asked for") {
                Text(notes)
            }

            if isLoading {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(engine.workingLabel)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Finding several destinations with \(engine.shortName).")
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                    Button("Try Again") { Task { await load() } }
                }
            }

            if let notice {
                Section {
                    Label(notice, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }

            if !options.isEmpty {
                Section {
                    ForEach(options) { option in
                        optionRow(option)
                    }
                } header: {
                    Text("\(options.count) options")
                } footer: {
                    Text("Tap to select, then save the ones you like. Trips already in My Trips are marked.")
                }
            }
        }
        .navigationTitle("Trip Options")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                        .disabled(isLoading || isSaving)
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("New Options", systemImage: "arrow.clockwise") {
                    Task { await load() }
                }
                .disabled(isLoading)
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    Task { await saveSelected() }
                } label: {
                    Text(selected.isEmpty ? "Select Trips to Save" : "Save \(selected.count) to My Trips")
                        .fontWeight(.semibold)
                }
                .disabled(selected.isEmpty || isSaving)
            }
        }
        .task {
            if options.isEmpty && !isLoading { await load() }
        }
        .sheet(item: $planTarget) { target in
            AddToPlanSheet(destination: target.destination,
                           suggestedStart: RecommendationEngine.suggestedStart(for: target.destination),
                           party: TravelParty(rawValue: defaultParty) ?? .family)
        }
    }

    // MARK: Row

    private func optionRow(_ option: TripPlan) -> some View {
        let existing = existingIdea(for: option)
        let savedIdea = saved[option.id] ?? existing
        let isSelected = selected.contains(option.id)
        let dest = option.destination

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard savedIdea == nil else { return }
                if isSelected { selected.remove(option.id) } else { selected.insert(option.id) }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: savedIdea != nil ? "checkmark.circle.fill"
                          : isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(savedIdea != nil ? Color.green
                                         : isSelected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(dest.name).font(.headline)
                        let subtitle = [dest.region, travelText(dest)].filter { !$0.isEmpty }
                        if !subtitle.isEmpty {
                            Text(subtitle.joined(separator: " · "))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if !option.fitReason.isEmpty {
                            Text(option.fitReason)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }
                        if !dest.summary.isEmpty {
                            Text(dest.summary).font(.body)
                        }
                        MonthStrip(prime: months(dest, .prime), shoulder: months(dest, .shoulder))
                            .padding(.vertical, 2)
                        if !dest.whyNow.isEmpty {
                            Text("Why then: \(dest.whyNow)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if dest.bookAheadDays > 0 {
                            Label("Book about \(dest.bookAheadDays) days ahead"
                                  + (dest.anchorBooking.isEmpty ? "" : ": \(dest.anchorBooking)"),
                                  systemImage: "calendar.badge.clock")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if !dest.headsUp.isEmpty {
                            Label(dest.headsUp, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            HStack {
                if let savedIdea {
                    NavigationLink {
                        TripIdeaEditor(idea: savedIdea)
                    } label: {
                        Label(existing != nil && saved[option.id] == nil ? "Already in My Trips" : "Saved",
                              systemImage: "bookmark.fill")
                    }
                } else {
                    Spacer()
                }
                Spacer()
                if let savedIdea, plans.contains(where: { $0.sourceID == savedIdea.ideaID }) {
                    Label("In your plan", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button("Plan It", systemImage: "calendar.badge.plus") {
                        Task {
                            let idea = await save(option)
                            planTarget = PlanTarget(destination: idea.destination)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isSaving)
                }
            }
            .font(.subheadline)
            .controlSize(.small)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func travelText(_ dest: Destination) -> String {
        guard dest.travelMode != .unknown else { return "" }
        let hours = dest.travelHours > 0
            ? " ~\(dest.travelHours.formatted(.number.precision(.fractionLength(0...1)))) hr"
            : ""
        return dest.travelMode.title + hours
    }

    private func months(_ dest: Destination, _ fit: MonthFit) -> [Int] {
        dest.monthFit.filter { $0.value == fit }.keys.sorted()
    }

    // MARK: Loading & saving

    private func load() async {
        isLoading = true
        errorMessage = nil
        notice = nil
        selected = []
        let engine = engine
        let names = ideas.map(\.name)
        let home = homeIsSet ? homeName : nil
        do {
            let result = try await TripPlanner.options(notes: notes, engine: engine,
                                                       savedNames: names, homeName: home)
            options = result.plans
            notice = result.notice
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// A saved idea with the same name (and region, when both have one).
    private func existingIdea(for option: TripPlan) -> TripIdea? {
        let dest = option.destination
        let exact = TripIdea.dedupKey(name: dest.name, region: dest.region)
        if let match = ideas.first(where: { $0.dedupKey == exact }) { return match }
        let nameOnly = TripIdea.dedupKey(name: dest.name, region: "")
        return ideas.first { $0.dedupKey.hasPrefix(nameOnly) }
    }

    @discardableResult
    private func save(_ option: TripPlan) async -> TripIdea {
        if let idea = saved[option.id] ?? existingIdea(for: option) { return idea }
        isSaving = true
        let idea = TripIdea(destination: .blank, needsReview: true)
        idea.notes = notes
        await idea.apply(option)
        context.insert(idea)
        saved[option.id] = idea
        selected.remove(option.id)
        isSaving = false
        return idea
    }

    private func saveSelected() async {
        for option in options where selected.contains(option.id) {
            await save(option)
        }
    }
}

/// What the Add to Plan sheet is planning.
struct PlanTarget: Identifiable {
    let destination: Destination
    var id: String { destination.id }
}
