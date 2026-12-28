import AppKit
import HomeScreenModel

struct FileTabNavigation {
    var history: BrowserHistory
    var selection: String?
    var anchor: BrowserAnchor?
    var includesSubfolders = false

    init(at location: BrowserLocation) {
        history = BrowserHistory(start: location)
    }

    var source: String? {
        if case .source(let id) = history.current { return id }
        return nil
    }

    var folder: URL? {
        guard case .folder(let folder) = history.current else { return nil }
        return folder
    }
}

struct HomeFileTab {
    var id = UUID()
    var navigation: FileTabNavigation
    var pinned = false
    var appearance: GridTabAppearance?

    static let openMenuID = "home-file-tab-open"
    static let openMenuItem = HomeMenuItem(id: openMenuID, title: "Open in New Tab")
}

extension HomeView {
    /// Enable folder tabs on this Home view. Hosts that leave this off keep ordinary browser navigation.
    public var fileTabsEnabled: Bool {
        get { fileTabStrip != nil || previewTabs != nil }
        set {
            guard newValue != fileTabsEnabled else { return }
            needsLayout = true
            guard newValue else {
                fileTabStrip?.removeFromSuperview()
                fileTabStrip = nil
                previewTabs?.strip.removeFromSuperview()
                previewTabs = nil
                browser.onTabPicture = nil
                browser.onEnterFileTab = nil
                browser.onLeaveFileTab = nil
                browser.onBackToFileTab = nil
                browser.onOpenFileTab = nil
                browser.installFileTabStrip(nil)
                fileTabs.removeAll()
                lastFileFolder = nil
                return
            }
            let navigation = browser.isAtAppSource ? FileTabNavigation(at: .places) : browser.fileTabNavigation
            fileTabs = [HomeFileTab(navigation: navigation)]
            fileTabIndex = 0
            lastFileFolder = navigation.folder
            if usesPreviewTabs {
                let host = FilePreviewTabs(self)
                previewTabs = host
                browser.installFileTabStrip(host.strip, height: host.strip.displayedHeight)
                browser.onTabPicture = { [weak host] id, image in host?.picture(id, image) }
            } else {
                let strip = FileTabStrip()
                fileTabStrip = strip
                browser.installFileTabStrip(strip)
                strip.onAdd = { [weak self] in self?.addFileTab() }
                strip.onSelect = { [weak self] id in _ = self?.selectFileTab(id) }
                strip.onClose = { [weak self] id in self?.closeFileTab(id) }
                strip.onMove = { [weak self] id, offset in self?.moveFileTab(id, by: offset) }
            }
            browser.onLeaveFileTab = { [weak self] in
                self?.previewTabs?.capture()
                self?.captureFileTab()
            }
            browser.onEnterFileTab = { [weak self] in
                guard let self else { return nil }
                return self.fileTabs[self.fileTabIndex].navigation
            }
            browser.onBackToFileTab = { [weak self] in
                guard let self, let id = self.selectedFileTabID else { return }
                _ = self.selectFileTab(id)
            }
            browser.onOpenFileTab = { [weak self] folder in self?.openFileTab(at: .folder(folder)) }
            updateFileTabStrip()
        }
    }

    public var selectedFileTabID: UUID? { fileTabs.isEmpty ? nil : fileTabs[fileTabIndex].id }

    /// Switch to a saved tab, optionally selecting a file when returning from playback.
    @discardableResult public func selectFileTab(_ id: UUID, selecting: String? = nil) -> Bool {
        guard let index = fileTabs.firstIndex(where: { $0.id == id }) else { return false }
        if index == fileTabIndex, !browser.isAtAppSource {
            if let selecting { browser.show(browser.location, selecting: selecting) }
            return true
        }
        captureFileTab()
        fileTabIndex = index
        activateFileTab(selecting: selecting)
        return true
    }

    /// A snapshot for the host to save. Skip the untouched single Places tab on startup.
    public func fileTabSession() -> FileTabSession? {
        guard let selectedID = selectedFileTabID else { return nil }
        captureFileTab()
        let tabs = fileTabs.map { tab in
            FileTabSession.Tab(id: tab.id, folder: tab.navigation.folder, selection: tab.navigation.selection,
                               anchor: tab.navigation.anchor, appearance: tab.appearance, source: tab.navigation.source)
        }
        let pins = Set(fileTabs.filter(\.pinned).map(\.id))
        guard !pins.isEmpty || tabs.count > 1 || lastFileFolder != nil else { return nil }
        return FileTabSession(tabs: tabs, selectedID: selectedID, pinnedIDs: pins)
    }

    private func restoredLocation(_ item: FileTabSession.Tab) -> BrowserLocation {
        if let folder = item.folder { return .folder(folder) }
        if let id = item.source, browser.fileTabSources[id] != nil { return .source(id) }
        return .places
    }

    /// Merge saved pins without navigating away from a startup source or an explicit open.
    public func addSavedPins(_ session: FileTabSession) {
        guard fileTabsEnabled, let pins = session.pinsOnly else { return }
        let existing = Set(fileTabs.map(\.id))
        let added = pins.tabs.filter { !existing.contains($0.id) }.map { item in
            var navigation = FileTabNavigation(at: restoredLocation(item))
            navigation.selection = item.selection
            navigation.anchor = item.anchor
            return HomeFileTab(id: item.id, navigation: navigation, pinned: true, appearance: item.appearance)
        }
        fileTabs.insert(contentsOf: added, at: 0)
        fileTabIndex += added.count
        updateFileTabStrip()
    }

    /// Replace the current set. Only the selected tab starts browsing, and history begins at the restored location.
    public func restoreFileTabSession(_ session: FileTabSession) {
        guard fileTabsEnabled, session.isValid,
              let index = session.tabs.firstIndex(where: { $0.id == session.selectedID }) else { return }
        fileTabs = session.tabs.map { item in
            var navigation = FileTabNavigation(at: restoredLocation(item))
            navigation.selection = item.selection
            navigation.anchor = item.anchor
            return HomeFileTab(id: item.id, navigation: navigation, pinned: session.pinnedIDs.contains(item.id), appearance: item.appearance)
        }
        fileTabIndex = index
        lastFileFolder = fileTabs[index].navigation.folder ?? fileTabs.compactMap(\.navigation.folder).first
        activateFileTab()
    }

    func openFileTab(at location: BrowserLocation) {
        guard fileTabsEnabled else { return }
        captureFileTab()
        fileTabIndex = max(fileTabIndex + 1, fileTabs.prefix(while: \.pinned).count)
        fileTabs.insert(HomeFileTab(navigation: FileTabNavigation(at: location)), at: fileTabIndex)
        activateFileTab()
    }

    public func addFileTab() {
        guard fileTabsEnabled else { return }
        if let newTabSource { openFileTab(at: .source(newTabSource)); return }
        let folder = fileTabs[fileTabIndex].navigation.folder ?? lastFileFolder
        openFileTab(at: folder.map(BrowserLocation.folder) ?? .places)
    }

    func closeFileTab(_ id: UUID) {
        guard fileTabs.count > 1, let index = fileTabs.firstIndex(where: { $0.id == id }) else { return }
        guard !fileTabs[index].pinned else { return }
        let wasSelected = index == fileTabIndex
        fileTabs.remove(at: index)
        if index < fileTabIndex || fileTabIndex == fileTabs.count { fileTabIndex -= 1 }
        if wasSelected, !browser.isAtAppSource { activateFileTab() }
        else { updateFileTabStrip() }
    }

    private func moveFileTab(_ id: UUID, by offset: Int) {
        guard let selectedID = selectedFileTabID,
              let index = fileTabs.firstIndex(where: { $0.id == id }), fileTabs.indices.contains(index + offset) else { return }
        let tab = fileTabs.remove(at: index)
        fileTabs.insert(tab, at: index + offset)
        if let selected = fileTabs.firstIndex(where: { $0.id == selectedID }) { fileTabIndex = selected }
        updateFileTabStrip()
    }

    func captureFileTab(whileParking: Bool = false) {
        guard fileTabsEnabled, whileParking || !isParked, !browser.isAtAppSource else { return }
        fileTabs[fileTabIndex].navigation = browser.fileTabNavigation
        if browser.onTabPresentation != nil {
            fileTabs[fileTabIndex].appearance = GridTabAppearance(size: browser.cardSize, density: browser.gridDensity,
                mode: browser.mediaPresentation, order: browser.sort)
        }
    }

    private func activateFileTab(selecting: String? = nil) {
        if let state = fileTabs[fileTabIndex].appearance, let restore = browser.onTabPresentation {
            browser.cardSize = min(browser.cardSizeRange.upperBound, max(browser.cardSizeRange.lowerBound, state.size))
            browser.gridDensity = state.density
            browser.tabOrder = BrowserSort(text: state.order)
            restore(state.mode)
        } else { browser.tabOrder = nil }
        browser.activateFileTab(fileTabs[fileTabIndex].navigation, selecting: selecting)
        if !isParked { browser.takeFocus() }
    }

    func fileTabLocationChanged() {
        guard fileTabsEnabled else { return }
        captureFileTab()
        if let folder = fileTabs[fileTabIndex].navigation.folder { lastFileFolder = folder }
        updateFileTabStrip()
    }

    func updateFileTabStrip() {
        previewTabs?.scheduleTabRefresh()
        fileTabStrip?.show(fileTabs, selected: browser.isAtAppSource ? nil : selectedFileTabID)
    }
}
