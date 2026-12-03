import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Per traveler: KTN added, frequent flyer added, seats (spec §6.11). One tap (after Face ID)
/// copies the right number: the traveler's KTN, or the loyalty account matching the airline.
struct BookingChecklistSection: View {
    @Bindable var leg: Transport
    let travelers: [Traveler]

    @Query private var programs: [TrustedTravelerProgram]
    @Query private var loyalty: [LoyaltyAccount]

    /// "AS 819" → "AS".
    private var airlineCode: String {
        String(leg.flightNumber.uppercased().prefix(while: \.isLetter).prefix(3))
    }

    var body: some View {
        Section {
            ForEach(travelers) { traveler in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TravelerBadge(traveler: traveler)
                        Text(traveler.name).font(.subheadline.weight(.medium))
                    }
                    HStack {
                        tick("Known Traveler Number added", traveler.id, .ktn)
                        if let ktn = programs.first(where: { $0.travelerID == traveler.id && !$0.memberNumber.isEmpty })?.memberNumber {
                            copyButton(ktn, label: "Known Traveler Number")
                        }
                    }
                    HStack {
                        tick("Frequent flyer number added", traveler.id, .frequentFlyer)
                        if let account = loyalty.first(where: { $0.travelerID == traveler.id && !$0.iataCode.isEmpty && $0.iataCode == airlineCode && !$0.memberNumber.isEmpty }) {
                            copyButton(account.memberNumber, label: "\(account.provider) number")
                        }
                    }
                    tick("Seat assigned", traveler.id, .seat)
                }
            }
        } header: {
            let open = BookingChecklist.openCount(leg, travelerIDs: travelers.map(\.id))
            HStack {
                Text("Booking checklist")
                if open > 0 {
                    StatusBadge(text: String(localized: "\(open) open"), symbol: "exclamationmark.triangle", tint: .orange)
                }
            }
        }
    }

    private func tick(_ title: LocalizedStringKey, _ travelerID: UUID, _ item: BookingChecklist.Item) -> some View {
        let key = BookingChecklist.key(travelerID, item)
        return Toggle(title, isOn: Binding(
            get: { leg.bookingChecklist[key] == true },
            set: { leg.bookingChecklist[key] = $0 }
        ))
        .font(.subheadline)
    }

    private func copyButton(_ value: String, label: String) -> some View {
        Button("Copy", systemImage: "doc.on.doc") {
            Task {
                if await Biometrics.authenticate(reason: String(localized: "Copy the \(label)")) {
                    Clipboard.copy(value, expiresIn: 60)
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Copy \(label)"))
    }
}
