import SwiftUI
import WeShouldGoDomain

/// Initials in a small colored circle (traveler colors are only ever dots/initials, spec §8.1).
struct TravelerBadge: View {
    let traveler: Traveler
    var size: CGFloat = 24

    var body: some View {
        Text(traveler.initials)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(minWidth: size, minHeight: size)
            .background(traveler.color.color.gradient, in: Circle())
            .accessibilityLabel(traveler.name)
    }
}

/// A compact row of initials; "Everyone" when the list is empty.
struct AssigneeInitials: View {
    let ids: [UUID]
    let travelers: [Traveler]

    var body: some View {
        let people = travelers.filter { ids.contains($0.id) }
        if !people.isEmpty {
            HStack(spacing: -6) {
                ForEach(people.prefix(4)) { traveler in
                    TravelerBadge(traveler: traveler, size: 20)
                        .overlay(Circle().stroke(.background, lineWidth: 1.5))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Assigned to \(people.map(\.name).formatted(.list(type: .and)))"))
        }
    }
}

/// Tap avatars to toggle who's in an entry. Empty selection = everyone on the trip (spec §6.22).
struct AssigneePicker: View {
    @Binding var selection: [UUID]
    let travelers: [Traveler]
    var title: LocalizedStringKey = "Who"

    var body: some View {
        LabeledContent(title) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(label: "Everyone", isOn: selection.isEmpty) {
                        selection = []
                    }
                    ForEach(travelers) { traveler in
                        chip(label: traveler.name, color: traveler.color.color, isOn: selection.contains(traveler.id)) {
                            toggle(traveler.id)
                        }
                    }
                }
            }
        }
    }

    private func toggle(_ id: UUID) {
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
        } else {
            selection.append(id)
            // Picking everyone individually is the same as "Everyone".
            if Set(selection) == Set(travelers.map(\.id)) { selection = [] }
        }
    }

    private func chip(label: String, color: Color = .accentColor, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .background(isOn ? color.opacity(0.2) : Color.secondary.opacity(0.08), in: Capsule())
                .overlay(Capsule().stroke(isOn ? color : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Single-person picker for "responsible" (driver, booker…).
struct ResponsiblePicker: View {
    @Binding var selection: UUID?
    let travelers: [Traveler]
    let title: LocalizedStringKey

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Nobody yet").tag(UUID?.none)
            ForEach(travelers) { traveler in
                Text(traveler.name).tag(UUID?.some(traveler.id))
            }
        }
    }
}
