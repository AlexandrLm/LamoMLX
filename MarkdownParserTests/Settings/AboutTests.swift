import Foundation
import Testing

@testable import LamoMLX

@Suite struct AboutTests {
    /// Regenerate with `Scripts/third_party_notices.py` after changing a
    /// package.
    @Test func everyPackageHasItsLicense() {
        let notices = ThirdPartyNotice.bundled()
        #expect(notices.count >= 13)
        #expect(notices.allSatisfy { $0.text.count > 500 && !$0.paragraphs.isEmpty })
        #expect(notices.contains { $0.name == "GRDB.swift" && $0.license == "MIT" })
        #expect(notices.contains { $0.name == "FluidAudio" })
    }

    @Test func onlyTheLatestCrashReportsAreKept() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("crashes-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CrashReportStore(directory: directory)
        #expect(store.reports.isEmpty)
        for index in 0..<7 {
            store.store(
                Data("\(index)".utf8), date: Date(timeIntervalSince1970: Double(index) * 60))
        }
        #expect(store.reports.count == CrashReportStore.limit)
        let newest = try #require(store.reports.first)
        #expect(try String(contentsOf: newest, encoding: .utf8) == "6")

        // A new process finds what the previous one saved.
        #expect(CrashReportStore(directory: directory).reports == store.reports)
        store.removeAll()
        #expect(store.reports.isEmpty)
    }
}
