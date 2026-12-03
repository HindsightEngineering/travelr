import CloudKit
import SwiftData
import SwiftUI
import WeShouldGoDomain
import WeShouldGoSync

extension EnvironmentValues {
    /// True for participants with view-only access: no edit affordances (spec §4 Sharing UX).
    @Entry var isTripReadOnly = false
}

/// "Share Trip" for owners; explains what participants can't see first (spec §8.6).
struct ShareTripButton: View {
    let trip: Trip

    @Environment(AppModel.self) private var app
    @State private var isExplaining = false
    @State private var errorMessage: String?

    var body: some View {
        if let sync = app.cloudSync, !app.isSharedWithMe(trip) {
            Button("Share Trip", systemImage: "person.crop.circle.badge.plus") { isExplaining = true }
                .alert("Share “\(trip.title)”", isPresented: $isExplaining) {
                    Button("Continue") { Task { await share(sync) } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("People you invite see this trip's plan, bookings, lists and documents. They never see Travel IDs, passport or loyalty numbers, or comfort notes.")
                }
                .alert("Couldn't share", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorMessage ?? "")
                }
        }
    }

    private func share(_ sync: CloudSyncService) async {
        do {
            let share = try await sync.share(zoneName: SyncZone.trip(trip.id).zoneName, title: trip.title)
            SharePresenter.present(share, container: sync.container) {
                Task { await sync.refreshShare(zoneName: SyncZone.trip(trip.id).zoneName) }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Participant initials for the header and list rows.
struct ParticipantInitials: View {
    let names: [String]

    var body: some View {
        if !names.isEmpty {
            HStack(spacing: -6) {
                ForEach(names.prefix(4), id: \.self) { name in
                    Text(initials(name))
                        .font(.caption2.weight(.semibold))
                        .frame(width: 22, height: 22)
                        .background(Color.secondary.opacity(0.25), in: Circle())
                        .overlay(Circle().stroke(.background, lineWidth: 1.5))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Shared with \(names.formatted(.list(type: .and)))"))
        }
    }

    private func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

/// First open of a shared trip: map this iCloud account to a traveler (participantTravelerMap, spec §6.22).
struct WhichTravelerSheet: View {
    @Bindable var trip: Trip
    let travelers: [Traveler]
    let userRecordName: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(travelers) { traveler in
                        Button {
                            trip.participantTravelerMap[userRecordName] = traveler.id
                            app.repository.trySave()
                            dismiss()
                        } label: {
                            HStack {
                                TravelerBadge(traveler: traveler)
                                Text(traveler.name)
                            }
                        }
                    }
                } footer: {
                    Text("“Me” filters and your reminders use this. You can change it later in the trip's menu.")
                }
            }
            .navigationTitle("Which traveler are you?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}
