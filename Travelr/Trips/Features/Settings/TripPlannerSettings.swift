import EventKit
import SwiftData
import SwiftUI
import WeShouldGoDomain

// The trip planner's settings sections. Travelr's SettingsView shows them
// (We Should Go had its own Settings screen; it's merged into one now).

struct HomeSection: View {
    @Bindable var settings: HouseholdSettings

    var body: some View {
        Section {
            HStack {
                TextField("Home address", text: Binding(get: { settings.homeAddress }, set: { newValue in
                    guard newValue != settings.homeAddress else { return }
                    settings.homeAddress = newValue
                    // The old pin belongs to the old address; it's looked up again on save.
                    settings.homeLatitude = nil
                    settings.homeLongitude = nil
                }), axis: .vertical)
                    .textContentType(.fullStreetAddress)
                PlaceSearchButton(title: "Find", initialQuery: settings.homeAddress) { result in
                    settings.homeAddress = result.address.isEmpty ? result.name : result.address
                    settings.homeLatitude = result.latitude
                    settings.homeLongitude = result.longitude
                }
                .labelStyle(.iconOnly)
            }
            AirportCodesField(title: "Home airports (e.g. SAN, LAX)", codes: $settings.homeAirports)
        } header: {
            Text("Home")
        } footer: {
            Text("The first drive leg of a trip starts here.")
        }
    }
}

/// Per-kind switches for automatic reminders (spec §6.2: "user can disable per type"). Device-local.
struct ReminderSettingsSection: View {
    @Environment(AppModel.self) private var app
    /// Saved as an array. (`@AppStorage` with the same key wrote a string over it, which undid every switch.)
    @State private var disabled: Set<String> = []

    private static let kinds: [(ReminderKind, LocalizedStringKey)] = [
        (.checkIn, "Flight check-in opens"),
        (.cancellationDeadline, "Free cancellation ending"),
        (.bookingChecklist, "Booking checklist before flights"),
        (.trustedTravelerRenewal, "Global Entry & trusted traveler renewals"),
        (.passportRenewal, "Passport expiry"),
        (.loyaltyExpiry, "Loyalty status & companion pass expiry"),
    ]

    var body: some View {
        Section {
            ForEach(Self.kinds, id: \.0) { kind, title in
                Toggle(title, isOn: Binding(
                    get: { !disabled.contains(kind.rawValue) },
                    set: { isOn in
                        if isOn { disabled.remove(kind.rawValue) } else { disabled.insert(kind.rawValue) }
                        UserDefaults.standard.set(disabled.sorted(), forKey: ReminderCoordinator.disabledKindsKey)
                        app.reminders.scheduleReplan()
                    }
                ))
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text("For notifications on this device. Reminder text never includes ID numbers.")
        }
        .onAppear { disabled = Set(UserDefaults.standard.stringArray(forKey: ReminderCoordinator.disabledKindsKey) ?? []) }
    }
}

/// Which of my calendars to overlay on trips (device-local, spec §6.23).
struct CalendarOverlaySettings: View {
    @Environment(AppModel.self) private var app
    @State private var chosen: Set<String> = []

    var body: some View {
        Section {
            if app.calendarOverlay.hasAccess {
                ForEach(app.calendarOverlay.calendars, id: \.calendarIdentifier) { calendar in
                    Toggle(isOn: Binding(
                        get: { chosen.isEmpty || chosen.contains(calendar.calendarIdentifier) },
                        set: { isOn in
                            if chosen.isEmpty { chosen = Set(app.calendarOverlay.calendars.map(\.calendarIdentifier)) }
                            if isOn { chosen.insert(calendar.calendarIdentifier) } else { chosen.remove(calendar.calendarIdentifier) }
                            // An empty set means "all", so remember that none were wanted.
                            if chosen.isEmpty { chosen = [CalendarOverlay.noCalendars] }
                            app.calendarOverlay.setChosen(chosen)
                        }
                    )) {
                        Label(calendar.title, systemImage: "circle.fill")
                            .foregroundStyle(Color(cgColor: calendar.cgColor))
                    }
                }
            } else {
                Button("Allow Calendar Access…") { Task { await app.calendarOverlay.requestAccess() } }
            }
        } header: {
            Text("My calendars on trips")
        } footer: {
            Text("Shown as muted blocks in a trip's calendar view, on this device only. Never stored, shared or included in PDFs.")
        }
        .onAppear { chosen = app.calendarOverlay.chosenCalendarIDs }
    }
}

struct EmergencySection: View {
    @Bindable var settings: HouseholdSettings

    var body: some View {
        Section("Emergency contact") {
            TextField("Name", text: $settings.emergencyContactName)
                .textContentType(.name)
            TextField("Phone", text: $settings.emergencyContactPhone)
                .textContentType(.telephoneNumber)
        }
    }
}

/// The trip planner's settings, shown inside Travelr's Settings. Needs the
/// trip store: present with `.modelContainer(app.container)`.
struct TripPlannerSettingsSections: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Traveler.sortOrder)]) private var travelers: [Traveler]
    @Query(sort: [SortDescriptor(\HouseholdSettings.createdAt)]) private var settingsRecords: [HouseholdSettings]
    @AppStorage(DeviceSettingsKey.meTravelerID) private var meStorage = ""
    @AppStorage(DeviceSettingsKey.hasCompletedOnboarding) private var hasCompletedOnboarding = true
    @AppStorage(Biometrics.requireKey) private var requiresFaceID = true

    var body: some View {
        Group {
            if let settings = settingsRecords.first {
                HomeSection(settings: settings)
                EmergencySection(settings: settings)
            }

            Section {
                Picker("This is me", selection: $meStorage) {
                    Text("Not set").tag("")
                    ForEach(travelers) { Text($0.name).tag($0.id.uuidString) }
                }
            } header: {
                Text("This device")
            } footer: {
                Text("Used for the “Me” filter and reminders meant for you. Stays on this device.")
            }

            ReminderSettingsSection()

            CalendarOverlaySettings()

            Section {
                Toggle("Require Face ID for Travel IDs", isOn: Binding(
                    get: { requiresFaceID },
                    set: { isOn in
                        if isOn {
                            requiresFaceID = true
                        } else {
                            // Turning the lock off takes the same check as opening it.
                            Task {
                                if await Biometrics.authenticate(reason: String(localized: "Turn off Face ID for Travel IDs")) {
                                    requiresFaceID = false
                                }
                            }
                        }
                    }
                ))
            } header: {
                Text("Privacy")
            } footer: {
                Text("Numbers stay masked until you reveal or copy them. Copies clear after 60 seconds.")
            }

            SyncSettingsSection()

            #if DEBUG
            Section("Developer") {
                Button("Show onboarding again") {
                    hasCompletedOnboarding = false
                    dismiss()
                }
            }
            #endif

            Section("About") {
                AppLogo(size: 56)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                Link("Privacy Policy", destination: AppLinks.privacyPolicy)
                Link("Support", destination: AppLinks.support)
                Text("Weather data provided by Apple Weather.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if settingsRecords.isEmpty {
                _ = app.repository.householdSettings()
                app.repository.trySave()
            }
        }
        .onDisappear {
            app.repository.trySave()
            app.locateHomeIfNeeded()
        }
    }
}
