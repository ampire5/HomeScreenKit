import AppKit
import Testing
@testable import HomeScreenKit
import HomeScreenModel

@MainActor struct MissionProgressTests {
    @Test func directMenuOpensLivePanelOnlyForFolders() async throws {
        let bar = MissionNavigationBar()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 48),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = bar
        window.orderFront(nil)
        defer { bar.closeProgressPopover(); window.close() }
        let folder = BrowserLocation.folder(URL(fileURLWithPath: "/Photos", isDirectory: true))
        bar.update(history: BrowserHistory(start: folder), sidebarVisible: true, crumbs: [], filter: "")
        var actions: [String] = []
        bar.onCommand = { [weak bar] command in
            guard case .progress = command else { return }
            bar?.showProgressPopover(onPause: { actions.append($0 ? "pause" : "resume") },
                                     onPrepare: { actions.append("prepare") },
                                     onStopSubtree: { actions.append("stop") })
        }
        #expect(!bar.canShowProgressPopover)
        bar.supportsThumbnailProgress = true
        bar.recursive = true
        let menu = bar.optionsMenu()
        let index = try #require(menu.items.firstIndex { $0.title == "Thumbnail Progress" })
        menu.performActionForItem(at: index)
        await settle { bar.progressPopover?.isShown == true }
        let panel = try #require(bar.progressPopover?.contentViewController?.view as? ThumbsProgressPanel)
        #expect(panel.rowTexts.first == "In view 0 / 0")
        panel.pauseButton.performClick(nil)
        panel.prepareButton.performClick(nil)
        bar.progressDetail = ThumbsProgressState(fraction: 0.5, text: "Paused", paused: true,
            rows: [.init(title: "In view", done: 1, total: 2)], pausedByUser: true, subtreeRunning: true)
        #expect(panel.rowTexts == ["In view 1 / 2"])
        panel.pauseButton.performClick(nil)
        panel.prepareButton.performClick(nil)
        #expect(actions == ["pause", "prepare", "resume", "stop"])
        bar.closeProgressPopover()
        bar.update(history: BrowserHistory(start: .places), sidebarVisible: false, crumbs: [], filter: "")
        #expect(!bar.optionsMenu().items.contains { $0.title == "Thumbnail Progress" })
        menu.performActionForItem(at: index)
        #expect(bar.progressPopover == nil)
    }
}
