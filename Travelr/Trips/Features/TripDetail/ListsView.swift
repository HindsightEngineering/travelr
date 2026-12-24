import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Packing, notes and "to do by person" (spec §5.2 Lists, §6.22).
struct ListsView: View {
    let trip: Trip
    let travelers: [Traveler]
    let model: TripDetailModel

    @Environment(AppModel.self) private var app
    @Environment(\.isTripReadOnly) private var isReadOnly
    @Query(sort: [SortDescriptor(\PackingTemplate.sortOrder), SortDescriptor(\PackingTemplate.name)]) private var templates: [PackingTemplate]
    @State private var editingNote: Note?
    @State private var isAddingReminder = false

    var body: some View {
        List {
            TripHeaderSection(trip: trip, travelers: travelers)

            CollapsibleSection(id: "\(trip.id)-packing", title: "Packing", symbol: "checklist") {
                ForEach(trip.packingLists.sorted { $0.createdAt < $1.createdAt }) { list in
                    NavigationLink {
                        PackingListView(list: list, travelers: travelers, isReadOnly: isReadOnly)
                    } label: {
                        HStack {
                            if let owner = travelers.first(where: { $0.id == list.travelerID }) {
                                TravelerBadge(traveler: owner)
                            } else {
                                Image(systemName: "person.3").frame(width: 24)
                            }
                            Text(list.name)
                            Spacer()
                            Text("\(list.packedCount)/\(list.items.count)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        if !isReadOnly {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                app.context.delete(list)
                                app.repository.trySave()
                            }
                        }
                    }
                }
                if !isReadOnly {
                    Menu("Start from Template", systemImage: "square.on.square") {
                        ForEach(templates) { template in
                            Menu(template.name) {
                                Button("Family list") { addList(template, for: nil) }
                                ForEach(travelers) { traveler in
                                    Button("For \(traveler.name)") { addList(template, for: traveler) }
                                }
                            }
                        }
                    }
                    Button("New Empty List", systemImage: "plus") {
                        let list = PackingList(name: String(localized: "Packing"))
                        app.context.insert(list)
                        list.trip = trip
                        app.repository.trySave()
                    }
                }
            }

            CollapsibleSection(id: "\(trip.id)-todo", title: "To do by person", symbol: "person.crop.circle.badge.checkmark") {
                let groups = responsibilities()
                if groups.isEmpty {
                    Text("Set “responsible” on a booking, drive or packing item to see it here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.traveler.id) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            TravelerBadge(traveler: group.traveler)
                            Text(group.traveler.name).font(.headline)
                        }
                        ForEach(group.items, id: \.self) { item in
                            Text("• \(item)").font(.subheadline)
                        }
                    }
                }
            }

            CollapsibleSection(id: "\(trip.id)-reminders", title: "Reminders", symbol: "bell") {
                let upcoming = trip.reminders.filter { !$0.isDone }.sorted { $0.fireAt < $1.fireAt }
                if upcoming.isEmpty {
                    Text("Check-in and cancellation reminders appear here automatically.")
                        .foregroundStyle(.secondary)
                }
                ForEach(upcoming) { reminder in
                    ReminderRow(reminder: reminder)
                        .swipeActions(edge: .leading) {
                            if !isReadOnly {
                                Button("Done", systemImage: "checkmark") {
                                    reminder.isDone = true
                                    app.repository.trySave()
                                }
                                .tint(.green)
                            }
                        }
                        .swipeActions {
                            if !reminder.isAutomatic, !isReadOnly {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    app.context.delete(reminder)
                                    app.repository.trySave()
                                }
                            }
                        }
                }
                if !isReadOnly {
                    Button("Add Reminder", systemImage: "bell.badge.plus") { isAddingReminder = true }
                }
            }

            CollapsibleSection(id: "\(trip.id)-notes", title: "Notes", symbol: "note.text") {
                ForEach(trip.notes.sorted { $0.createdAt > $1.createdAt }) { note in
                    Button {
                        editingNote = note
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LocalizedStringKey(note.body.isEmpty ? "Empty note" : note.body))
                                .lineLimit(4)
                            Text(note.modifiedAt, style: .date)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if !isReadOnly {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                app.context.delete(note)
                                app.repository.trySave()
                            }
                        }
                    }
                }
                if !isReadOnly {
                    Button("Add Note", systemImage: "square.and.pencil") {
                        let note = Note(body: "")
                        app.context.insert(note)
                        note.trip = trip
                        editingNote = note
                    }
                }
            }
        }
        .sheet(item: $editingNote, onDismiss: {
            // A note opened and left blank isn't worth keeping.
            if !isReadOnly {
                for note in trip.notes where note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { app.context.delete(note) }
                app.repository.trySave()
            }
        }) { note in
            NoteEditor(note: note).disabled(isReadOnly)
        }
        .sheet(isPresented: $isAddingReminder) {
            CustomReminderSheet(trip: trip, travelers: travelers)
        }
    }

    private func addList(_ template: PackingTemplate, for traveler: Traveler?) {
        let name = traveler.map { "\(template.name) · \($0.name)" } ?? template.name
        app.repository.addPackingList(to: trip, from: template, travelerID: traveler?.id, name: name)
        app.repository.trySave()
    }

    private func responsibilities() -> [(traveler: Traveler, items: [String])] {
        travelers.compactMap { traveler in
            var items: [String] = []
            for leg in trip.orderedTransports where leg.responsibleID == traveler.id {
                items.append(leg.kind == .drive ? String(localized: "Drive: \(leg.displayTitle)") : String(localized: "Book: \(leg.displayTitle)"))
            }
            for stay in trip.lodgings where stay.responsibleID == traveler.id {
                items.append(String(localized: "Book: \(stay.name)"))
            }
            for item in trip.itineraryItems where item.responsibleID == traveler.id {
                items.append(item.title)
            }
            for packing in trip.packingLists.flatMap(\.items) where packing.responsibleID == traveler.id && !packing.isPacked {
                items.append(String(localized: "Bring: \(packing.name)"))
            }
            return items.isEmpty ? nil : (traveler, items)
        }
    }
}

struct PackingListView: View {
    @Bindable var list: PackingList
    let travelers: [Traveler]
    var isReadOnly = false

    @Environment(AppModel.self) private var app
    @State private var newItemName = ""
    @State private var checkCount = 0

    var body: some View {
        let grouped = Dictionary(grouping: list.sortedItems) { $0.category.isEmpty ? String(localized: "Other") : $0.category }
        List {
            Section {
                TextField("List name", text: $list.name)
                Picker("For", selection: $list.travelerID) {
                    Text("Whole family").tag(UUID?.none)
                    ForEach(travelers) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
            ForEach(grouped.keys.sorted(), id: \.self) { category in
                Section(category) {
                    ForEach(grouped[category] ?? []) { item in
                        PackingItemRow(item: item, travelers: travelers) {
                            item.isPacked.toggle()
                            checkCount += 1
                            app.repository.trySave()
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                app.context.delete(item)
                                app.repository.trySave()
                            }
                        }
                    }
                }
            }
            Section {
                HStack {
                    TextField("Add item", text: $newItemName)
                        .onSubmit(addItem)
                    Button("Add", systemImage: "plus.circle.fill", action: addItem)
                        .labelStyle(.iconOnly)
                        .disabled(newItemName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .disabled(isReadOnly)
        .navigationTitle(list.name)
        .sensoryFeedback(.selection, trigger: checkCount)
        .onDisappear { app.repository.trySave() }
    }

    private func addItem() {
        let name = newItemName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let item = PackingItem(name: name)
        item.sortOrder = (list.items.map(\.sortOrder).max() ?? 0) + 1
        app.context.insert(item)
        item.list = list
        newItemName = ""
        app.repository.trySave()
    }
}

private struct PackingItemRow: View {
    @Bindable var item: PackingItem
    let travelers: [Traveler]
    let onToggle: () -> Void

    var body: some View {
        HStack {
            Button(action: onToggle) {
                Image(systemName: item.isPacked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isPacked ? Color.green : .secondary)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isPacked ? "Packed" : "Not packed")
            TextField("Item", text: $item.name)
                .strikethrough(item.isPacked)
                .foregroundStyle(item.isPacked ? .secondary : .primary)
            if item.quantity > 1 {
                Text("×\(item.quantity)").monospacedDigit().foregroundStyle(.secondary)
            }
            Menu {
                Stepper("Quantity: \(item.quantity)", value: $item.quantity, in: 1...999)
                Picker("Who brings it", selection: $item.responsibleID) {
                    Text("Anyone").tag(UUID?.none)
                    ForEach(travelers) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }
}

struct ReminderRow: View {
    let reminder: Reminder

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: reminder.isTimeSensitive ? "bell.badge" : "bell")
                .foregroundStyle(reminder.isTimeSensitive ? Color.orange : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(reminder.message)
                Text(reminder.fireAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CustomReminderSheet: View {
    let trip: Trip
    let travelers: [Traveler]

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var fireAt = Date.now.addingTimeInterval(24 * 3600)
    @State private var assigneeIDs: [UUID] = []

    var body: some View {
        NavigationStack {
            Form {
                TextField("Remind me to…", text: $message, axis: .vertical)
                DatePicker("When", selection: $fireAt, in: Date.now...)
                AssigneePicker(selection: $assigneeIDs, travelers: travelers, title: "For")
            }
            .formStyle(.grouped)
            .navigationTitle("New Reminder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let reminder = Reminder(kind: .custom, fireAt: fireAt, message: message)
                        reminder.assigneeIDs = assigneeIDs
                        app.context.insert(reminder)
                        reminder.trip = trip
                        app.repository.trySave()
                        dismiss()
                    }
                    .disabled(message.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct NoteEditor: View {
    @Bindable var note: Note
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TextEditor(text: $note.body)
                .padding()
                .navigationTitle("Note")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
