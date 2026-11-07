import SwiftUI
import SwiftData

// MARK: - Root

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TripImportCoordinator.self) private var importer
    @Query private var ideas: [TripIdea]

    @AppStorage(HomeSettings.latitudeKey) private var homeLatitude = 0.0
    @AppStorage(HomeSettings.longitudeKey) private var homeLongitude = 0.0
    @AppStorage(HomeSettings.isSetKey) private var homeIsSet = false
    @AppStorage(HomeSettings.maxDriveMilesKey) private var maxDriveMiles = HomeSettings.defaultMaxDriveMiles

    @State private var selectedMonths: Set<Int> = []
    @State private var selectedTypes: Set<TripType> = []
    @State private var kidsComing = false
    @State private var preferDriveable = false
    @State private var results: [ScoredDestination] = []
    @State private var showResults = false
    @State private var showSettings = false

    private let monthNames = Calendar.current.shortMonthSymbols

    var body: some View {
        NavigationStack {
            Form {
                Section("When do you want to go?") {
                    monthGrid
                }

                Section("What kind of trip?") {
                    typeGrid
                }

                Section("Preferences") {
                    Toggle("Kids coming along", isOn: $kidsComing)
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
                    .disabled(selectedMonths.isEmpty || selectedTypes.isEmpty)
                } footer: {
                    if ideas.isEmpty {
                        Text("Using sample trips. Choose a trip folder in Settings to use your own ideas.")
                    }
                }
            }
            .navigationTitle("Trip Finder")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") {
                        showSettings = true
                    }
                }
            }
            .navigationDestination(isPresented: $showResults) {
                ResultsView(results: results)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        // Settings presents the import UI itself while it's open.
        .tripImportUI(importer, isActive: !showSettings)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                Task { await importer.checkFolder(context: context) }
            }
        }
    }

    /// Ranked once per tap, not on every redraw of the results screen.
    private func findTrips() {
        let pool = ideas.isEmpty ? SeedData.destinations : ideas.map(\.destination)
        let home = HomeSettings.homeBase(isSet: homeIsSet,
                                         latitude: homeLatitude,
                                         longitude: homeLongitude,
                                         maxDriveMiles: maxDriveMiles)
        results = RecommendationEngine.recommend(
            for: TripQuery(months: selectedMonths,
                           tripTypes: selectedTypes,
                           kidsComingAlong: kidsComing,
                           preferDriveable: preferDriveable),
            from: pool,
            home: home)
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

// MARK: - Results

struct ResultsView: View {
    let results: [ScoredDestination]

    var body: some View {
        Group {
            if results.isEmpty {
                ContentUnavailableView(
                    "No matches",
                    systemImage: "airplane.circle",
                    description: Text("Try more months or trip types — everything in the list is out of season or filtered out.")
                )
            } else {
                List(results) { item in
                    DestinationCard(item: item)
                }
            }
        }
        .navigationTitle("Recommendations")
    }
}

struct DestinationCard: View {
    let item: ScoredDestination

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.destination.name)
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
            if !item.destination.region.isEmpty {
                Text(item.destination.region)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !item.destination.summary.isEmpty {
                Text(item.destination.summary)
                    .font(.body)
            }
            if !item.destination.whyNow.isEmpty {
                Text("Why now: \(item.destination.whyNow)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .italic()
            }

            HStack(spacing: 12) {
                if item.destination.permitRequired {
                    Label("Permit", systemImage: "doc.badge.clock").font(.caption2)
                }
                if item.isDriveable {
                    Label("Driveable", systemImage: "car").font(.caption2)
                }
                if item.destination.kidFriendly {
                    Label("Kid-friendly", systemImage: "figure.and.child.holdinghands").font(.caption2)
                }
            }
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    ContentView()
        .environment(TripImportCoordinator())
        .modelContainer(for: TripIdea.self, inMemory: true)
}
