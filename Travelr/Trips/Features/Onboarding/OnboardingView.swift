import SwiftData
import SwiftUI
import WeShouldGoDomain

/// At most 3 steps: home, travelers, optional sample trip (spec §8.5). No permission prompts here.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DeviceSettingsKey.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @AppStorage(DeviceSettingsKey.meTravelerID) private var meStorage = ""

    @State private var step = 0
    @State private var homeAddress = ""
    @State private var homeLatitude: Double?
    @State private var homeLongitude: Double?
    @State private var homeAirports: [String] = []
    /// People already here: this app was set up before, or iCloud brought them in.
    @State private var existing: [Traveler] = []
    @State private var people: [Person] = [Person(name: "", isMe: true)]
    @State private var addSampleTrip = false

    struct Person: Identifiable {
        var id = UUID()
        var name: String
        var isChild = false
        var birthday = LocalDate(year: 2023, month: 1, day: 1)
        var isMe = false
    }

    var body: some View {
        NavigationStack {
            Form {
                if step == 0 {
                    Section {
                        AppLogo(size: 88)
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                    }
                }
                switch step {
                case 0: homeStep
                case 1: travelersStep
                default: sampleStep
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Welcome to Travelr")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step > 0 {
                        Button("Back") { step -= 1 }
                    } else {
                        Button("Skip") { finish(saving: false) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(step < 2 ? "Next" : "Start") {
                        if step < 2 { step += 1 } else { finish(saving: true) }
                    }
                }
            }
            .onAppear(perform: load)
        }
    }

    /// Starts from what's already known, so finishing never erases it.
    private func load() {
        let settings = app.repository.householdSettings()
        homeAddress = settings.homeAddress
        homeLatitude = settings.homeLatitude
        homeLongitude = settings.homeLongitude
        homeAirports = settings.homeAirports
        existing = app.travelers().filter { !$0.name.isEmpty }
        if !existing.isEmpty { people = [] }
    }

    private var homeStep: some View {
        Section {
            HStack {
                TextField("Home address or city", text: Binding(get: { homeAddress }, set: { newValue in
                    guard newValue != homeAddress else { return }
                    homeAddress = newValue
                    homeLatitude = nil
                    homeLongitude = nil
                }))
                    .textContentType(.fullStreetAddress)
                PlaceSearchButton(title: "Find", initialQuery: homeAddress) { result in
                    homeAddress = result.address.isEmpty ? result.name : result.address
                    homeLatitude = result.latitude
                    homeLongitude = result.longitude
                }
                .labelStyle(.iconOnly)
            }
            AirportCodesField(title: "Home airport (e.g. SAN)", codes: $homeAirports)
        } header: {
            Text("Step 1 of 3 · Home base")
        } footer: {
            Text("Drive times start from home; flights default to your airport. You can change this any time in Settings.")
        }
    }

    private var travelersStep: some View {
        Section {
            if !existing.isEmpty {
                Text("Already here: \(existing.map(\.name).formatted(.list(type: .and)))")
                Picker("This is me", selection: $meStorage) {
                    Text("Not set").tag("")
                    ForEach(existing) { Text($0.name).tag($0.id.uuidString) }
                }
            }
            ForEach($people) { $person in
                VStack(alignment: .leading) {
                    TextField("Name", text: $person.name)
                        .textContentType(.givenName)
                    Toggle("Child", isOn: $person.isChild)
                    if person.isChild {
                        DatePicker("Birthday", selection: Binding(
                            get: { person.birthday.floatingDate },
                            set: { person.birthday = LocalDate(floating: $0) }
                        ), in: ...Date.now, displayedComponents: .date)
                        .environment(\.timeZone, .gmt)
                    }
                    if person.isMe {
                        Text("This is you").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { people.remove(atOffsets: $0) }
            Button("Add Person", systemImage: "person.badge.plus") {
                people.append(Person(name: ""))
            }
        } header: {
            Text("Step 2 of 3 · Who travels")
        } footer: {
            Text("Kids' birthdays let the plan show ages on trip dates and nap blocks.")
        }
    }

    private var sampleStep: some View {
        Section {
            Toggle("Add sample trips to explore", isOn: $addSampleTrip)
        } header: {
            Text("Step 3 of 3 · Try it out")
        } footer: {
            Text("Adds a Maui flight trip, a Big Bear drive and a Kyoto idea. Delete them whenever you like.")
        }
    }

    private func finish(saving: Bool) {
        if saving {
            let settings = app.repository.householdSettings()
            settings.homeAddress = homeAddress
            settings.homeLatitude = homeLatitude
            settings.homeLongitude = homeLongitude
            settings.homeAirports = homeAirports
            settings.modifiedAt = .now
            settings.hasCompletedOnboarding = true

            let existing = app.travelers().count
            for (index, person) in people.enumerated() where !person.name.trimmingCharacters(in: .whitespaces).isEmpty {
                let traveler = Traveler(
                    name: person.name, color: TravelerColor.allCases[(existing + index) % TravelerColor.allCases.count],
                    birthDate: person.isChild ? person.birthday : nil
                )
                traveler.sortOrder = existing + index
                if !person.isChild { traveler.defaultHomeAirport = settings.homeAirports.first ?? "" }
                if person.isChild { traveler.napWindows = [TimeWindow(start: (12, 30), end: (14, 30))] }
                app.context.insert(traveler)
                if person.isMe { meStorage = traveler.id.uuidString }
            }
            app.repository.trySave()
            app.locateHomeIfNeeded()
            if addSampleTrip { SampleData.insert(into: app) }
        }
        hasCompletedOnboarding = true
        dismiss()
    }
}
