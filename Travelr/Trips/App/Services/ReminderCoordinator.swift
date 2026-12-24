import Foundation
import SwiftData
import UserNotifications
import WeShouldGoDomain

/// Re-plans reminder records after saves (local and sync) and on launch, then schedules the
/// soonest ~50 local notifications for this device's "me" (spec §3 ReminderScheduler).
@MainActor
@Observable
final class ReminderCoordinator: RepositoryObserver {
    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var isReplanning = false
    /// Set when there's something to schedule but we haven't asked for permission yet.
    var needsPermissionPrompt = false

    static let disabledKindsKey = "device.disabledReminderKinds"

    init(app: AppModel) {
        self.app = app
    }

    func repositoryDidSave(_ summary: SaveSummary) {
        // Our own reconcile save also lands here; ignore it.
        guard !isReplanning else { return }
        scheduleReplan()
    }

    func scheduleReplan() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.replan()
        }
    }

    var preferences: ReminderPreferences {
        let raw = UserDefaults.standard.stringArray(forKey: Self.disabledKindsKey) ?? []
        return ReminderPreferences(disabledKinds: Set(raw.compactMap(ReminderKind.init(rawValue:))))
    }

    func replan() async {
        // Two devices may each have set up the household before their first sync.
        var changed = app.repository.mergeDuplicateHouseholdRecords()
        let trips = (try? app.context.fetch(FetchDescriptor<Trip>())) ?? []
        for trip in trips where !app.isPendingDeletion(trip.id) && !app.isReadOnly(trip) {
            // Every kind gets a record; which ones notify is this device's choice (see `schedule`).
            let planned = TripReminderRules.plan(for: trip)
            if app.repository.reconcileAutomaticReminders(planned, scope: trip.reminders, trip: trip) {
                changed = true
            }
        }
        changed = HouseholdReminderPlanner.reconcile(app: app) || changed
        if changed {
            // Only our own save is ignored. Edits made while notifications are being scheduled
            // below must still trigger another plan.
            isReplanning = true
            app.repository.trySave()
            isReplanning = false
        }
        await schedule()
    }

    /// Replaces this app's pending notifications with the soonest ones for "me".
    func schedule() async {
        let center = UNUserNotificationCenter.current()
        let reminders = (try? app.context.fetch(FetchDescriptor<Reminder>())) ?? []
        let me = UUID(storage: UserDefaults.standard.string(forKey: DeviceSettingsKey.meTravelerID) ?? "")
        let chosen = ReminderSelection.toSchedule(
            reminders.map { ReminderSnapshot(id: $0.id, fireAt: $0.fireAt, isDone: $0.isDone, assigneeIDs: $0.assigneeIDs, kind: $0.kind) },
            now: .now, me: me, disabledKinds: preferences.disabledKinds
        )

        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            // Ask in context, with a pre-prompt (spec §8.5), only once there's something to schedule.
            needsPermissionPrompt = !chosen.isEmpty
            return
        case .denied:
            return
        default:
            break
        }

        center.removeAllPendingNotificationRequests()
        let byID = Dictionary(reminders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for snapshot in chosen {
            guard let reminder = byID[snapshot.id] else { continue }
            let content = UNMutableNotificationContent()
            content.title = reminder.trip?.title ?? String(localized: "Travelr")
            content.body = reminder.message
            content.sound = .default
            // Only check-in windows, ticket sales and the final Global Entry warning interrupt.
            content.interruptionLevel = reminder.isTimeSensitive ? .timeSensitive : .passive
            if let tripID = reminder.trip?.id {
                content.threadIdentifier = tripID.uuidString
                content.userInfo = ["tripID": tripID.uuidString]
            }
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: reminder.id.uuidString, content: content, trigger: trigger))
        }
    }

    func requestPermission() async {
        needsPermissionPrompt = false
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await schedule()
    }
}

/// Household-level reminders: trusted traveler renewals, passports, loyalty (spec §6.2, §6.11).
/// Stored without a trip (household / travel-ids scope). Text never includes ID numbers.
@MainActor
enum HouseholdReminderPlanner {
    static let prefixes = ["ttp:", "passport:", "loyalty:"]

    static func plan(app: AppModel, now: Date = .now) -> [PlannedReminder] {
        let context = app.context
        let names = Dictionary(app.travelers().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let trips = ((try? context.fetch(FetchDescriptor<Trip>())) ?? [])
            .filter { $0.status != .cancelled && TravelStatsCalculator.isInternational($0, airports: ReferenceData.airports) }
        var planned: [PlannedReminder] = []

        for program in (try? context.fetch(FetchDescriptor<TrustedTravelerProgram>())) ?? [] {
            guard let rule = TravelIDRules.shared.rule(for: program.program) else { continue }
            let starts = trips.filter { $0.travelerIDs.contains(program.travelerID) }
                .compactMap { trip in trip.start.map { (tripID: trip.id, title: trip.title, start: $0) } }
            planned += TrustedTravelerEngine.reminders(
                TrustedTravelerInfo(program, travelerName: names[program.travelerID] ?? ""),
                rule: rule, now: now, internationalTripStarts: starts
            )
        }
        for passport in (try? context.fetch(FetchDescriptor<PassportInfo>())) ?? [] {
            let international = trips.filter { $0.travelerIDs.contains(passport.travelerID) }
                .compactMap { trip -> (tripID: UUID, title: String, start: LocalDate, end: LocalDate)? in
                    guard let start = trip.start else { return nil }
                    return (trip.id, trip.title, start, trip.end ?? start)
                }
            planned += DocumentReminderRules.passport(
                id: passport.id, travelerID: passport.travelerID, travelerName: names[passport.travelerID] ?? "",
                expiresOn: passport.expiry, now: now, internationalTrips: international
            )
        }
        for account in (try? context.fetch(FetchDescriptor<LoyaltyAccount>())) ?? [] {
            planned += DocumentReminderRules.loyalty(
                id: account.id, travelerID: account.travelerID, travelerName: names[account.travelerID] ?? "",
                provider: account.provider, statusExpires: account.statusExpiresOn.map(LocalDate.init(floating:)),
                companionExpires: account.companionPassExpiresOn.map(LocalDate.init(floating:)), now: now
            )
        }
        return planned
    }

    static func reconcile(app: AppModel) -> Bool {
        let all = (try? app.context.fetch(FetchDescriptor<Reminder>())) ?? []
        let scope = all.filter { reminder in
            reminder.isAutomatic && prefixes.contains { reminder.ruleKey?.hasPrefix($0) == true }
        }
        return app.repository.reconcileAutomaticReminders(plan(app: app), scope: scope, trip: nil)
    }
}
