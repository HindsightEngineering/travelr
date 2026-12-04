import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(TripImportCoordinator.self) private var importer
    @Environment(AppModel.self) private var app

    // Finder
    @AppStorage(HomeSettings.maxDriveMilesKey) private var maxDriveMiles = HomeSettings.defaultMaxDriveMiles
    @AppStorage(FinderSettings.partyKey) private var defaultParty = TravelParty.family.rawValue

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
                // Home, travelers' device settings, reminders, calendars,
                // Face ID, iCloud sync and sharing — the trip planner's
                // sections, which read the trip store.
                TripPlannerSettingsSections()
                    .modelContainer(app.container)
                finderSection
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

    // MARK: Finder

    private var finderSection: some View {
        Section {
            Picker("Usually Traveling", selection: $defaultParty) {
                ForEach(TravelParty.allCases) { Text($0.title).tag($0.rawValue) }
            }
            VStack(alignment: .leading) {
                Text("Drive limit: \(Int(maxDriveMiles)) miles")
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
            Text("Trip Finder")
        } footer: {
            Text("The Finder starts with this group. Trips within the drive limit of Home (above) are marked Driveable — measured in a straight line, so the real drive is longer. Kids' ages come from the Family tab: trips that need older kids are set aside until they fit.")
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
        .modelContainer(for: TripIdea.self, inMemory: true)
        .environment(SampleData.previewApp)
}
