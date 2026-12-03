import Foundation
import Testing
@testable import WeShouldGoDomain

@Suite("Global Entry renewals")
struct TrustedTravelerTests {
    let rule = TrustedTravelerRule(
        id: "globalEntry", name: "Global Entry", termYears: 5, expiresOnBirthday: true, renewalWindowMonths: 12,
        gracePeriodMonths: 24, nudgeMonthsBefore: [9, 6, 3, 1], finalWarningDaysBefore: 14, renewURL: "https://ttp.dhs.gov"
    )
    let zone = TimeZone(identifier: "America/Los_Angeles")!
    let today = LocalDate(year: 2027, month: 1, day: 15)
    var now: Date { today.date(atMinutes: 12 * 60, in: zone) }

    @Test("Expiry 11 months out: window open, remaining nudges and final warning scheduled")
    func windowOpen() {
        let expiry = LocalDate(year: 2027, month: 12, day: 15)
        let info = TrustedTravelerInfo(travelerName: "Kyle", expiresOn: expiry)
        #expect(TrustedTravelerEngine.effectiveStatus(info, rule: rule, today: today) == .renewalWindowOpen)

        let reminders = TrustedTravelerEngine.reminders(info, rule: rule, now: now, timeZone: zone)
        let keys = Set(reminders.map { String($0.ruleKey.split(separator: ":").last ?? "") })
        // Window opened in Dec 2026 (past), so only the 9/6/3/1-month nudges and the final remain.
        #expect(keys == ["nudge9", "nudge6", "nudge3", "nudge1", "final"])
        let final = reminders.first { $0.ruleKey.hasSuffix("final") }
        #expect(final?.isTimeSensitive == true)
        #expect(final?.fireAt == LocalDate(year: 2027, month: 12, day: 1).date(atMinutes: 9 * 60, in: zone))
        #expect(reminders.allSatisfy { !$0.message.contains(where: \.isNumber) || $0.message.contains("months") || $0.message.contains("2027") })
    }

    @Test("Before the window: active, with the window-opens reminder")
    func beforeWindow() {
        let info = TrustedTravelerInfo(travelerName: "Sam", expiresOn: LocalDate(year: 2029, month: 6, day: 1))
        #expect(TrustedTravelerEngine.effectiveStatus(info, rule: rule, today: today) == .active)
        let reminders = TrustedTravelerEngine.reminders(info, rule: rule, now: now, timeZone: zone)
        #expect(reminders.contains { $0.ruleKey.hasSuffix(":window") && $0.fireAt == LocalDate(year: 2028, month: 6, day: 1).date(atMinutes: 540, in: zone) })
    }

    @Test("Marking renewal submitted cancels the nudges; grace period covers trips")
    func submitted() {
        let expiry = LocalDate(year: 2027, month: 3, day: 1)
        let info = TrustedTravelerInfo(
            travelerName: "Kyle", expiresOn: expiry, status: .renewalSubmitted, submittedOn: LocalDate(year: 2027, month: 1, day: 2)
        )
        #expect(TrustedTravelerEngine.graceUntil(info, rule: rule) == LocalDate(year: 2029, month: 3, day: 1))
        let trip = (tripID: UUID(), title: "Kyoto", start: LocalDate(year: 2027, month: 11, day: 1))
        let reminders = TrustedTravelerEngine.reminders(info, rule: rule, now: now, timeZone: zone, internationalTripStarts: [trip])
        #expect(!reminders.contains { $0.ruleKey.contains("nudge") || $0.ruleKey.hasSuffix("final") })
        #expect(reminders.map { $0.ruleKey.contains("proof") } == [true])
    }

    @Test("Submitted after expiry gets no grace period")
    func lateSubmission() {
        let info = TrustedTravelerInfo(
            travelerName: "Kyle", expiresOn: LocalDate(year: 2026, month: 12, day: 1), status: .renewalSubmitted,
            submittedOn: LocalDate(year: 2027, month: 1, day: 2)
        )
        #expect(TrustedTravelerEngine.graceUntil(info, rule: rule) == nil)
    }

    @Test("Interview reminders 1 week and 1 day before, with location")
    func interview() {
        let interview = LocalDate(year: 2027, month: 2, day: 20).date(atMinutes: 10 * 60, in: zone)
        let info = TrustedTravelerInfo(
            travelerName: "Kyle", expiresOn: LocalDate(year: 2027, month: 6, day: 1), status: .interviewScheduled,
            submittedOn: today, interviewAt: interview, interviewLocation: "SAN Terminal 2"
        )
        let reminders = TrustedTravelerEngine.reminders(info, rule: rule, now: now, timeZone: zone)
        #expect(reminders.map(\.fireAt).sorted() == [interview.addingTimeInterval(-7 * 86400), interview.addingTimeInterval(-86400)])
        #expect(reminders.allSatisfy { $0.message.contains("SAN Terminal 2") })
    }

    @Test("Expiry badge levels and masking")
    func badgesAndMasking() {
        #expect(ExpiryLevel(expiry: today.adding(days: 400), today: today) == .ok)
        #expect(ExpiryLevel(expiry: today.adding(days: 200), today: today) == .soon)
        #expect(ExpiryLevel(expiry: today.adding(days: 30), today: today) == .urgent)
        #expect(ExpiryLevel(expiry: today.adding(days: -1), today: today) == .urgent)
        #expect(SensitiveText.masked("987654821") == "•••••4821")
    }

    @Test("Passport expiring within 6 months of an international trip warns")
    func passportSixMonthRule() {
        let trip = (tripID: UUID(), title: "Kyoto", start: LocalDate(year: 2027, month: 10, day: 1), end: LocalDate(year: 2027, month: 10, day: 10))
        let reminders = DocumentReminderRules.passport(
            id: UUID(), travelerID: UUID(), travelerName: "June", expiresOn: LocalDate(year: 2028, month: 2, day: 1),
            now: now, internationalTrips: [trip], timeZone: zone
        )
        #expect(reminders.contains { $0.ruleKey.contains(":trip:") })
        #expect(reminders.contains { $0.ruleKey.hasSuffix(":renew") })
    }
}
