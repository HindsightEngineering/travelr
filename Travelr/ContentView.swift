import SwiftUI
import SwiftData

// MARK: - Root

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TripImportCoordinator.self) private var importer
    @Environment(AppRouter.self) private var router
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.selectedTab) {
            Tab("Find", systemImage: "magnifyingglass", value: AppTab.finder) {
                TripFinderView()
            }
            // The trip planner (from We Should Go) reads its own store.
            Tab("Trips", systemImage: "suitcase", value: AppTab.trips) {
                TripsTab()
                    .modelContainer(app.container)
            }
            Tab("Ideas", systemImage: "map", value: AppTab.ideas) {
                NavigationStack {
                    TripLibraryView()
                }
            }
            Tab("Family", systemImage: "person.2", value: AppTab.family) {
                FamilyView()
                    .modelContainer(app.container)
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
                    .modelContainer(app.container)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .modifier(TripPlannerChrome())
        .sheet(isPresented: $router.showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $router.showQuickAdd) {
            QuickAddView()
        }
        // Settings presents the import UI itself while it's open; Quick Add
        // just makes it wait.
        .tripImportUI(importer, isActive: !router.isPresentingSheet)
        .onOpenURL { router.handle($0) }
        .onChange(of: router.pendingTripID, initial: true) { _, id in
            guard let id else { return }
            router.pendingTripID = nil
            app.openTrip(id)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                Task { await importer.checkFolder(context: context) }
            }
        }
    }
}

// MARK: - Trip Finder

/// Which list the Finder ranks.
enum FinderPool: String, CaseIterable, Identifiable {
    case mine, curated
    var id: String { rawValue }
}

struct TripFinderView: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppModel.self) private var app
    @Query private var ideas: [TripIdea]

    @AppStorage(HomeSettings.maxDriveMilesKey) private var maxDriveMiles = HomeSettings.defaultMaxDriveMiles
    @AppStorage(FinderSettings.partyKey) private var defaultParty = TravelParty.family.rawValue
    @AppStorage(PlannerEngine.storageKey) private var engineRaw = PlannerEngine.onDevice.rawValue

    // Describe a trip
    @State private var describeText = ""
    @State private var optionsRequest: OptionsRequest?

    // Filters
    @State private var pool = FinderPool.mine
    @State private var selectedMonths: Set<Int> = []
    @State private var selectedTypes: Set<TripType> = []
    @State private var party: TravelParty = .family
    @State private var length = TripLength.any
    @State private var travelLimit = TravelLimit.any
    @State private var maxBudget = 0          // 0 = any
    @State private var comfort = ComfortFilter.any
    @State private var preferDriveable = false
    @State private var results: RankedResults?
    @State private var showResults = false
    @State private var didLoadDefaults = false

    private let monthNames = Calendar.current.shortMonthSymbols
    private let budgets = [0, 2_000, 5_000, 10_000, 20_000]
    private var engine: PlannerEngine { PlannerEngine(rawValue: engineRaw) ?? .onDevice }

    var body: some View {
        NavigationStack {
            Form {
                describeSection

                Section {
                    Picker("Search In", selection: $pool) {
                        Text(ideas.isEmpty ? "Sample Ideas" : "My Ideas (\(ideas.count))").tag(FinderPool.mine)
                        Text("Curated Picks (\(CuratedPicks.destinations.count))").tag(FinderPool.curated)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    if pool == .curated {
                        Text("Hand-researched trips with trip lengths, costs and booking lead times. Travel times are from North County San Diego.")
                    } else if ideas.isEmpty {
                        Text("Using sample trips. Add your own ideas, or choose a trip folder in Settings.")
                    }
                }

                Section {
                    monthGrid
                } header: {
                    Text("When do you want to go?")
                } footer: {
                    Text(selectedMonths.isEmpty ? "No months picked means any time — each trip is placed in its next peak month." : "")
                }

                Section("How long?") {
                    Picker("Length", selection: $length) {
                        ForEach(TripLength.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Who's going?") {
                    Picker("Who's going", selection: $party) {
                        ForEach(TravelParty.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section {
                    typeGrid
                } header: {
                    Text("Looking for (any of)")
                }

                Section("More") {
                    Picker("Travel", selection: $travelLimit) {
                        ForEach(TravelLimit.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Budget Up To", selection: $maxBudget) {
                        ForEach(budgets, id: \.self) { amount in
                            Text(amount == 0 ? "Any" : amount.formatted(.currency(code: "USD").precision(.fractionLength(0))))
                                .tag(amount)
                        }
                    }
                    Picker("Comfort", selection: $comfort) {
                        ForEach(ComfortFilter.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Prefer driveable", isOn: $preferDriveable)
                }

                Section {
                    Button {
                        findTrips()
                    } label: {
                        Text("Find My Trip")
                            .frame(maxWidth: .infinity)
                            .fontWeight(.semibold)
                    }
                }
            }
            .navigationTitle("Trip Finder")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset", role: .destructive) {
                        resetFilters()
                    }
                    .disabled(!hasSelections)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Trip Idea", systemImage: "plus") {
                        router.open(.addIdea)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") {
                        router.showSettings = true
                    }
                }
            }
            .navigationDestination(isPresented: $showResults) {
                if let results {
                    ResultsView(results: results, party: party, pool: pool)
                }
            }
            .navigationDestination(item: $optionsRequest) { request in
                TripOptionsView(notes: request.notes)
            }
            .onAppear {
                // The household default, once — not every time the tab shows.
                guard !didLoadDefaults else { return }
                didLoadDefaults = true
                party = TravelParty(rawValue: defaultParty) ?? .family
            }
        }
    }

    // MARK: Describe a trip

    private var describeSection: some View {
        Section {
            TextField("e.g. Drive to play in the snow, 2–3 nights with toddlers",
                      text: $describeText, axis: .vertical)
                .lineLimit(1...4)
                .submitLabel(.search)
                .onSubmit(findOptions)
            Button("Find Trip Options", systemImage: "sparkles", action: findOptions)
                .disabled(describeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } header: {
            Text("Describe a trip")
        } footer: {
            Text("Get several destinations that match, with \(engine.shortName). Pick the ones to save or plan.")
        }
    }

    private func findOptions() {
        let notes = describeText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else { return }
        optionsRequest = OptionsRequest(notes: notes)
    }

    // MARK: Filters

    private var hasSelections: Bool {
        !selectedMonths.isEmpty || !selectedTypes.isEmpty || preferDriveable
            || length != .any || travelLimit != .any || maxBudget != 0 || comfort != .any
    }

    private func resetFilters() {
        withAnimation {
            selectedMonths = []
            selectedTypes = []
            preferDriveable = false
            length = .any
            travelLimit = .any
            maxBudget = 0
            comfort = .any
            party = TravelParty(rawValue: defaultParty) ?? .family
        }
    }

    /// Ranked once per tap, not on every redraw of the results screen.
    private func findTrips() {
        let candidates: [Destination]
        switch pool {
        case .mine: candidates = ideas.isEmpty ? SeedData.destinations : ideas.map(\.destination)
        case .curated: candidates = CuratedPicks.destinations
        }
        // Home and kids' ages come from the trip planner (Settings → Home,
        // and the Family tab).
        let home = app.finderHome(maxDriveMiles: maxDriveMiles)
        var query = TripQuery(months: selectedMonths,
                              tripTypes: selectedTypes,
                              preferDriveable: preferDriveable)
        query.party = party
        query.length = length
        query.travelLimit = travelLimit
        query.maxBudgetDollars = maxBudget == 0 ? nil : maxBudget
        query.comfort = comfort
        query.youngestChildBirth = app.youngestChildBirth
        results = RecommendationEngine.rank(for: query, from: candidates, home: home)
        showResults = true
    }

    // MARK: Month chips

    private var monthGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
            ForEach(1...12, id: \.self) { month in
                let isOn = selectedMonths.contains(month)
                Button {
                    if isOn { selectedMonths.remove(month) }
                    else { selectedMonths.insert(month) }
                } label: {
                    Text(monthNames[month - 1])
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(isOn ? Color.accentColor : Color(.secondarySystemFill))
                        .foregroundStyle(isOn ? .white : .primary)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.monthSymbols[month - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Trip type chips

    private var typeGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 2), spacing: 8) {
            ForEach(TripType.allCases) { type in
                let isOn = selectedTypes.contains(type)
                Button {
                    if isOn { selectedTypes.remove(type) }
                    else { selectedTypes.insert(type) }
                } label: {
                    Label(type.rawValue, systemImage: type.icon)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(isOn ? Color.accentColor : Color(.secondarySystemFill))
                        .foregroundStyle(isOn ? .white : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// Wraps the described trip so each search pushes a fresh options screen.
struct OptionsRequest: Identifiable, Hashable {
    let id = UUID()
    let notes: String
}

#Preview {
    ContentView()
        .environment(TripImportCoordinator())
        .environment(AppRouter.shared)
        .modelContainer(for: TripIdea.self, inMemory: true)
        .environment(SampleData.previewApp)
}
