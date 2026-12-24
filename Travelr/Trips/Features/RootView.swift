import SwiftData
import SwiftUI
import WeShouldGoDomain

#if os(iOS)
private struct UpNextAccessory: ViewModifier {
    let upNext: (trip: Trip, entry: TimelineEntry)?
    let onOpen: (Trip) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: upNext != nil) { label }
        } else if upNext != nil {
            content.tabViewBottomAccessory { label }
        } else {
            content
        }
    }

    @ViewBuilder
    private var label: some View {
        if let upNext {
            Button {
                onOpen(upNext.trip)
            } label: {
                HStack {
                    Image(systemName: upNext.entry.kind.symbol)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Up next").font(.caption2).foregroundStyle(.secondary)
                        Text(upNext.entry.title).font(.subheadline).lineLimit(1)
                    }
                    Spacer()
                    if let start = upNext.entry.start {
                        Text(Fmt.time(start, in: upNext.entry.timeZone)).font(.subheadline.monospacedDigit())
                    }
                }
                .padding(.horizontal)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Up next: \(upNext.entry.title)"))
        }
    }
}
#endif

/// What the We Should Go root view added around its tabs, applied to
/// Travelr's root instead: "Up next" while a trip is in progress, foreground
/// refresh (widgets, reminders, Live Activity), the undo toast for deleted
/// trips, the in-context reminder permission prompt, and first-run
/// onboarding (household and travelers).
struct TripPlannerChrome: ViewModifier {
    @Environment(AppModel.self) private var app
    @AppStorage(DeviceSettingsKey.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var upNext: (trip: Trip, entry: TimelineEntry)?

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .tabBarMinimizeBehavior(.onScrollDown)
            // "Up next" while a trip is in progress, like the Music mini-player (spec §8.2).
            .modifier(UpNextAccessory(upNext: upNext) { trip in
                app.openTrip(trip.id)
            })
            #endif
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    app.didBecomeActive()
                    upNext = app.upNext()
                } else if phase == .background {
                    // The undo toast is gone with the app; don't let a deleted trip come back.
                    app.commitPendingDeletion()
                }
            }
            .task {
                upNext = app.upNext()
            }
            .overlay(alignment: .bottom) {
                if let pending = app.pendingDeletion {
                    UndoToast(message: pending.message, onUndo: app.undoDeletion)
                        .padding(.bottom, 60)
                }
            }
            .animation(.default, value: app.pendingDeletion)
            // Notification permission is asked in context, once there's a reminder to deliver (spec §8.5).
            .alert("Turn on trip reminders?", isPresented: Binding(
                get: { app.reminders.needsPermissionPrompt && hasCompletedOnboarding },
                set: { if !$0 { app.reminders.needsPermissionPrompt = false } }
            )) {
                Button("Allow") { Task { await app.reminders.requestPermission() } }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("We'll remind you when flight check-in opens, before free cancellation ends, and about anything you set up. Nothing else.")
            }
            .sheet(isPresented: Binding(get: { !hasCompletedOnboarding }, set: { if !$0 { hasCompletedOnboarding = true } })) {
                OnboardingView()
                    .interactiveDismissDisabled()
                    .modelContainer(app.container)
            }
    }
}
