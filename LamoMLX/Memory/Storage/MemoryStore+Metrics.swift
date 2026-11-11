import Foundation
import GRDB

extension MemoryStore {
    /// Adds one batch of aggregates. `(day, key)` is the identity, so a retry
    /// after a failed flush adds the same numbers twice only if the caller
    /// re-recorded them; the buffer clears before the write for that reason.
    func recordMetrics(_ rows: [MemoryMetricDelta]) throws {
        guard !rows.isEmpty else { return }
        try database.queue.write { db in
            for row in rows {
                try db.execute(
                    sql: """
                        INSERT INTO metrics_daily (day, key, count, sum, max)
                        VALUES (?, ?, ?, ?, ?)
                        ON CONFLICT(day, key) DO UPDATE SET
                            count = metrics_daily.count + excluded.count,
                            sum = metrics_daily.sum + excluded.sum,
                            max = MAX(metrics_daily.max, excluded.max)
                        """,
                    arguments: [
                        row.day, row.key, Swift.max(0, row.count), row.sum, row.max,
                    ])
            }
        }
    }

    /// Most recent `days` calendar days, newest day first.
    func metricsSnapshot(days: Int = 7) throws -> [MemoryMetricRow] {
        let span = Double(Swift.max(1, days) - 1) * 86_400
        let cutoff = MemoryMetricsDay.string(
            for: Date().addingTimeInterval(-span))
        return try database.queue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT day, key, count, sum, max FROM metrics_daily
                    WHERE day >= ?
                    ORDER BY day DESC, key ASC
                    """,
                arguments: [cutoff])
            return try rows.map { row in
                MemoryMetricRow(
                    MemoryMetricDelta(
                        day: try row.decode(String.self, forColumn: "day"),
                        key: try row.decode(String.self, forColumn: "key"),
                        count: try row.decode(Int.self, forColumn: "count"),
                        sum: try row.decode(Double.self, forColumn: "sum"),
                        max: try row.decode(Double.self, forColumn: "max")))
            }
        }
    }
}
