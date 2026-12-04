import SwiftUI
import SwiftData

/// Jot down a trip idea in a few words; the trip planner suggests several
/// destinations that match, and the person saves the ones they want.
/// Opened from the main screen, the Trips tab, the Action Button / Control
/// Center control, the widget, and Siri.
struct QuickAddView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(PlannerEngine.storageKey) private var engineRaw = PlannerEngine.onDevice.rawValue

    @State private var notes = ""
    @State private var optionsRequest: OptionsRequest?
    @State private var savedIdea: TripIdea?
    @FocusState private var notesFocused: Bool

    private var engine: PlannerEngine { PlannerEngine(rawValue: engineRaw) ?? .onDevice }
    private var trimmedNotes: String { notes.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Big Sur camping in the fall with the dog",
                              text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($notesFocused)
                } header: {
                    Text("Trip Idea")
                } footer: {
                    Text("A place, a vibe, a season — as much or as little as you like.")
                }

                Section {
                    Button {
                        optionsRequest = OptionsRequest(notes: trimmedNotes)
                        notesFocused = false
                    } label: {
                        Label("Find Trip Options with \(engine.shortName)", systemImage: "sparkles")
                    }
                    .disabled(trimmedNotes.isEmpty)

                    Button("Save Notes Only", systemImage: "square.and.pencil") {
                        saveNotesOnly()
                    }
                    .disabled(trimmedNotes.isEmpty)
                } footer: {
                    Text("Options gives you several destinations that match — pick the ones to keep. "
                         + engine.detail + " Change the planner in Settings.")
                }
            }
            .navigationTitle("New Trip Idea")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .navigationDestination(item: $optionsRequest) { request in
                TripOptionsView(notes: request.notes, onDone: { dismiss() })
            }
            .navigationDestination(item: $savedIdea) { idea in
                TripIdeaEditor(idea: idea)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
                    .navigationBarBackButtonHidden()
            }
            .onAppear { notesFocused = true }
        }
    }

    /// Saved for review: named from the first line, details left for later.
    private func saveNotesOnly() {
        let idea = makeIdea(notes: trimmedNotes)
        idea.name = String(trimmedNotes.prefix { !$0.isNewline }.prefix(60))
        idea.dedupKey = TripIdea.dedupKey(name: idea.name, region: "")
        idea.needsReview = true
        context.insert(idea)
        savedIdea = idea
    }

    private func makeIdea(notes: String) -> TripIdea {
        let idea = TripIdea(destination: .blank, needsReview: true)
        idea.notes = notes
        return idea
    }
}

extension Destination {
    nonisolated static var blank: Destination {
        Destination(id: UUID().uuidString, name: "", region: "", summary: "",
                    tripTypes: [], monthFit: [:], kidFriendly: false,
                    permitRequired: false, driveableHint: false, budgetTier: 2,
                    whyNow: "", coordinate: nil)
    }
}

#Preview {
    QuickAddView()
        .modelContainer(for: TripIdea.self, inMemory: true)
        .environment(SampleData.previewApp)
}
