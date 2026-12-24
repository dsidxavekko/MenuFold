import Foundation
import Testing
@testable import MenuFoldCore

/// Regressions fixed in 0.9.4.
@MainActor
@Suite struct BugFixes094Tests {
    let day: TimeInterval = 86_400

    func app(_ id: String, used: Date? = nil) -> AppEntry {
        AppEntry(id: id, name: id, url: URL(fileURLWithPath: "/Applications/\(id).app"), infoCategory: nil, lastUsedDate: used)
    }

    func model(_ apps: [AppEntry]) -> GridModel {
        GridModel(catalog: StaticAppCatalog(apps: apps), store: nil, homeDirectory: "/nonexistent-home", finderNameResolver: { $0 })
    }

    @Test func reopeningThePanelClosesTheFolderPicker() {
        let m = model([app("a.a"), app("b.b")])
        m.folderPickerSourceID = "a.a"
        m.panelDidOpen()
        #expect(m.folderPickerSourceID == nil)
    }

    // MARK: Smart rules

    @Test func unusedRuleTakesTheNewerDate() {
        let now = Date()
        let m = model([app("fresh", used: now - day), app("stale", used: now - 200 * day)])
        m.now = { now }
        m.history.lastLaunched = ["fresh": now - 100 * day, "stale": now - 100 * day]
        let rule = m.addSmartRule(SmartRule(name: "Old", unusedDays: 90))!
        #expect(m.apps(matching: rule).map(\.id) == ["stale"])
        // And the other way round: MenuFold saw a launch Spotlight does not know about.
        m.history.lastLaunched["stale"] = now - day
        #expect(m.apps(matching: rule).isEmpty)
    }

    // MARK: Search and tabs from outside

    @Test func startSearchLeavesTheClipboardTab() {
        let m = model([app("a.a")])
        m.showsClipboardTab = true
        m.tab = .clipboard
        m.startSearch("a.a")
        #expect(m.tab == .all)
        #expect(m.query == "a.a")
        #expect(m.visibleItems.map(\.id) == ["app:a.a"])
    }

    @Test func startSearchKeepsAnyOtherTab() {
        let m = model([app("a.a")])
        m.showsRunningTab = true
        m.tab = .running
        m.startSearch("a")
        #expect(m.tab == .running)
    }

    @Test func switchTabClosesTheFolderAndClearsTheQuery() {
        let m = model([app("a.a"), app("b.b")])
        m.showsClipboardTab = true
        m.query = "a"
        m.openFolderID = m.createFolder(dropping: "a.a", onto: "b.b")
        #expect(m.openFolderID != nil)
        m.switchTab(to: .clipboard)
        #expect(m.tab == .clipboard && m.openFolderID == nil && m.query.isEmpty)
    }

    @Test func switchTabIgnoresATabThatIsOff() {
        let m = model([app("a.a")])
        m.switchTab(to: .clipboard)
        #expect(m.tab == .all)
    }

    // MARK: App updates

    @Test func betaChannelIsNotOffered() {
        let xml = """
        <rss><channel>
        <item><sparkle:version>200</sparkle:version><sparkle:channel>beta</sparkle:channel></item>
        <item><sparkle:version>100</sparkle:version></item>
        </channel></rss>
        """
        let items = AppUpdateParsing.parseAppcast(Data(xml.utf8))
        #expect(items.map(\.channel) == ["beta", nil])
        #expect(AppUpdateParsing.newestAppcastItem(items, osVersion: "26.0")?.version == "100")
        #expect(AppUpdateParsing.newestAppcastItem(items.filter { $0.channel != nil }, osVersion: "26.0") == nil)
    }

    @Test(arguments: [("2.0", "2.0", false), ("2.0", "2.1", false), ("2.0", "1.9", true),
                      ("1.2.3,4567", "1.2.3", false), ("1.2.4,1", "1.2.3", true), ("latest", "1.0", false)])
    func caskIsComparedWithTheBundle(cask: String, installed: String, newer: Bool) {
        #expect(AppUpdateParsing.isCaskNewer(cask, than: installed) == newer)
    }

    @Test func caskWithoutABundleVersionTrustsBrew() {
        #expect(AppUpdateParsing.isCaskNewer("2.0", than: nil))
    }

    /// End to end, with a stand-in for `brew` that still records the old version.
    @Test func selfUpdatedCaskIsNotListed() async throws {
        let brew = FileManager.default.temporaryDirectory.appendingPathComponent("MFBrew-\(UUID().uuidString).sh")
        defer { try? FileManager.default.removeItem(at: brew) }
        try """
        #!/bin/sh
        echo '{"casks":[{"name":"foo","installed_versions":["1.0"],"current_version":"2.0"}]}'
        """.write(to: brew, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
        let checker = DefaultAppUpdateChecker(brewPaths: [brew.path])
        func check(_ version: String) async -> AvailableUpdate? {
            await checker.checkUpdates(for: [AppUpdateCandidate(id: "x.foo", installSource: .homebrew,
                                                                shortVersion: version, caskToken: "foo")])["x.foo"]
        }
        #expect(await check("2.0") == nil)
        #expect(await check("1.0")?.newVersion == "2.0")
    }

    // MARK: Files

    private actor KindRecorder: FileSearching {
        private(set) var kinds: [FileKind?] = []
        func searchFiles(matching term: String, limit: Int) async -> [FileItem] { [] }
        func searchFiles(matching term: String, kind: FileKind?, limit: Int) async -> [FileItem] {
            kinds.append(kind)
            return []
        }
    }

    @Test func theKindReachesTheProvider() async {
        let provider = KindRecorder()
        let m = model([app("a.a")])
        m.searchesFiles = true
        m.fileSearchDelay = .zero
        m.fileSearchProvider = provider
        m.query = "~kind:pdf report"
        await m.fileSearchTask?.value
        m.query = "~report"
        await m.fileSearchTask?.value
        #expect(await provider.kinds == [.pdf, nil])
    }
}
