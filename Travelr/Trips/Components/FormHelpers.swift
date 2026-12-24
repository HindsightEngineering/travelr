import SwiftUI

extension Binding {
    /// One field of one element of an array, by position. Unlike `ForEach($items, id: \\.self)` the row
    /// keeps its identity while you type (so the keyboard stays up), and unlike `$items[index]` it
    /// doesn't crash if the row is deleted while SwiftUI still holds the binding.
    func element<Item, Field>(_ index: Int, _ field: WritableKeyPath<Item, Field>, default fallback: Field) -> Binding<Field>
    where Value == [Item] {
        Binding<Field>(
            get: { wrappedValue.indices.contains(index) ? wrappedValue[index][keyPath: field] : fallback },
            set: { if wrappedValue.indices.contains(index) { wrappedValue[index][keyPath: field] = $0 } }
        )
    }
}

/// A comma-separated list of airport codes. Holds its own text, so typing "SAN, " doesn't lose the comma.
struct AirportCodesField: View {
    let title: LocalizedStringKey
    @Binding var codes: [String]

    @State private var text = ""

    var body: some View {
        TextField(title, text: $text)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.characters)
            .onAppear { text = codes.joined(separator: ", ") }
            .onChange(of: text) { _, new in
                let parsed = Self.parse(new)
                if parsed != codes { codes = parsed }
            }
            .onChange(of: codes) { _, new in
                if Self.parse(text) != new { text = new.joined(separator: ", ") }
            }
    }

    /// "san, lax SNA" → ["SAN", "LAX", "SNA"]
    nonisolated static func parse(_ text: String) -> [String] {
        text.uppercased().split { !$0.isLetter }.map(String.init)
    }
}
