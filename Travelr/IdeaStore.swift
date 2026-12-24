import Foundation
import SwiftData

/// Where trip ideas are kept: this device only.
///
/// The location is spelled out on purpose. Left to SwiftData, the store moves
/// into the shared App Group folder as soon as the app has one (it got one
/// with the planner's widgets), and every idea saved before that would seem
/// to vanish.
@MainActor
enum IdeaStore {
    private static let recoveredKey = "ideasRecoveredFromAppGroup"

    static func makeContainer() -> ModelContainer {
        let schema = Schema([TripIdea.self])
        let folder = URL.applicationSupportDirectory
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let container = try open(schema, at: folder.appending(path: "default.store"))
            recoverGroupStore(into: container.mainContext, schema: schema)
            return container
        } catch {
            fatalError("Could not open the idea store: \(error)")
        }
    }

    private static func open(_ schema: Schema, at url: URL) throws -> ModelContainer {
        // Local only: without `.none`, SwiftData would start mirroring ideas
        // to the planner's CloudKit container.
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// Brings back ideas saved while the store was in the App Group folder.
    private static func recoverGroupStore(into context: ModelContext, schema: Schema) {
        guard !UserDefaults.standard.bool(forKey: recoveredKey), let group = AppGroup.container else { return }
        let url = group.appending(path: "Library/Application Support/default.store")
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            guard let old = try? open(schema, at: url),
                  let stranded = try? old.mainContext.fetch(FetchDescriptor<TripIdea>()) else { return }
            let existing = Set(((try? context.fetch(FetchDescriptor<TripIdea>())) ?? []).map(\.dedupKey))
            for idea in stranded where !existing.contains(idea.dedupKey) {
                let copy = TripIdea(destination: idea.destination, sourceFile: idea.sourceFile,
                                    needsReview: idea.needsReview)
                copy.notes = idea.notes
                copy.planningTips = idea.planningTips
                copy.sourceLinks = idea.sourceLinks
                copy.createdAt = idea.createdAt
                context.insert(copy)
            }
            // Only marked done once they're safely saved.
            guard (try? context.save()) != nil else { return }
        }
        UserDefaults.standard.set(true, forKey: recoveredKey)
    }
}
