#if DEBUG
import AppKit
import Testing
import WebKit
@testable import HomeScreenWeb

@MainActor struct BrowserLiveUITests {
    @Test func stylesKeepThePageAndMarkupWaitsForResume() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let styles = dir.appendingPathComponent("grid.css")
        let markup = dir.appendingPathComponent("grid.html")
        let code = dir.appendingPathComponent("grid.js")
        try await Task.detached {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try BrowserPage.gridHTML.write(to: markup, atomically: true, encoding: .utf8)
            try BrowserPage.gridJS.write(to: code, atomically: true, encoding: .utf8)
            try BrowserPage.gridCSS.write(to: styles, atomically: true, encoding: .utf8)
        }.value
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = BrowserDocument()
        let live = BrowserLiveUI(grid: dir)
        doc.enableLiveUI(live)
        defer { doc.stop() }
        var loads = 0
        doc.onReady = { loads += 1 }
        doc.load()
        func waitFor(_ predicate: () async throws -> Bool) async throws {
            let until = ContinuousClock.now + .seconds(5)
            while try await !predicate() {
                try #require(ContinuousClock.now < until)
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await waitFor { loads == 1 }
        _ = try await doc.web.evaluateJavaScript("window.savedField = document.getElementById('sideSearch'); void 0")
        let began = ContinuousClock.now
        try await Task.detached {
            try (BrowserPage.gridCSS + "\n:root { --live-probe: 19px }").write(to: styles, atomically: true, encoding: .utf8)
        }.value
        try await waitFor {
            try await doc.web.evaluateJavaScript("getComputedStyle(document.documentElement).getPropertyValue('--live-probe').trim()") as? String == "19px"
        }
        print("Live CSS save to observation", began.duration(to: .now))
        let same = try await doc.web.evaluateJavaScript("window.savedField === document.getElementById('sideSearch')")
        #expect(same as? Bool == true && loads == 1)
        doc.pauseLiveUI(true)
        try await Task.detached {
            try (BrowserPage.gridHTML + "<div id='liveMarker'></div>").write(to: markup, atomically: false, encoding: .utf8)
            try (BrowserPage.gridJS + "\nwindow.receivedLiveEdit = true;").write(to: code, atomically: true, encoding: .utf8)
        }.value
        try await waitFor { live.files["grid.js"]?.contains("receivedLiveEdit") == true &&
            live.files["grid.html"]?.contains("liveMarker") == true }
        #expect(loads == 1)
        doc.pauseLiveUI(false)
        try await waitFor { loads == 2 }
        let applied = try await doc.web.evaluateJavaScript("window.receivedLiveEdit && !!document.getElementById('liveMarker')")
        #expect(applied as? Bool == true)
        doc.stop()
    }
}
#endif
