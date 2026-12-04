import Foundation

/// Places overlapping blocks side by side (spec §6.22: when the group splits, the calendar shows
/// parallel columns). Classic interval-graph column packing within clusters of overlaps.
public enum CalendarLayout {
    public struct Placement: Hashable, Sendable {
        public var id: String
        public var column: Int
        public var columnCount: Int

        public init(id: String, column: Int, columnCount: Int) {
            self.id = id
            self.column = column
            self.columnCount = columnCount
        }
    }

    public static func columns(_ blocks: [(id: String, interval: DateInterval)]) -> [String: Placement] {
        let sorted = blocks.sorted { ($0.interval.start, $0.interval.end, $0.id) < ($1.interval.start, $1.interval.end, $1.id) }
        var result: [String: Placement] = [:]
        var cluster: [(id: String, interval: DateInterval, column: Int)] = []
        var clusterEnd = Date.distantPast

        func flush() {
            let count = (cluster.map(\.column).max() ?? 0) + 1
            for item in cluster { result[item.id] = Placement(id: item.id, column: item.column, columnCount: count) }
            cluster.removeAll()
        }

        for block in sorted {
            if !cluster.isEmpty, block.interval.start >= clusterEnd { flush() }
            // Lowest column whose last block has ended.
            var column = 0
            while cluster.contains(where: { $0.column == column && $0.interval.end > block.interval.start }) {
                column += 1
            }
            cluster.append((block.id, block.interval, column))
            clusterEnd = max(clusterEnd, block.interval.end)
        }
        flush()
        return result
    }
}
