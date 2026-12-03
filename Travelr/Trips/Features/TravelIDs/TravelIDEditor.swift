import SwiftData
import SwiftUI
import WeShouldGoDomain

struct TravelIDEditor: View {
    let target: TravelIDEditTarget
    let travelerName: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch target {
            case .program(let model): ProgramEditor(program: model, travelerName: travelerName)
            case .loyalty(let model): LoyaltyEditor(account: model)
            case .passport(let model): PassportEditor(passport: model, travelerName: travelerName)
            case .redress(let model):
                Form {
                    SecureNumberField(title: "Redress number", text: Binding(get: { model.number }, set: { model.number = $0 }))
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .destructiveAction) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    switch target {
                    case .program(let model): app.context.delete(model)
                    case .loyalty(let model): app.context.delete(model)
                    case .passport(let model): app.context.delete(model)
                    case .redress(let model): app.context.delete(model)
                    }
                    dismiss()
                }
            }
        }
    }
}

/// Numbers are typed hidden; nothing autocorrects or suggests them.
private struct SecureNumberField: View {
    let title: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        SecureField(title, text: $text)
            .autocorrectionDisabled()
            .textContentType(.oneTimeCode)
            .monospaced()
    }
}

private struct FloatingDatePicker: View {
    let title: LocalizedStringKey
    @Binding var date: Date?

    var body: some View {
        if let current = date {
            DatePicker(title, selection: Binding(get: { current }, set: { date = $0 }), displayedComponents: .date)
                .environment(\.timeZone, .gmt)
        } else {
            Button {
                date = LocalDate.today().floatingDate
            } label: {
                LabeledContent(title) { Text("Add").foregroundStyle(.tint) }
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ProgramEditor: View {
    @Bindable var program: TrustedTravelerProgram
    let travelerName: String

    var body: some View {
        Form {
            Section {
                Picker("Program", selection: Binding(get: { program.program }, set: { program.program = $0 })) {
                    ForEach(TrustedTravelerKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                SecureNumberField(title: "Known Traveler Number (PASSID)", text: $program.memberNumber)
            }
            Section("Dates") {
                FloatingDatePicker(title: "Issued", date: $program.issuedOn)
                FloatingDatePicker(title: "Expires", date: $program.expiresOn)
                if program.program == .globalEntry {
                    Text("Global Entry expires on the member's birthday, 5 years after approval.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Renewal") {
                Picker("Status", selection: Binding(get: { program.renewalStatus }, set: { program.renewalStatus = $0 })) {
                    ForEach(RenewalStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if program.renewalStatus != .active {
                    FloatingDatePicker(title: "Submitted", date: $program.renewalSubmittedOn)
                }
                if program.renewalStatus == .interviewScheduled {
                    ZonedDatePicker(title: "Interview", date: $program.interviewAt, timeZoneID: $program.interviewTimeZoneID)
                    TextField("Interview location", text: $program.interviewLocation)
                }
                if program.renewalStatus == .approved {
                    Text("Enter the new expiry date above, then set the status back to Active.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                TextField("Notes", text: $program.notes, axis: .vertical)
            }
        }
        .navigationTitle("\(travelerName) · \(program.program.label)")
    }
}

private struct LoyaltyEditor: View {
    @Bindable var account: LoyaltyAccount

    var body: some View {
        Form {
            Section {
                Picker("Kind", selection: Binding(get: { account.kind }, set: { account.kind = $0 })) {
                    Text("Airline").tag(LoyaltyKind.airline)
                    Text("Hotel").tag(LoyaltyKind.hotel)
                    Text("Car rental").tag(LoyaltyKind.carRental)
                    Text("Other").tag(LoyaltyKind.other)
                }
                TextField("Provider (e.g. Alaska)", text: $account.provider)
                TextField("Program (e.g. Mileage Plan)", text: $account.programName)
                if account.kind == .airline {
                    TextField("Airline code (e.g. AS)", text: Binding(get: { account.iataCode }, set: { account.iataCode = $0.uppercased() }))
                        .autocorrectionDisabled()
                }
                SecureNumberField(title: "Member number", text: $account.memberNumber)
            }
            Section("Status") {
                TextField("Status tier", text: $account.statusTier)
                OptionalDate(title: "Status expires", date: $account.statusExpiresOn)
                OptionalDate(title: "Companion pass expires", date: $account.companionPassExpiresOn)
                TextField("Points balance", value: $account.pointsBalance, format: .number)
                    .onChange(of: account.pointsBalance) { account.balanceUpdatedAt = .now }
            }
            Section {
                TextField("Website", text: $account.websiteURL)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
            } footer: {
                Text("We Should Go never stores passwords. Use the Passwords app to sign in.")
            }
        }
        .navigationTitle(account.provider.isEmpty ? String(localized: "Loyalty account") : account.provider)
    }
}

private struct OptionalDate: View {
    let title: LocalizedStringKey
    @Binding var date: Date?

    var body: some View {
        FloatingDatePicker(title: title, date: $date)
    }
}

private struct PassportEditor: View {
    @Bindable var passport: PassportInfo
    let travelerName: String

    @Environment(AppModel.self) private var app
    @Query private var programs: [TrustedTravelerProgram]

    var body: some View {
        Form {
            Section {
                TextField("Issuing country", text: $passport.issuingCountry)
                SecureNumberField(title: "Passport number (optional)", text: $passport.number)
                FloatingDatePicker(title: "Issued", date: $passport.issuedOn)
                FloatingDatePicker(title: "Expires", date: $passport.expiresOn)
            }
        }
        .navigationTitle("\(travelerName) · Passport")
        .onChange(of: passport.expiresOn) { old, new in
            // A renewed passport must be updated in the Trusted Traveler account (spec §6.11 step 7).
            guard old != nil, new != old, programs.contains(where: { $0.travelerID == passport.travelerID }) else { return }
            let reminder = Reminder(
                kind: .trustedTravelerRenewal, fireAt: .now.addingTimeInterval(24 * 3600),
                message: String(localized: "Update \(travelerName)'s passport in the Trusted Traveler account.")
            )
            reminder.travelerID = passport.travelerID
            app.context.insert(reminder)
        }
    }
}
