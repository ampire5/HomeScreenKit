#if DEBUG
import Foundation
import WebKit

/// One local development session per host, shared by its documents.
/// Only use with a trusted source checkout. Scripts can invoke the host's commands.
@MainActor public final class BrowserLiveUI {
    public static let gridDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("WebUI", isDirectory: true)
    private let pages = NSHashTable<BrowserDocument>.weakObjects()
    private var watchers: [BrowserLiveFiles] = []
    private(set) var files = ["grid.html": BrowserPage.gridHTML, "grid.css": BrowserPage.gridCSS,
                              "grid.js": BrowserPage.gridJS]
    private let renderStart: (([String: String]) -> String)?
    private let grid: URL
    private let start: URL?

    public init(grid: URL = BrowserLiveUI.gridDirectory, start: URL? = nil,
                renderStart: (([String: String]) -> String)? = nil) {
        self.grid = grid
        self.start = start
        self.renderStart = renderStart
    }

    func attach(_ page: BrowserDocument) {
        pages.add(page)
        guard watchers.isEmpty else { return }
        watch(grid, "grid")
        if let start { watch(start, "start") }
    }

    private func watch(_ url: URL, _ name: String) {
        watchers.append(BrowserLiveFiles(directory: url, names: ["html","css","js"].map { name + "." + $0 }) {
            [weak self] updates in
            guard let self else { return }
            let oldStart = renderStart?(files)
            let changed = updates.keys.filter { files[$0] != updates[$0] }
            guard !changed.isEmpty else { return }
            files.merge(updates) { _, value in value }
            if name == "start", oldStart == renderStart?(files) { return }
            for page in pages.allObjects {
                page.liveUpdate(stylesOnly: changed.allSatisfy { $0.hasSuffix(".css") })
            }
        })
    }

    func detach(_ page: BrowserDocument) {
        pages.remove(page)
        if pages.allObjects.isEmpty {
            watchers.forEach { $0.stop() }
            watchers.removeAll()
        }
    }

    func fragment(_ fallback: String) -> String { renderStart?(files) ?? fallback }
}
#endif
