import AppKit
import Carbon.HIToolbox
import MenuFoldCore
import SwiftUI
import Testing
@testable import MenuFold

/// Regressions fixed in 0.9.4 (app layer).
@MainActor
@Suite("0.9.4 fixes")
struct BugFixes094AppTests {
    // MARK: Grid

    /// The grid draws the columns the panel was sized for, not the ones asked for in Settings.
    /// No `await` between set and restore: nothing else on the main actor sees the changed value.
    @Test func gridUsesTheFittedColumns() {
        let prefs = AppPreferences.shared
        let columns = prefs.fittedColumns, rows = prefs.fittedRows
        defer { prefs.setFittedGrid(columns: columns, rows: rows) }
        prefs.setFittedGrid(columns: 3, rows: 3)
        #expect(GridView(model: .preview).columnCount == 3)
        #expect(GridView(model: .preview).columnCount == GridMetrics.columns)
    }

    // MARK: Hot keys

    @Test func clipboardShortcutNeedsItsTab() {
        let main = HotKey(keyCode: 49, carbonModifiers: UInt32(optionKey))
        let clip = HotKey(keyCode: 9, carbonModifiers: UInt32(optionKey))
        let on = HotKeyManager.wanted(main: main, clipboard: clip, showsClipboardTab: true, targets: [:])
        #expect(on == [HotKeyManager.mainKey: main, HotKeyManager.clipboardKey: clip])
        let off = HotKeyManager.wanted(main: main, clipboard: clip, showsClipboardTab: false, targets: [:])
        #expect(off == [HotKeyManager.mainKey: main])
    }

    // MARK: Trash card

    @Test func trashWaitsForTheDryRun() {
        #expect(!TrashConfirmationCard.isPrimaryReady(hasError: false, isRunning: false, hasPlan: false))
        #expect(TrashConfirmationCard.isPrimaryReady(hasError: false, isRunning: false, hasPlan: true))
        #expect(TrashConfirmationCard.isPrimaryReady(hasError: false, isRunning: true, hasPlan: false))
        #expect(TrashConfirmationCard.isPrimaryReady(hasError: true, isRunning: false, hasPlan: false))
    }

    // MARK: File search

    private func file(_ name: String, daysOld: Double) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/Users/tester/Documents/\(name)"),
                 modified: Date(timeIntervalSinceReferenceDate: 800_000_000 - daysOld * 86_400))
    }

    @Test func anOldExactMatchBeatsNewerLooseOnes() {
        let newer = (0..<50).map { file("my report draft \($0).txt", daysOld: Double($0)) }
        let best = SpotlightFileSearchProvider.best(newer + [file("Report.pdf", daysOld: 900)], text: "report", kind: nil, limit: 8)
        #expect(best.count == 8)
        #expect(best.first?.name == "Report.pdf")
        let pdfs = SpotlightFileSearchProvider.best(newer + [file("Report.pdf", daysOld: 900)], text: "report", kind: .pdf, limit: 8)
        #expect(pdfs.map(\.name) == ["Report.pdf"])
    }

    @Test func theKindIsPartOfTheSpotlightQuery() {
        let plain = SpotlightFileQuery.predicate(text: "a*b", kind: nil).predicateFormat
        #expect(!plain.contains(".pdf"))
        let pdf = SpotlightFileQuery.predicate(text: "report", kind: .pdf).predicateFormat
        #expect(pdf.contains("*report*") && pdf.contains("*.pdf"))
    }

    private final class Clock: @unchecked Sendable { var date = Date(timeIntervalSinceReferenceDate: 0) }

    @Test func cachedAnswersExpire() async {
        let clock = Clock()
        let cache = FileQueryCache(capacity: 2, lifetime: 15, now: { clock.date })
        await cache.store([file("a.txt", daysOld: 0)], for: "a")
        clock.date += 14
        #expect(await cache.value(for: "a")?.count == 1)
        clock.date += 1
        #expect(await cache.value(for: "a") == nil)
        // A fresh answer replaces the expired one.
        await cache.store([], for: "a")
        #expect(await cache.value(for: "a")?.isEmpty == true)
    }

    // MARK: Layout watch

    /// A failed relaunch stops the watcher and starts it again: it must see changes afterwards.
    @Test func watcherWorksAfterStopAndStart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MFWatch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("layout.json")
        try Data("1".utf8).write(to: url, options: .atomic)
        var changes = 0
        let watcher = LayoutFileWatcher(fileURL: url, debounce: 0.05) { changes += 1 }
        watcher.start()
        watcher.stop()
        watcher.start()
        try await Task.sleep(for: .milliseconds(200))
        try Data("22".utf8).write(to: url, options: .atomic)
        for _ in 0..<60 where changes == 0 { try await Task.sleep(for: .milliseconds(50)) }
        watcher.stop()
        #expect(changes > 0)
    }
}
