import Foundation
import Testing
@testable import WeShouldGoDomain

@Suite("Calendar layout")
struct CalendarLayoutTests {
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    func block(_ id: String, _ startHour: Double, _ endHour: Double) -> (id: String, interval: DateInterval) {
        (id, DateInterval(start: base.addingTimeInterval(startHour * 3600), end: base.addingTimeInterval(endHour * 3600)))
    }

    @Test("A split 10–12 slot shows as two parallel columns; later entries go back to full width")
    func splitGroup() {
        let placements = CalendarLayout.columns([
            block("playground", 10, 12), block("spa", 10, 12), block("lunch", 12, 13),
        ])
        #expect(placements["playground"]?.columnCount == 2)
        #expect(placements["spa"]?.columnCount == 2)
        #expect(Set([placements["playground"]?.column, placements["spa"]?.column]) == [0, 1])
        #expect(placements["lunch"] == CalendarLayout.Placement(id: "lunch", column: 0, columnCount: 1))
    }

    @Test("A chain of overlaps shares one cluster and reuses freed columns")
    func chain() {
        let placements = CalendarLayout.columns([block("a", 9, 11), block("b", 10, 12), block("c", 11, 13)])
        #expect(placements.values.allSatisfy { $0.columnCount == 2 })
        #expect(placements["c"]?.column == 0)
    }
}
