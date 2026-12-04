import SwiftUI
import WeShouldGoDomain

/// Searchable IANA time zone picker.
struct TimeZonePicker: View {
    let title: LocalizedStringKey
    @Binding var identifier: String

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            LabeledContent(title) {
                Text(Self.displayName(identifier))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .sheet(isPresented: $isPresented) {
            TimeZoneList(selection: $identifier)
        }
    }

    static func displayName(_ identifier: String) -> String {
        let zone = TimeZone.resolved(identifier)
        let city = identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? identifier
        let abbreviation = zone.abbreviation() ?? ""
        return abbreviation.isEmpty ? city : "\(city) (\(abbreviation))"
    }
}

private struct TimeZoneList: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var identifiers: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.localizedCaseInsensitiveContains(query.replacingOccurrences(of: " ", with: "_"))
                || (TimeZone(identifier: $0)?.abbreviation()?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Button("Use this device's time zone (\(TimeZonePicker.displayName(TimeZone.current.identifier)))") {
                    selection = TimeZone.current.identifier
                    dismiss()
                }
                ForEach(identifiers, id: \.self) { identifier in
                    Button {
                        selection = identifier
                        dismiss()
                    } label: {
                        HStack {
                            Text(TimeZonePicker.displayName(identifier))
                            Spacer()
                            if identifier == selection {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $query, prompt: "City or abbreviation")
            .navigationTitle("Time Zone")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// A date-and-time picker that reads and writes wall-clock time in `timeZoneID`.
struct ZonedDatePicker: View {
    let title: LocalizedStringKey
    @Binding var date: Date?
    @Binding var timeZoneID: String
    var defaultDate: Date = .now

    var body: some View {
        if let current = date {
            DatePicker(title, selection: Binding(get: { current }, set: { date = $0 }))
                .environment(\.timeZone, .resolved(timeZoneID))
            TimeZonePicker(title: "Time zone", identifier: Binding(
                get: { timeZoneID },
                set: { newValue in
                    // Keep the clock reading; only its meaning changes.
                    date = WallClock.reinterpret(current, from: .resolved(timeZoneID), to: .resolved(newValue))
                    timeZoneID = newValue
                }
            ))
            Button("Clear \(Text(title))", role: .destructive) { date = nil }
        } else {
            Button {
                date = defaultDate
            } label: {
                LabeledContent(title) { Text("Add").foregroundStyle(.tint) }
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
        }
    }
}

/// Picks an optional wall-clock time (minutes after midnight).
struct OptionalClockPicker: View {
    let title: LocalizedStringKey
    @Binding var minutes: Int?
    var defaultMinutes = 9 * 60

    var body: some View {
        if let current = minutes {
            HStack {
                DatePicker(title, selection: Binding(
                    get: { WallClock.date(fromMinutes: current) },
                    set: { minutes = WallClock.minutes(from: $0) }
                ), displayedComponents: .hourAndMinute)
                .environment(\.timeZone, .gmt)
                Button("Clear", systemImage: "xmark.circle.fill") { minutes = nil }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.borderless)
            }
        } else {
            Button {
                minutes = defaultMinutes
            } label: {
                LabeledContent(title) { Text("Anytime").foregroundStyle(.tint) }
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
        }
    }
}
