import SwiftUI
import WeShouldGoDomain
import WeShouldGoSync

/// iCloud sync status, Sync now, and sharing the household / Travel IDs zones (spec §4, §5.5).
struct SyncSettingsSection: View {
    @Environment(AppModel.self) private var app
    @State private var isSyncing = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            if let sync = app.cloudSync {
                LabeledContent("Status", value: statusText(sync.status))
                if let last = sync.status.lastSync {
                    LabeledContent("Last sync", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                Button(isSyncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                    Task {
                        isSyncing = true
                        await sync.syncNow()
                        isSyncing = false
                    }
                }
                .disabled(isSyncing)
                shareButton(sync, zone: .household, title: "Share Family & Templates…",
                            shareTitle: String(localized: "Our family on We Should Go"))
                shareButton(sync, zone: .travelIDs, title: "Share Travel IDs with a Partner…",
                            shareTitle: String(localized: "Travel IDs"))
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
            } else {
                LabeledContent("Status", value: String(localized: "On this device only"))
            }
        } header: {
            Text("iCloud sync")
        } footer: {
            Text("Trips sync through your private iCloud. Share a trip from its ⋯ menu. Travel IDs are shared separately, and only if you choose — never with trip participants.")
        }
    }

    private func shareButton(_ sync: CloudSyncService, zone: SyncZone, title: LocalizedStringKey, shareTitle: String) -> some View {
        Button(title, systemImage: "person.crop.circle.badge.plus") {
            Task {
                do {
                    let share = try await sync.share(zoneName: zone.zoneName, title: shareTitle)
                    SharePresenter.present(share, container: sync.container) {
                        Task { await sync.refreshShare(zoneName: zone.zoneName) }
                    }
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func statusText(_ status: SyncStatus) -> String {
        switch status.state {
        case .localOnly: String(localized: "On this device only")
        case .idle: String(localized: "Up to date")
        case .syncing: String(localized: "Syncing…")
        case .error(let message): message
        }
    }
}
