import AppKit
import HomeScreenModel

/// Logical folder tabs share one browser and one active listing.
@MainActor final class FilePreviewTabs: NSObject, MissionTabHost {
    weak var home: HomeView?
    let strip = MissionTabStrip()
    private var ids: [UUID: Int] = [:]
    private var serial = 0
    private var pictures: [UUID: (BrowserLocation, CGImage)] = [:]
    var window: NSWindow? { home?.window }
    var dragDomain: AnyObject? { self }
    var allowsDetaching: Bool { false }

    init(_ home: HomeView) {
        self.home = home
        super.init()
        strip.overviewHint = ""
        strip.onHeight = { [weak home] in home?.browser.resizeFileTabs($0) }
    }

    func capture() {
        guard let browser = home?.browser, let image = browser.selectedCardPicture,
              let id = browser.selection else { return }
        picture(id, image)
    }

    func picture(_ id: String, _ image: CGImage) {
        guard let home, !home.browser.isAtAppSource, let key = home.selectedFileTabID,
              home.fileTabs[home.fileTabIndex].navigation.history.current == home.browser.location,
              image.bytesPerRow * image.height <= 2 * 1024 * 1024 else { return }
        if let previous = pictures[key], previous.0 == home.browser.location,
           previous.1 === image || home.browser.selection != id { return }
        pictures[key] = (home.browser.location, image)
        if pictures.count > 16, let victim = pictures.keys.first(where: { $0 != key }) {
            pictures[victim] = nil
        }
        scheduleTabRefresh()
    }

    var tabs: [MissionTabStrip.Tab] {
        guard let home else { return [] }
        return home.fileTabs.compactMap { tab in
            guard let id = ids[tab.id] else { return nil }
            let folder = tab.navigation.folder
            let source = tab.navigation.source.flatMap { home.browser.fileTabSources[$0] }
            let title = source?.title ?? folder.map { $0.lastPathComponent.isEmpty ? $0.path : $0.lastPathComponent } ?? "Places"
            let cached = pictures[tab.id]
            return .init(id: id, title: title, subtitle: folder?.path ?? "", symbol: source?.symbol ?? (folder == nil ? "internaldrive" : "folder"),
                         picture: cached?.0 == tab.navigation.history.current ? cached?.1 : nil,
                         isSelected: !home.browser.isAtAppSource && tab.id == home.selectedFileTabID, isPinned: tab.pinned, folderPath: folder?.path)
        }
    }

    func scheduleTabRefresh() {
        guard let home else { return }
        let live = Set(home.fileTabs.map(\.id))
        ids = ids.filter { live.contains($0.key) }
        pictures = pictures.filter { live.contains($0.key) }
        for key in live where ids[key] == nil { serial += 1; ids[key] = serial }
        strip.refresh(host: self)
    }

    func newTab() { home?.addFileTab() }
    func showTabOverview() {
        let menu = NSMenu()
        for tab in tabs {
            let item = menu.addItem(withTitle: tab.subtitle.isEmpty ? tab.title : tab.subtitle,
                                    action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tab.id
            item.state = tab.isSelected ? .on : .off
            if tab.isPinned { item.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned") }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: strip.bounds.maxX - 30, y: strip.bounds.midY), in: strip)
    }

    @objc private func choose(_ sender: NSMenuItem) { selectTab(sender.tag) }
    private func key(_ id: Int) -> UUID? { ids.first { $0.value == id }?.key }
    func selectTab(_ id: Int) { if let key = key(id) { home?.selectFileTab(key) } }
    func closeTab(_ id: Int) { if let key = key(id) { home?.closeFileTab(key) } }
    func toggleTabPin(_ id: Int) {
        guard let home, let index = home.fileTabs.firstIndex(where: { ids[$0.id] == id }) else { return }
        home.fileTabs[index].pinned.toggle()
        let order = home.fileTabs.map(\.id)
        reorder(TabOverviewNavigation.grouped(order, pinned: Set(home.fileTabs.filter(\.pinned).map(\.id))))
    }

    private func reorder(_ order: [UUID]) {
        guard let home, let selected = home.selectedFileTabID, let index = order.firstIndex(of: selected) else { return }
        let byID = Dictionary(uniqueKeysWithValues: home.fileTabs.map { ($0.id, $0) })
        home.fileTabs = order.compactMap { byID[$0] }
        home.fileTabIndex = index
        scheduleTabRefresh()
    }

    func moveTab(_ id: Int, from source: any MissionTabHost, gap: Int) -> Bool {
        guard source === self, let home, let key = key(id),
              let order = TabOverviewNavigation.moving(key, toGap: gap, in: home.fileTabs.map(\.id),
                                                       pinned: Set(home.fileTabs.filter(\.pinned).map(\.id))) else { return false }
        reorder(order)
        return true
    }
    func detachTab(_ id: Int, at point: NSPoint) {}
    func acceptsTabWindow(_ window: NSWindow) -> Bool { window === self.window }
}
