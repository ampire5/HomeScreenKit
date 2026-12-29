import AppKit
import HomeScreenModel

/// Each opening owns its response and actions. A chosen item's action arrives
/// after menuDidClose, so only host invalidation revokes the action.
@MainActor final class MissionSiblingMenu: NSObject, NSMenuDelegate {
    private final class Group: NSMenu {
        let range: Range<Int>
        init(_ range: Range<Int>) {
            self.range = range
            super.init(title: "")
        }
        required init(coder: NSCoder) { fatalError() }
    }

    // docs/bench/2026-10-24-home-toolbar.md measured ~2 ms for 30 sibling items.
    private static let pageSize = 30
    let menu = NSMenu()
    private var task: Task<Void, Never>?
    private var entries: [BrowserEntry] = []
    private let current: BrowserLocation
    private var select: ((BrowserLocation) -> Void)?

    init(current: BrowserLocation, load: @escaping @MainActor () async throws -> [BrowserEntry],
         select: @escaping (BrowserLocation) -> Void) {
        self.current = current
        self.select = select
        super.init()
        menu.delegate = self
        message("Loading…")
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let result = try await load()
                guard !Task.isCancelled, let self else { return }
                if result.isEmpty { message("No folders"); return }
                entries = result
                menu.removeAllItems()
                fill(menu, result.indices)
            } catch {
                if !Task.isCancelled { self?.message("Couldn’t load folders") }
            }
        }
    }

    private func message(_ text: String) {
        menu.removeAllItems()
        menu.addItem(withTitle: text, action: nil, keyEquivalent: "").isEnabled = false
    }

    func invalidate() {
        select = nil
        task?.cancel()
        menu.cancelTracking()
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === self.menu { task?.cancel() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let group = menu as? Group, group.numberOfItems == 0 else { return }
        fill(group, group.range)
    }

    private func fill(_ menu: NSMenu, _ range: Range<Int>) {
        var step = 1
        while range.count > step * Self.pageSize { step *= Self.pageSize }
        for start in stride(from: range.lowerBound, to: range.upperBound, by: step) {
            let entry = entries[start]
            if step > 1 {
                let end = min(range.upperBound, start + step)
                let title = "\(entry.name) … \(entries[end - 1].name)"
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                let group = Group(start..<end)
                group.delegate = self
                item.submenu = group
            } else {
                let item = menu.addItem(withTitle: entry.name, action: #selector(choose(_:)), keyEquivalent: "")
                item.tag = start
                item.target = self
                item.state = .folder(entry.url) == current ? .on : .off
            }
        }
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard entries.indices.contains(item.tag) else { return }
        select?(.folder(entries[item.tag].url))
    }
}
