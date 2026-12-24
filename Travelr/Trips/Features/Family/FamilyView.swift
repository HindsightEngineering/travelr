import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Travelers and household lists (spec §5.3). Travel IDs, lounges, credits and comfort arrive in later phases.
struct FamilyView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: [SortDescriptor(\Traveler.sortOrder), SortDescriptor(\Traveler.createdAt)]) private var travelers: [Traveler]
    @Query(sort: [SortDescriptor(\PackingTemplate.sortOrder), SortDescriptor(\PackingTemplate.name)]) private var templates: [PackingTemplate]
    @AppStorage(DeviceSettingsKey.meTravelerID) private var meStorage = ""
    @State private var travelerToDelete: Traveler?

    var body: some View {
        NavigationStack {
            List {
                Section("Travelers") {
                    ForEach(travelers) { traveler in
                        NavigationLink {
                            TravelerEditor(traveler: traveler)
                        } label: {
                            TravelerRow(traveler: traveler, isMe: traveler.id.uuidString == meStorage)
                        }
                    }
                    .onDelete { offsets in
                        travelerToDelete = offsets.first.map { travelers[$0] }
                    }
                    .onMove { offsets, destination in
                        var ordered = travelers
                        ordered.move(fromOffsets: offsets, toOffset: destination)
                        for (index, traveler) in ordered.enumerated() { traveler.sortOrder = index }
                        app.repository.trySave()
                    }
                    Button("Add Traveler", systemImage: "person.badge.plus") {
                        let traveler = Traveler(name: "", color: TravelerColor.allCases[travelers.count % TravelerColor.allCases.count])
                        traveler.sortOrder = travelers.count
                        app.context.insert(traveler)
                        app.repository.trySave()
                    }
                }

                Section {
                    NavigationLink {
                        TravelIDsView()
                    } label: {
                        Label("Travel IDs & renewals", systemImage: "person.badge.key")
                    }
                } footer: {
                    Text("Global Entry, frequent flyer and passport details. Never shared on trips.")
                }

                Section("Packing templates") {
                    ForEach(templates) { template in
                        NavigationLink {
                            TemplateEditor(template: template)
                        } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(template.name)
                                    Text("\(template.items.count) items")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: template.symbolName)
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { templates[$0] }.forEach(app.context.delete)
                        app.repository.trySave()
                    }
                    Button("New Template", systemImage: "plus") {
                        let template = PackingTemplate(name: String(localized: "New template"))
                        template.sortOrder = templates.count
                        app.context.insert(template)
                        app.repository.trySave()
                    }
                }
            }
            .navigationTitle("Family")
            .confirmationDialog(
                "Remove \(travelerToDelete?.name ?? "")?",
                isPresented: Binding(get: { travelerToDelete != nil }, set: { if !$0 { travelerToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Remove from Family", role: .destructive) {
                    guard let traveler = travelerToDelete else { return }
                    travelerToDelete = nil
                    if meStorage == traveler.id.uuidString { meStorage = "" }
                    app.repository.deleteTraveler(traveler)
                    app.repository.trySave()
                }
            } message: {
                Text("This also deletes their passport, Global Entry and loyalty details, and takes them off every trip.")
            }
            .toolbar {
                #if os(iOS)
                EditButton()
                #endif
            }
            .overlay {
                if travelers.isEmpty, templates.isEmpty {
                    ContentUnavailableView("Add your family", systemImage: "person.2", description: Text("Travelers make it easy to assign who's doing what."))
                }
            }
        }
    }
}

private struct TravelerRow: View {
    let traveler: Traveler
    let isMe: Bool

    var body: some View {
        HStack {
            TravelerBadge(traveler: traveler, size: 32)
            VStack(alignment: .leading) {
                HStack {
                    Text(traveler.name.isEmpty ? String(localized: "New traveler") : traveler.name)
                    if isMe {
                        StatusBadge(text: String(localized: "Me"), symbol: "person.crop.circle", tint: .accentColor)
                    }
                }
                if let age = traveler.info.age(on: .today()) {
                    Text(traveler.info.isChild(on: .today()) ? String(localized: "Age \(age)") : String(localized: "Adult"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct TravelerEditor: View {
    @Bindable var traveler: Traveler

    @Environment(AppModel.self) private var app
    @AppStorage(DeviceSettingsKey.meTravelerID) private var meStorage = ""

    private var isChild: Bool { traveler.info.isChild(on: .today()) }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $traveler.name)
                    .textContentType(.name)
                Picker("Color", selection: Binding(get: { traveler.color }, set: { traveler.color = $0 })) {
                    ForEach(TravelerColor.allCases, id: \.self) { color in
                        Label(color.rawValue.capitalized, systemImage: "circle.fill")
                            .foregroundStyle(color.color)
                            .tag(color)
                    }
                }
                Toggle("This is me (on this device)", isOn: Binding(
                    get: { meStorage == traveler.id.uuidString },
                    set: { meStorage = $0 ? traveler.id.uuidString : "" }
                ))
            }

            Section {
                Toggle("Birthday", isOn: Binding(
                    get: { traveler.birthDate != nil },
                    set: { traveler.birthday = $0 ? LocalDate(year: 2020, month: 1, day: 1) : nil }
                ))
                if let birthday = traveler.birthday {
                    DatePicker("Born", selection: Binding(
                        get: { birthday.floatingDate },
                        set: { traveler.birthday = LocalDate(floating: $0) }
                    ), in: ...Date.now, displayedComponents: .date)
                    .environment(\.timeZone, .gmt)
                    Toggle("Year is known", isOn: $traveler.birthYearKnown)
                }
            } footer: {
                Text("Used for kids' ages on trip dates and lap-infant cut-offs. Adults can skip it.")
            }

            Section("Preferences") {
                TextField("Home airport", text: Binding(get: { traveler.defaultHomeAirport }, set: { traveler.defaultHomeAirport = $0.uppercased() }))
                TextField("Seat preference", text: $traveler.seatPreference)
                TextField("Meal preference", text: $traveler.mealPreference)
                TextField("Notes", text: $traveler.notes, axis: .vertical)
            }

            if isChild || traveler.birthDate == nil {
                kidSection
            }
        }
        .formStyle(.grouped)
        .navigationTitle(traveler.name.isEmpty ? String(localized: "Traveler") : traveler.name)
        .onDisappear { app.repository.trySave() }
    }

    private var kidSection: some View {
        Section {
            ForEach(traveler.napWindows.indices, id: \.self) { index in
                HStack {
                    clock("Nap starts", minutes: $traveler.napWindows.element(index, \.startMinutes, default: 0))
                    clock("ends", minutes: $traveler.napWindows.element(index, \.endMinutes, default: 0))
                }
            }
            .onDelete { traveler.napWindows.remove(atOffsets: $0) }
            Button("Add Nap Window", systemImage: "moon.zzz") {
                traveler.napWindows.append(TimeWindow(start: (12, 30), end: (14, 30)))
            }
            OptionalClockPicker(title: "Bedtime", minutes: $traveler.bedtimeMinutes, defaultMinutes: 19 * 60 + 30)
            Toggle("Naps in the car", isOn: $traveler.isCarNapper)
            ForEach(ChildNeed.allCases, id: \.self) { need in
                Toggle(need.label, isOn: Binding(
                    get: { traveler.needs.contains(need) },
                    set: { isOn in
                        var needs = traveler.needs
                        if isOn { needs.insert(need) } else { needs.remove(need) }
                        traveler.needs = needs
                    }
                ))
            }
            if traveler.needs.contains(.carSeat) {
                TextField("Car seat type", text: $traveler.carSeatType)
            }
            Stepper("Drive break every \(traveler.driveBreakEveryMinutes) min", value: $traveler.driveBreakEveryMinutes, in: 30...240, step: 15)
        } header: {
            Text("Kids")
        } footer: {
            Text("Naps and bedtime show as shaded blocks in the plan; drives during a car-napper's nap get a positive hint.")
        }
    }

    private func clock(_ title: LocalizedStringKey, minutes: Binding<Int>) -> some View {
        DatePicker(title, selection: Binding(
            get: { WallClock.date(fromMinutes: minutes.wrappedValue) },
            set: { minutes.wrappedValue = WallClock.minutes(from: $0) }
        ), displayedComponents: .hourAndMinute)
        .environment(\.timeZone, .gmt)
    }
}

struct TemplateEditor: View {
    @Bindable var template: PackingTemplate
    @Environment(AppModel.self) private var app
    @State private var newItem = ""

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $template.name)
                if template.builtInID != nil {
                    Text("Built-in template. Your edits are kept; trips copy it, they don't link to it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Items") {
                ForEach(template.items.indices, id: \.self) { index in
                    let quantity = $template.items.element(index, \.quantity, default: 1)
                    VStack(alignment: .leading) {
                        TextField("Item", text: $template.items.element(index, \.name, default: ""))
                        HStack {
                            TextField("Category", text: $template.items.element(index, \.category, default: ""))
                                .font(.caption)
                            Stepper("×\(quantity.wrappedValue)", value: quantity, in: 1...99)
                                .fixedSize()
                            Picker("Scale", selection: $template.items.element(index, \.scale, default: .fixed)) {
                                Text("Fixed").tag(PackingScale.fixed)
                                Text("Per day").tag(PackingScale.perDay)
                                Text("Per night").tag(PackingScale.perNight)
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                }
                .onDelete { template.items.remove(atOffsets: $0) }
                HStack {
                    TextField("Add item", text: $newItem)
                        .onSubmit(add)
                    Button("Add", systemImage: "plus.circle.fill", action: add)
                        .labelStyle(.iconOnly)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(template.name)
        .onDisappear { app.repository.trySave() }
    }

    private func add() {
        let name = newItem.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        template.items.append(TemplateItem(name: name))
        newItem = ""
    }
}

#Preview {
    FamilyView().previewEnvironment()
}
