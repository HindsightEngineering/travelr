import SwiftData
import SwiftUI
import WeShouldGoDomain
import WeShouldGoReference

/// Travel IDs & renewals (spec §5.4). Numbers are masked; Face ID reveals or copies them.
struct TravelIDsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: [SortDescriptor(\Traveler.sortOrder), SortDescriptor(\Traveler.createdAt)]) private var travelers: [Traveler]
    @Query private var programs: [TrustedTravelerProgram]
    @Query private var loyalty: [LoyaltyAccount]
    @Query private var passports: [PassportInfo]
    @Query private var redress: [RedressNumber]
    @State private var editing: TravelIDEditTarget?

    private var today: LocalDate { .today() }

    var body: some View {
        List {
            RenewalsSummary(programs: programs, passports: passports, travelers: travelers, rules: TravelIDRules.shared)

            ForEach(travelers) { traveler in
                Section {
                    ForEach(programs.filter { $0.travelerID == traveler.id }) { program in
                        ProgramRow(program: program, rule: TravelIDRules.shared.rule(for: program.program))
                            .contentShape(Rectangle())
                            .onTapGesture { editing = .program(program) }
                    }
                    ForEach(loyalty.filter { $0.travelerID == traveler.id }) { account in
                        LoyaltyRow(account: account)
                            .contentShape(Rectangle())
                            .onTapGesture { editing = .loyalty(account) }
                    }
                    ForEach(passports.filter { $0.travelerID == traveler.id }) { passport in
                        PassportRow(passport: passport)
                            .contentShape(Rectangle())
                            .onTapGesture { editing = .passport(passport) }
                    }
                    ForEach(redress.filter { $0.travelerID == traveler.id }) { number in
                        LabeledContent("Redress number") { SensitiveValue(value: number.number, label: "redress number") }
                            .contentShape(Rectangle())
                            .onTapGesture { editing = .redress(number) }
                    }
                    addMenu(for: traveler)
                } header: {
                    HStack {
                        TravelerBadge(traveler: traveler)
                        Text(traveler.name)
                    }
                }
            }
        }
        .navigationTitle("Travel IDs")
        .overlay {
            if travelers.isEmpty {
                ContentUnavailableView("Add travelers first", systemImage: "person.badge.key", description: Text("Travel IDs belong to the people in your family."))
            }
        }
        // App switcher snapshot is blurred while IDs are on screen (spec §8.6).
        .blur(radius: scenePhase == .active ? 0 : 20)
        .sheet(item: $editing, onDismiss: {
            app.repository.trySave()
            app.reminders.scheduleReplan()
        }) { target in
            NavigationStack {
                TravelIDEditor(target: target, travelerName: travelers.first { $0.id == target.travelerID }?.name ?? "")
            }
        }
    }

    private func addMenu(for traveler: Traveler) -> some View {
        Menu("Add", systemImage: "plus") {
            ForEach(TrustedTravelerKind.allCases, id: \.self) { kind in
                Button(kind.label) {
                    let program = TrustedTravelerProgram(travelerID: traveler.id, program: kind)
                    app.context.insert(program)
                    editing = .program(program)
                }
            }
            Divider()
            Button("Loyalty account", systemImage: "airplane.circle") {
                let account = LoyaltyAccount(travelerID: traveler.id)
                app.context.insert(account)
                editing = .loyalty(account)
            }
            Button("Passport", systemImage: "globe") {
                let passport = PassportInfo(travelerID: traveler.id)
                app.context.insert(passport)
                editing = .passport(passport)
            }
            Button("Redress number", systemImage: "number") {
                let number = RedressNumber(travelerID: traveler.id)
                app.context.insert(number)
                editing = .redress(number)
            }
        }
    }
}

/// Trusted traveler rules from the Reference Pack.
@MainActor
enum TravelIDRules {
    static let loaded = try? ReferencePack.trustedTravelerRules()
    static var shared: TrustedTravelerRuleSet { loaded?.rules ?? TrustedTravelerRuleSet(lastVerified: "", programs: []) }
    static var header: ReferenceHeader? { loaded?.header }
}

enum TravelIDEditTarget: Identifiable {
    case program(TrustedTravelerProgram)
    case loyalty(LoyaltyAccount)
    case passport(PassportInfo)
    case redress(RedressNumber)

    var id: UUID {
        switch self {
        case .program(let model): model.id
        case .loyalty(let model): model.id
        case .passport(let model): model.id
        case .redress(let model): model.id
        }
    }

    var travelerID: UUID {
        switch self {
        case .program(let model): model.travelerID
        case .loyalty(let model): model.travelerID
        case .passport(let model): model.travelerID
        case .redress(let model): model.travelerID
        }
    }
}

/// Everything expiring in the next 18 months, soonest first.
private struct RenewalsSummary: View {
    let programs: [TrustedTravelerProgram]
    let passports: [PassportInfo]
    let travelers: [Traveler]
    let rules: TrustedTravelerRuleSet

    var body: some View {
        let today = LocalDate.today()
        let horizon = today.adding(days: 548)
        let names = Dictionary(travelers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let items: [(id: UUID, title: String, expiry: LocalDate, status: String)] =
            programs.compactMap { program in
                guard let expiry = program.expiry, expiry <= horizon, let rule = rules.rule(for: program.program) else { return nil }
                let status = TrustedTravelerEngine.effectiveStatus(TrustedTravelerInfo(program, travelerName: ""), rule: rule, today: today)
                return (program.id, "\(names[program.travelerID] ?? "") · \(program.program.label)", expiry, status.label)
            } + passports.compactMap { passport in
                guard let expiry = passport.expiry, expiry <= horizon else { return nil }
                return (passport.id, "\(names[passport.travelerID] ?? "") · \(String(localized: "Passport"))", expiry, "")
            }

        Section {
            if items.isEmpty {
                Text("Nothing expires in the next 18 months.").foregroundStyle(.secondary)
            }
            ForEach(items.sorted { $0.expiry < $1.expiry }, id: \.id) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.title)
                        if !item.status.isEmpty {
                            Text(item.status).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    ExpiryBadge(expiry: item.expiry)
                }
            }
        } header: {
            Text("Renewals")
        } footer: {
            if let header = TravelIDRules.header {
                Text("Rules last verified \(header.lastVerified)\(header.needsVerification() ? " — verify" : ""). Source: ttp.dhs.gov")
            }
        }
    }
}

struct ExpiryBadge: View {
    let expiry: LocalDate

    var body: some View {
        let level = ExpiryLevel(expiry: expiry, today: .today())
        let isPast = expiry < .today()
        StatusBadge(
            text: isPast ? String(localized: "Expired \(Fmt.shortDate(expiry))") : String(localized: "Expires \(Fmt.shortDate(expiry))"),
            symbol: level == .ok ? "checkmark.circle" : "exclamationmark.circle",
            tint: level == .ok ? .green : level == .soon ? .orange : .red
        )
    }
}

/// Masked value; reveal or copy after Face ID. Copies expire after 60 seconds and stay on this device.
struct SensitiveValue: View {
    let value: String
    let label: String

    @State private var isRevealed = false
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(value.isEmpty ? String(localized: "Not set") : (isRevealed ? value : SensitiveText.masked(value)))
                .monospaced()
                .foregroundStyle(value.isEmpty ? .secondary : .primary)
                .privacySensitive()
            if !value.isEmpty {
                Button(isRevealed ? "Hide" : "Reveal", systemImage: isRevealed ? "eye.slash" : "eye") {
                    Task {
                        if isRevealed {
                            isRevealed = false
                        } else if await Biometrics.authenticate(reason: String(localized: "Show the \(label)")) {
                            isRevealed = true
                        }
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    Task {
                        if await Biometrics.authenticate(reason: String(localized: "Copy the \(label)")) {
                            Clipboard.copy(value, expiresIn: 60)
                            copied = true
                        }
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .sensoryFeedback(.success, trigger: copied)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ProgramRow: View {
    let program: TrustedTravelerProgram
    let rule: TrustedTravelerRule?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(program.program.label, systemImage: "person.badge.key")
                    .font(.headline)
                Spacer()
                if let expiry = program.expiry { ExpiryBadge(expiry: expiry) }
            }
            LabeledContent("Known Traveler Number") {
                SensitiveValue(value: program.memberNumber, label: "Known Traveler Number")
            }
            if let rule, program.expiry != nil {
                RenewalTimeline(program: program, rule: rule)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Window opens → nudges → final warning → expiry (→ grace), with the current status (spec §5.4).
private struct RenewalTimeline: View {
    let program: TrustedTravelerProgram
    let rule: TrustedTravelerRule

    var body: some View {
        let info = TrustedTravelerInfo(program, travelerName: "")
        let today = LocalDate.today()
        let status = TrustedTravelerEngine.effectiveStatus(info, rule: rule, today: today)
        VStack(alignment: .leading, spacing: 4) {
            Text("Status: \(status.label)").font(.subheadline)
            if let expiry = info.expiresOn {
                Text("Renewal window opens \(Fmt.shortDate(TrustedTravelerEngine.windowOpens(expiry: expiry, rule: rule)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let grace = TrustedTravelerEngine.graceUntil(info, rule: rule) {
                Text("Grace period — benefits valid until \(Fmt.shortDate(grace))")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if [.active, .renewalWindowOpen, .expired].contains(status), let url = URL(string: rule.renewURL) {
                Link(destination: url) {
                    Label("Start renewal", systemImage: "arrow.up.right.square")
                }
                .font(.subheadline)
            }
        }
    }
}

private struct LoyaltyRow: View {
    let account: LoyaltyAccount

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(account.programName.isEmpty ? account.provider : "\(account.provider) · \(account.programName)", systemImage: "star.circle")
                    .font(.headline)
                Spacer()
                if !account.statusTier.isEmpty {
                    Text(account.statusTier).font(.caption).foregroundStyle(.secondary)
                }
            }
            LabeledContent("Member number") {
                SensitiveValue(value: account.memberNumber, label: "\(account.provider) number")
            }
            if let balance = account.pointsBalance {
                Text("\(balance.formatted()) points\(account.balanceUpdatedAt.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let url = URL(string: account.websiteURL), !account.websiteURL.isEmpty {
                Link("Sign in (use Passwords)", destination: url).font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct PassportRow: View {
    let passport: PassportInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Passport · \(passport.issuingCountry)", systemImage: "globe")
                    .font(.headline)
                Spacer()
                if let expiry = passport.expiry { ExpiryBadge(expiry: expiry) }
            }
            if !passport.number.isEmpty {
                LabeledContent("Number") { SensitiveValue(value: passport.number, label: "passport number") }
            }
        }
        .padding(.vertical, 4)
    }
}

extension TrustedTravelerKind {
    var label: String {
        switch self {
        case .globalEntry: String(localized: "Global Entry")
        case .tsaPreCheck: String(localized: "TSA PreCheck")
        case .nexus: String(localized: "NEXUS")
        case .sentri: String(localized: "SENTRI")
        case .clear: String(localized: "CLEAR")
        case .other: String(localized: "Other program")
        }
    }
}

extension RenewalStatus {
    var label: String {
        switch self {
        case .active: String(localized: "Active")
        case .renewalWindowOpen: String(localized: "Renewal window open")
        case .renewalSubmitted: String(localized: "Renewal submitted")
        case .conditionallyApproved: String(localized: "Conditionally approved")
        case .interviewScheduled: String(localized: "Interview scheduled")
        case .approved: String(localized: "Approved")
        case .expired: String(localized: "Expired")
        }
    }
}
