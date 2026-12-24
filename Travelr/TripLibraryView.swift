import SwiftUI
import SwiftData
import PhotosUI

// MARK: - Trips database

struct TripLibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @Environment(TripImportCoordinator.self) private var importer
    @Query(sort: \TripIdea.name) private var ideas: [TripIdea]

    @State private var searchText = ""
    @State private var typeFilter: TripType?
    @State private var monthFilter: Int?
    @State private var reviewOnly = false
    @State private var sortOrder = SortOrder.name
    @State private var planTarget: PlanTarget?
    @State private var isPickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var isPickingFiles = false
    @State private var isPasting = false
    @AppStorage(FinderSettings.partyKey) private var defaultParty = TravelParty.family.rawValue

    enum SortOrder: String, CaseIterable, Identifiable {
        case name = "Name", region = "Region", newest = "Recently Added"
        var id: String { rawValue }
    }

    private var isFiltering: Bool {
        typeFilter != nil || monthFilter != nil || reviewOnly
    }

    private var filtered: [TripIdea] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let matches = ideas.filter { idea in
            if reviewOnly && !idea.needsReview { return false }
            if let typeFilter, !idea.tripTypes.contains(typeFilter) { return false }
            if let monthFilter,
               !idea.primeMonths.contains(monthFilter) && !idea.shoulderMonths.contains(monthFilter) {
                return false
            }
            guard !query.isEmpty else { return true }
            return [idea.name, idea.region, idea.summary, idea.notes]
                .contains { $0.localizedStandardContains(query) }
        }
        switch sortOrder {
        case .name:
            return matches   // @Query already sorts by name
        case .region:
            return matches.sorted {
                $0.region.localizedStandardCompare($1.region) == .orderedAscending
            }
        case .newest:
            return matches.sorted { $0.createdAt > $1.createdAt }
        }
    }

    var body: some View {
        let shown = filtered
        List {
            if isFiltering || !searchText.isEmpty {
                Section {
                    ForEach(shown) { idea in row(idea) }
                        .onDelete { delete(shown, at: $0) }
                } header: {
                    Text("\(shown.count) of \(ideas.count) trips")
                }
            } else {
                ForEach(shown) { idea in row(idea) }
                    .onDelete { delete(shown, at: $0) }
            }
        }
        .searchable(text: $searchText, prompt: "Search trips")
        .overlay { emptyState(shownCount: shown.count) }
        .navigationTitle("Ideas")
        .sheet(item: $planTarget) { target in
            AddToPlanSheet(destination: target.destination,
                           suggestedStart: RecommendationEngine.suggestedStart(for: target.destination),
                           party: TravelParty(rawValue: defaultParty) ?? .family)
        }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photos, maxSelectionCount: 10, matching: .images)
        .onChange(of: photos) { _, picked in
            guard !picked.isEmpty else { return }
            photos = []
            Task { await importer.importPhotos(picked, context: context) }
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: TripImportCoordinator.fileTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await importer.importPicked(urls, context: context) }
            case .failure(let error): importer.lastError = error.localizedDescription
            }
        }
        .sheet(isPresented: $isPasting) {
            PasteIdeasSheet { text in Task { await importer.importText(text, context: context) } }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add Trip Idea", systemImage: "plus") {
                    Button("New Idea", systemImage: "square.and.pencil") { router.open(.addIdea) }
                    Section("Import") {
                        Button("From Photos or Screenshots", systemImage: "photo.on.rectangle") { isPickingPhotos = true }
                        Button("From Files", systemImage: "doc") { isPickingFiles = true }
                        Button("Paste a List", systemImage: "list.clipboard") { isPasting = true }
                    }
                    .disabled(importer.isImporting)
                } primaryAction: {
                    router.open(.addIdea)
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                filterMenu
            }
        }
    }

    private func row(_ idea: TripIdea) -> some View {
        NavigationLink {
            TripIdeaEditor(idea: idea)
        } label: {
            IdeaRow(idea: idea)
        }
        .swipeActions(edge: .leading) {
            Button("Add to Plan", systemImage: "calendar.badge.plus") {
                planTarget = PlanTarget(destination: idea.destination)
            }
            .tint(.accentColor)
        }
        .contextMenu {
            Button("Add to Plan", systemImage: "calendar.badge.plus") {
                planTarget = PlanTarget(destination: idea.destination)
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Trip Type", selection: $typeFilter) {
                Text("All Types").tag(TripType?.none)
                ForEach(TripType.allCases) { type in
                    Label(type.rawValue, systemImage: type.icon).tag(TripType?.some(type))
                }
            }
            .pickerStyle(.menu)

            Picker("In Season", selection: $monthFilter) {
                Text("Any Month").tag(Int?.none)
                ForEach(1...12, id: \.self) { month in
                    Text(Calendar.current.monthSymbols[month - 1]).tag(Int?.some(month))
                }
            }
            .pickerStyle(.menu)

            Toggle("Needs Review Only", isOn: $reviewOnly)

            Picker("Sort By", selection: $sortOrder) {
                ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)

            if isFiltering {
                Button("Clear Filters", role: .destructive) {
                    typeFilter = nil
                    monthFilter = nil
                    reviewOnly = false
                }
            }
        } label: {
            Label("Filter",
                  systemImage: isFiltering ? "line.3.horizontal.decrease.circle.fill"
                                           : "line.3.horizontal.decrease.circle")
        }
    }

    @ViewBuilder
    private func emptyState(shownCount: Int) -> some View {
        if ideas.isEmpty {
            ContentUnavailableView {
                Label("No Trips Yet", systemImage: "map")
            } description: {
                Text("Add a trip idea, choose a trip folder in Settings, or start with the sample trips. Until then, recommendations use the samples.")
            } actions: {
                Button("Add Trip Idea") { router.open(.addIdea) }
                    .buttonStyle(.borderedProminent)
                Button("Add Sample Trips") { addSampleTrips() }
            }
        } else if shownCount == 0 {
            ContentUnavailableView.search(text: searchText)
        }
    }

    private func delete(_ shown: [TripIdea], at offsets: IndexSet) {
        for index in offsets { context.delete(shown[index]) }
    }

    private func addSampleTrips() {
        let existing = Set(ideas.map(\.dedupKey))
        for seed in SeedData.destinations
        where !existing.contains(TripIdea.dedupKey(name: seed.name, region: seed.region)) {
            context.insert(TripIdea(destination: seed))
        }
    }
}

// MARK: - Paste

/// Several ideas at once, one per line — from Notes, a message or a spreadsheet.
struct PasteIdeasSheet: View {
    let onImport: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var count: Int { TripImportManager.listLines(in: text).count }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("One trip per line", text: $text, axis: .vertical)
                        .lineLimit(8...20)
                    PasteButton(payloadType: String.self) { strings in
                        text += (text.isEmpty ? "" : "\n") + strings.joined(separator: "\n")
                    }
                } footer: {
                    Text("Notes after a dash are kept, like “Zion — go in spring”. Rows copied from a spreadsheet work too. Trips already on your list are skipped.")
                }
            }
            .navigationTitle("Paste a List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        onImport(text)
                        dismiss()
                    }
                    .disabled(count == 0)
                }
            }
        }
    }
}

// MARK: - Row

struct IdeaRow: View {
    let idea: TripIdea

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(idea.name.isEmpty ? "Untitled" : idea.name)
                    .font(.headline)
                if idea.needsReview {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Needs review")
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(idea.tripTypes) { type in
                        Image(systemName: type.icon)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(idea.tripTypes.map(\.rawValue).joined(separator: ", "))
            }
            if !idea.region.isEmpty {
                Text(idea.region)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            MonthStrip(prime: idea.primeMonths, shoulder: idea.shoulderMonths)
        }
        .padding(.vertical, 2)
    }
}

/// Twelve small bars, January to December: solid = best, faint = OK.
struct MonthStrip: View {
    let prime: [Int]
    let shoulder: [Int]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...12, id: \.self) { month in
                RoundedRectangle(cornerRadius: 2)
                    .fill(prime.contains(month) ? Color.accentColor
                          : shoulder.contains(month) ? Color.accentColor.opacity(0.35)
                          : Color(.tertiarySystemFill))
                    .frame(height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let names = Calendar.current.monthSymbols
        let best = prime.sorted().map { names[$0 - 1] }
        return best.isEmpty ? "No best months set" : "Best in " + best.formatted(.list(type: .and))
    }
}

// MARK: - Editor

struct TripIdeaEditor: View {
    @Bindable var idea: TripIdea
    /// Shown once at the top, e.g. "planned on device instead".
    var notice: String? = nil

    @AppStorage(PlannerEngine.storageKey) private var engineRaw = PlannerEngine.onDevice.rawValue
    @State private var isLocating = false
    @State private var isPlanning = false
    @State private var planError: String?
    @State private var planTarget: PlanTarget?
    @AppStorage(FinderSettings.partyKey) private var defaultParty = TravelParty.family.rawValue
    @Environment(AppModel.self) private var app

    private let monthNames = Calendar.current.shortMonthSymbols
    private var engine: PlannerEngine { PlannerEngine(rawValue: engineRaw) ?? .onDevice }

    var body: some View {
        Form {
            if let notice {
                Section {
                    Label(notice, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            if idea.needsReview {
                Section {
                    Label("Add at least one trip type and some months so this idea can be recommended.",
                          systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                TextField("Your notes", text: $idea.notes, axis: .vertical)
                    .lineLimit(2...6)
                Button {
                    buildOut()
                } label: {
                    HStack {
                        Label(isPlanning ? engine.workingLabel : "Build Out with \(engine.shortName)",
                              systemImage: "sparkles")
                        if isPlanning {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isPlanning || (idea.notes.isEmpty && idea.name.isEmpty))
            } header: {
                Text("Notes")
            } footer: {
                if let planError {
                    Text(planError).foregroundStyle(.red)
                } else {
                    Text("Fills in the details below from your notes. Anything already set may be updated.")
                }
            }

            Section("Details") {
                TextField("Name", text: $idea.name)
                TextField("Region", text: $idea.region)
                TextField("Summary", text: $idea.summary, axis: .vertical)
                TextField("Why go then", text: $idea.whyNow, axis: .vertical)
            }

            Section("Trip Type") {
                ForEach(TripType.allCases) { type in
                    Toggle(isOn: Binding(
                        get: { idea.tripTypes.contains(type) },
                        set: { on in
                            if on { idea.tripTypes.append(type) }
                            else { idea.tripTypes.removeAll { $0 == type } }
                        })) {
                        Label(type.rawValue, systemImage: type.icon)
                    }
                }
            }

            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                    ForEach(1...12, id: \.self) { month in
                        monthChip(month)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Season")
            } footer: {
                Text("Tap a month to cycle Off → OK → Best.")
            }

            Section("More") {
                Toggle("Kid-friendly", isOn: $idea.kidFriendly)
                Toggle("Permit required", isOn: $idea.permitRequired)
                Toggle("Driveable (used when no home is set)", isOn: $idea.driveableHint)
                Picker("Budget", selection: $idea.budgetTier) {
                    Text("$").tag(1)
                    Text("$$").tag(2)
                    Text("$$$").tag(3)
                }
                .pickerStyle(.segmented)
            }

            planningSection

            if !idea.planningTips.isEmpty {
                Section("Planning Tips") {
                    ForEach(idea.planningTips, id: \.self) { tip in
                        Label(tip, systemImage: "lightbulb")
                    }
                }
            }

            Section {
                if idea.coordinate != nil {
                    Label("On the map", systemImage: "mappin.circle.fill")
                } else {
                    Label("Not on the map yet", systemImage: "mappin.slash")
                        .foregroundStyle(.secondary)
                }
                Button {
                    locate()
                } label: {
                    HStack {
                        Text("Find on Map")
                        if isLocating {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isLocating || (idea.name.isEmpty && idea.region.isEmpty))
            } header: {
                Text("Location")
            } footer: {
                Text("Used to work out whether a trip is within driving distance of home.")
            }

            if !idea.sourceLinks.isEmpty {
                Section("Sources") {
                    ForEach(idea.sourceLinks, id: \.self) { link in
                        if let url = URL(string: link) {
                            Link(destination: url) {
                                Text(url.host() ?? link)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }

            if !idea.sourceFile.isEmpty {
                Section("Imported From") {
                    Text(idea.sourceFile)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(idea.name.isEmpty ? "New Idea" : idea.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button("Add to Plan", systemImage: "calendar.badge.plus") {
                    planTarget = PlanTarget(destination: idea.destination)
                }
                .disabled(idea.name.isEmpty)
            }
        }
        .sheet(item: $planTarget) { target in
            AddToPlanSheet(destination: target.destination,
                           suggestedStart: RecommendationEngine.suggestedStart(for: target.destination),
                           party: TravelParty(rawValue: defaultParty) ?? .family)
        }
        .onDisappear {
            idea.dedupKey = TripIdea.dedupKey(name: idea.name, region: idea.region)
            // Clears itself once the idea has what the recommender needs.
            if !idea.tripTypes.isEmpty && !(idea.primeMonths + idea.shoulderMonths).isEmpty {
                idea.needsReview = false
            }
        }
    }

    // MARK: Planning details

    private var planningSection: some View {
        Section {
            Picker("Getting There", selection: Binding(
                get: { TravelMode(rawValue: idea.travelModeRaw) ?? .unknown },
                set: { idea.travelModeRaw = $0.rawValue })) {
                ForEach(TravelMode.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
            if !idea.travelModeRaw.isEmpty {
                LabeledContent("Hours One Way") {
                    TextField("Hours", value: $idea.travelHours,
                              format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
            Stepper(idea.maxDays == 0 ? "Trip length: not set"
                    : "Trip length: \(idea.minDays)–\(idea.maxDays) days",
                    onIncrement: {
                        if idea.maxDays == 0 { idea.minDays = 2; idea.maxDays = 3 }
                        else { idea.maxDays = min(idea.maxDays + 1, 30) }
                    },
                    onDecrement: {
                        if idea.maxDays > idea.minDays { idea.maxDays -= 1 }
                        else if idea.minDays > 1 { idea.minDays -= 1; idea.maxDays = idea.minDays }
                        else { idea.minDays = 0; idea.maxDays = 0 }
                    })
            LabeledContent("Book Ahead (days)") {
                TextField("Days", value: $idea.bookAheadDays, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            TextField("Book first (e.g. campsite on recreation.gov)", text: $idea.anchorBooking)
            Stepper(idea.minKidAge == 0 ? "Any kid age" : "Kids \(idea.minKidAge)+",
                    value: $idea.minKidAge, in: 0...17)
            Picker("Comfort", selection: Binding(
                get: { ComfortRating(rawValue: idea.comfortRaw) ?? .unknown },
                set: { idea.comfortRaw = $0.rawValue })) {
                ForEach(ComfortRating.allCases) { Text($0.title).tag($0) }
            }
            Toggle("International (passports)", isOn: $idea.international)
            TextField("Heads up (safety or timing caveat)", text: $idea.headsUp, axis: .vertical)
        } header: {
            Text("Planning")
        } footer: {
            Text("Used to rank trips in the Finder and to build the plan's checklist when you add this to your plan.")
        }
    }

    private func monthChip(_ month: Int) -> some View {
        let isBest = idea.primeMonths.contains(month)
        let isOK = idea.shoulderMonths.contains(month)
        return Button {
            // Off → OK → Best → Off
            if isBest {
                idea.primeMonths.removeAll { $0 == month }
            } else if isOK {
                idea.shoulderMonths.removeAll { $0 == month }
                idea.primeMonths.append(month)
            } else {
                idea.shoulderMonths.append(month)
            }
        } label: {
            Text(monthNames[month - 1])
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isBest ? Color.accentColor
                            : isOK ? Color.accentColor.opacity(0.3)
                            : Color(.secondarySystemFill))
                .foregroundStyle(isBest ? .white : .primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Calendar.current.monthSymbols[month - 1])
        .accessibilityValue(isBest ? "Best" : isOK ? "OK" : "Off")
    }

    private func buildOut() {
        let notes = idea.notes.isEmpty ? idea.name : idea.notes
        let existing = idea.destination
        let engine = engine
        isPlanning = true
        planError = nil
        Task {
            do {
                let plan = try await TripPlanner.plan(notes: notes, existing: existing, engine: engine,
                                                      homeName: app.homeName)
                await idea.apply(plan)
                if let message = plan.notice { planError = message }
            } catch {
                planError = error.localizedDescription
            }
            isPlanning = false
        }
    }

    private func locate() {
        isLocating = true
        let destination = idea.destination
        Task {
            if let coordinate = await PlaceLookup.coordinate(for: destination) {
                idea.coordinate = coordinate
            }
            isLocating = false
        }
    }
}
