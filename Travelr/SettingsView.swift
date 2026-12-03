import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(TripImportCoordinator.self) private var importer

    // Home
    @AppStorage(HomeSettings.nameKey) private var homeName = ""
    @AppStorage(HomeSettings.latitudeKey) private var homeLatitude = 0.0
    @AppStorage(HomeSettings.longitudeKey) private var homeLongitude = 0.0
    @AppStorage(HomeSettings.isSetKey) private var homeIsSet = false
    @AppStorage(HomeSettings.maxDriveMilesKey) private var maxDriveMiles = HomeSettings.defaultMaxDriveMiles

    @State private var homeQuery = ""
    @State private var isLocating = false
    @State private var locateFailed = false

    // Household
    @AppStorage(HouseholdSettings.partyKey) private var defaultParty = TravelParty.family.rawValue
    @AppStorage(HouseholdSettings.youngestBirthKey) private var youngestBirth = 0.0

    // Folder — bound so labels update the moment a folder is picked.
    @AppStorage(TripFolder.bookmarkKey) private var folderBookmark: Data?
    @AppStorage(TripFolder.autoImportKey) private var autoImport = false
    @State private var showFolderPicker = false
    @State private var folderError: String?

    // Trip planner
    @AppStorage(PlannerEngine.storageKey) private var engineRaw = PlannerEngine.onDevice.rawValue
    @State private var apiKeyDraft = ""
    @State private var hasAPIKey = KeychainStore.string(for: ClaudeTripPlanner.keychainAccount) != nil

    @Query private var ideas: [TripIdea]

    var body: some View {
        NavigationStack {
            Form {
                homeSection
                driveLimitSection
                householdSection
                plannerSection
                folderSection

                Section {
                    NavigationLink {
                        TripLibraryView()
                    } label: {
                        LabeledContent("Trip Ideas", value: "\(ideas.count)")
                    }
                    let needsReview = ideas.filter(\.needsReview).count
                    if needsReview > 0 {
                        Label("\(needsReview) need review", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showFolderPicker,
                          allowedContentTypes: [.folder]) { result in
                pickFolder(result)
            }
            .alert("Folder Error",
                   isPresented: Binding(get: { folderError != nil },
                                        set: { if !$0 { folderError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(folderError ?? "")
            }
            .tripImportUI(importer)
        }
    }

    // MARK: Home

    private var homeSection: some View {
        Section {
            if homeIsSet {
                LabeledContent("Home", value: homeName)
            }
            TextField("City or address", text: $homeQuery)
                .textContentType(.fullStreetAddress)
                .submitLabel(.search)
                .onSubmit(locateHome)
            Button {
                locateHome()
            } label: {
                HStack {
                    Text(homeIsSet ? "Change Home" : "Set Home")
                    if isLocating {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(homeQuery.trimmingCharacters(in: .whitespaces).isEmpty || isLocating)

            if homeIsSet {
                Button("Clear Home", role: .destructive) {
                    homeIsSet = false
                    homeName = ""
                }
            }
        } header: {
            Text("Home")
        } footer: {
            if locateFailed {
                Text("Couldn't find that place. Try a city and state, like \"San Diego, CA\".")
                    .foregroundStyle(.red)
            } else {
                Text("Trips within your drive limit of home are marked Driveable. Without a home, each trip's own Driveable value is used.")
            }
        }
    }

    private func locateHome() {
        let query = homeQuery
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isLocating = true
        locateFailed = false
        Task {
            if let place = await PlaceLookup.locate(query) {
                homeName = place.displayName
                homeLatitude = place.coordinate.latitude
                homeLongitude = place.coordinate.longitude
                homeIsSet = true
                homeQuery = ""
            } else {
                locateFailed = true
            }
            isLocating = false
        }
    }

    // MARK: Drive limit

    private var driveLimitSection: some View {
        Section {
            VStack(alignment: .leading) {
                Text("\(Int(maxDriveMiles)) miles")
                    .monospacedDigit()
                Slider(value: $maxDriveMiles, in: HomeSettings.driveMilesRange, step: 50) {
                    Text("Drive limit")
                } minimumValueLabel: {
                    Text("\(Int(HomeSettings.driveMilesRange.lowerBound))")
                } maximumValueLabel: {
                    Text("\(Int(HomeSettings.driveMilesRange.upperBound))")
                }
            }
        } header: {
            Text("Drive Limit")
        } footer: {
            Text("Measured in a straight line, so actual driving distance will be longer.")
        }
        .disabled(!homeIsSet)
    }

    // MARK: Household

    private var householdSection: some View {
        Section {
            Picker("Usually Traveling", selection: $defaultParty) {
                ForEach(TravelParty.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Toggle("Young Kids", isOn: Binding(
                get: { youngestBirth != 0 },
                set: { on in
                    youngestBirth = on
                        ? (Calendar.current.date(byAdding: .year, value: -2, to: .now) ?? .now).timeIntervalSince1970
                        : 0
                }))
            if youngestBirth != 0 {
                DatePicker("Youngest Born",
                           selection: Binding(
                               get: { Date(timeIntervalSince1970: youngestBirth) },
                               set: { youngestBirth = $0.timeIntervalSince1970 }),
                           in: ...Date.now,
                           displayedComponents: .date)
            }
        } header: {
            Text("Household")
        } footer: {
            Text("The Finder starts with this group. With a birth date, trips that need older kids are set aside under \u{201C}Fits once the kids are older\u{201D} instead of being recommended.")
        }
    }

    // MARK: Trip planner

    private var plannerSection: some View {
        let engine = PlannerEngine(rawValue: engineRaw) ?? .onDevice
        return Section {
            Picker("Plan With", selection: $engineRaw) {
                ForEach(PlannerEngine.allCases) { engine in
                    Text(engine.title).tag(engine.rawValue)
                }
            }

            if engine == .claude {
                if hasAPIKey {
                    LabeledContent("Anthropic API Key") {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    Button("Remove API Key", role: .destructive) {
                        KeychainStore.set(nil, for: ClaudeTripPlanner.keychainAccount)
                        hasAPIKey = false
                    }
                } else {
                    SecureField("Anthropic API key", text: $apiKeyDraft)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Save API Key") {
                        let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        hasAPIKey = KeychainStore.set(key, for: ClaudeTripPlanner.keychainAccount)
                        apiKeyDraft = ""
                    }
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            Text("Trip Planner")
        } footer: {
            if engine == .claude && !hasAPIKey {
                Text(engine.detail + " Create a key at console.anthropic.com. It's stored in this iPhone's Keychain.")
            } else {
                Text(engine.detail)
            }
        }
    }

    // MARK: Folder

    private var folderSection: some View {
        Section {
            // `folderBookmark` is read so this re-renders when it changes.
            let folderName = folderBookmark == nil ? nil : TripFolder.folderName
            LabeledContent("Folder", value: folderName ?? "None")
            Button(folderName == nil ? "Choose Folder…" : "Change Folder…") {
                showFolderPicker = true
            }
            if folderName != nil {
                Toggle("Import New Files Automatically", isOn: $autoImport)
                Button("Check for New Files") {
                    Task { await importer.checkFolder(context: context) }
                }
                .disabled(importer.isImporting)
                Button("Re-import Everything") {
                    TripFolder.forgetSeen()
                    Task { await importer.checkFolder(context: context) }
                }
                .disabled(importer.isImporting)
                Button("Stop Watching Folder", role: .destructive) {
                    TripFolder.clear()
                    folderBookmark = nil
                }
            }
        } header: {
            Text("Trip Folder")
        } footer: {
            Text("Reads CSV, TSV, and Excel (.xlsx) spreadsheets, PDFs, and photos. Export Numbers files to CSV or Excel first. Spreadsheets need a header row with at least a Name column.")
        }
    }

    private func pickFolder(_ result: Result<URL, any Error>) {
        do {
            try TripFolder.setFolder(try result.get())
            folderBookmark = UserDefaults.standard.data(forKey: TripFolder.bookmarkKey)
            Task { await importer.checkFolder(context: context) }
        } catch {
            folderError = error.localizedDescription
        }
    }
}

#Preview {
    SettingsView()
        .environment(TripImportCoordinator())
        .environment(AppRouter.shared)
        .modelContainer(for: [TripIdea.self, PlannedTrip.self], inMemory: true)
}
