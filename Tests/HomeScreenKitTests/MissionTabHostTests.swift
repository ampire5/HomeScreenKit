import AppKit
@testable import HomeScreenKit
import Testing

@MainActor @Suite struct MissionTabHostTests {
    private final class Host: MissionTabHost {
        var window: NSWindow? { nil }
        var dragDomain: AnyObject? { nil }
        var tabs: [MissionTabStrip.Tab] = [
            .init(id: 10, title: "Lake", subtitle: "", symbol: "folder", picture: nil, isSelected: true, isPinned: false),
            .init(id: 20, title: "Hill", subtitle: "", symbol: "folder", picture: nil, isSelected: false, isPinned: false)
        ]
        var actions: [String] = []
        var refreshes = 0
        func scheduleTabRefresh() { refreshes += 1 }
        func newTab() { actions.append("new") }
        func showTabOverview() { actions.append("overview") }
        func selectTab(_ id: Int) { actions.append("select \(id)") }
        func toggleTabPin(_ id: Int) { actions.append("pin \(id)") }
        func closeTab(_ id: Int) { actions.append("close \(id)") }
        func moveTab(_ id: Int, from source: any MissionTabHost, gap: Int) -> Bool { false }
        func detachTab(_ id: Int, at point: NSPoint) {}
        func acceptsTabWindow(_ window: NSWindow) -> Bool { false }
    }

    private func buttons(_ view: NSView) -> [NSButton] {
        if let button = view as? NSButton { return [button] }
        return view.subviews.flatMap { buttons($0) }
    }

    @Test func oneAndManyTabsUseTheSamePreferredHeight() throws {
        _ = NSApplication.shared
        let host = Host()
        let strip = MissionTabStrip()
        let preferred = MissionTabStrip.height
        let second = host.tabs.removeLast()
        strip.refresh(host: host)
        #expect(strip.displayedHeight == preferred)
        #expect(MissionTabStrip.height == preferred)
        let add = try #require(buttons(strip).first { $0.toolTip == "New Tab" })
        #expect(!add.isHidden && add.superview === strip)
        let overview = try #require(buttons(strip).first { $0.toolTip?.hasPrefix("Tab Overview") == true })
        #expect(overview.bezelStyle == .glass && add.bezelStyle == .glass)
        for height: CGFloat in [MissionTabStrip.compactHeight, 90, 186] {
            strip.frame.size = NSSize(width: 900, height: height)
            strip.layoutSubtreeIfNeeded()
            #expect(add.frame.size == NSSize(width: 68, height: min(56, height - 8)))
            #expect(strip.bounds.contains(add.frame))
            #expect(overview.frame.height == add.frame.height && overview.frame.width >= add.frame.width)
            #expect(overview.frame.minX > add.frame.maxX)
        }
        host.tabs.append(second)
        strip.refresh(host: host)
        #expect(strip.displayedHeight == preferred)
        host.tabs.removeLast()
        strip.refresh(host: host)
        #expect(strip.displayedHeight == preferred)
        #expect(MissionTabStrip.height == preferred)
    }

    @Test func wheelScrollsOverflowingTabsHorizontally() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        let host = Host()
        host.tabs = (0..<10).map { id in
            .init(id: id, title: "Tab \(id)", subtitle: "", symbol: "folder", picture: nil,
                  isSelected: id == 0, isPinned: false)
        }
        strip.frame.size = CGSize(width: 840, height: 90)
        strip.refresh(host: host)
        strip.layoutSubtreeIfNeeded()
        let scroller = try #require(strip.subviews.compactMap { $0 as? NSScrollView }.first)
        func wheel(_ y: Int32, _ x: Int32, units: CGScrollEventUnit) throws -> NSEvent {
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                                          wheel1: y, wheel2: x, wheel3: 0))
            return try #require(NSEvent(cgEvent: cg))
        }
        let add = try #require(strip.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "New Tab" })
        let fixed = add.frame
        #expect(fixed.minX >= scroller.frame.maxX)
        let origin = scroller.contentView.bounds.minX
        scroller.scrollWheel(with: try wheel(-3, 0, units: .line))
        let wheelOrigin = scroller.contentView.bounds.minX
        #expect(wheelOrigin > origin)
        scroller.scrollWheel(with: try wheel(0, -30, units: .pixel))
        #expect(add.frame == fixed)
        let horizontalOrigin = scroller.contentView.bounds.minX
        #expect(horizontalOrigin == wheelOrigin + 30)
        strip.scrollWheel(with: try wheel(25, 0, units: .pixel))
        #expect(scroller.contentView.bounds.minX == horizontalOrigin - 25)
        strip.scrollWheel(with: try wheel(100_000, 0, units: .pixel))
        #expect(scroller.contentView.bounds.minX == 0)
        #expect(host.actions.isEmpty)
    }

    @Test func captionsToggleWithoutLosingTabIdentity() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        strip.frame = NSRect(x: 0, y: 0, width: 840, height: 90)
        let host = Host()
        strip.refresh(host: host)
        strip.layoutSubtreeIfNeeded()
        let button = try #require(buttons(strip).first { $0.toolTip == "Lake" })
        let title = try #require(button.superview?.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "Lake" })
        for visible in [false, true] {
            strip.showsCaptions = visible
            strip.layoutSubtreeIfNeeded()
            #expect(title.isHidden == !visible)
            #expect(button.accessibilityLabel() == "Lake")
        }
    }

    @Test func backgroundMenuDoesNotSelectOrRetargetTabs() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        let host = Host()
        strip.refresh(host: host)
        let button = try #require(buttons(strip).first { $0.toolTip == "Hill" })
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1,
            clickCount: 1, pressure: 1))
        let menu = try #require(button.menu(for: event))
        menu.performActionForItem(at: 0)
        menu.performActionForItem(at: 3)
        #expect(host.actions == ["pin 20", "close 20"])
        host.tabs[1] = .init(id: 20, title: "Hill", subtitle: "", symbol: "folder",
                             picture: nil, isSelected: false, isPinned: true)
        menu.performActionForItem(at: 3)
        let pinned = try #require(button.menu(for: event))
        #expect(pinned.items.first?.title == "Unpin Tab")
        #expect(pinned.items.last?.isEnabled == false)
        let other = Host()
        strip.refresh(host: other)
        menu.performActionForItem(at: 0)
        #expect(other.actions.isEmpty)
        #expect(host.actions.count == 2)
        other.tabs.removeFirst()
        let only = try #require(button.menu(for: event))
        #expect(only.items[1].isEnabled == false)
        #expect(only.items.last?.isEnabled == false)
    }

    @Test func retainedButtonsUseCurrentHostAndStableIDs() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        let first = Host()
        strip.refresh(host: first)
        let lake = try #require(buttons(strip).first { $0.toolTip == "Lake" })
        weak var observed: Host?
        do {
            let next = Host()
            observed = next
            next.tabs.reverse()
            strip.refresh(host: next)
            let controls = buttons(strip)
            #expect(lake === controls.first { $0.toolTip == "Lake" })
            lake.performClick(nil)
            try #require(controls.first { $0.toolTip == "Pin Tab" && $0.tag == 10 }).performClick(nil)
            try #require(controls.first { $0.toolTip == "Close Tab" && $0.tag == 10 }).performClick(nil)
            try #require(controls.first { $0.toolTip == "New Tab" }).performClick(nil)
            try #require(controls.first { $0.toolTip?.hasPrefix("Tab Overview") == true }).performClick(nil)
            #expect(next.actions == ["select 10", "pin 10", "close 10", "new", "overview"])
        }
        #expect(observed == nil)
        #expect(first.actions.isEmpty)
    }

    @Test func artworkFillsFolderCardsAndKeepsPortraitsVerticallyReadable() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        let host = Host()
        func sample(_ width: Int, _ height: Int) throws -> CGImage {
            let bitmap = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(bitmap.makeImage())
        }
        host.tabs[0] = .init(id: 10, title: "Folder", subtitle: "", symbol: "folder",
            picture: try sample(484, 200), isSelected: true, isPinned: false)
        host.tabs[1] = .init(id: 20, title: "Portrait", subtitle: "A long name", symbol: "photo",
            picture: try sample(100, 200), isSelected: false, isPinned: false)
        strip.refresh(host: host)
        let folder = try #require(buttons(strip).first { $0.toolTip == "Folder" }?.superview)
        let photo = try #require(buttons(strip).first { $0.toolTip == "Portrait\nA long name" }?.superview)
        var anchors = Set<CGFloat>()
        for height: CGFloat in [64, 65, 72, 100, 168] {
            strip.frame.size = CGSize(width: 1400, height: height + 18)
            strip.layoutSubtreeIfNeeded()
            let folderArt = try #require(folder.subviews.first)
            let photoArt = try #require(photo.subviews.first)
            let folderRaster = try #require(folderArt.layer?.sublayers?.first(where: { $0.contents != nil }))
            let photoRaster = try #require(photoArt.layer?.sublayers?.first(where: { $0.contents != nil }))
            #expect(folderRaster.frame == folder.bounds)
            #expect(folder.bounds.width == 242)
            let edge = try #require(strip.hitTest(NSPoint(x: 400, y: 3)))
            #expect(!edge.mouseDownCanMoveWindow)
            #expect(edge.accessibilityMinValue() as? Int == 46)
            #expect(edge.accessibilityMaxValue() as? Int == 186)
            let title = try #require(photo.subviews.compactMap { $0 as? NSTextField }.first)
            anchors.insert(title.frame.minX)
            #expect(anchors.count == 1)
            #expect(photoRaster.contentsGravity == .resizeAspect)
            #expect(photoRaster.frame.midX == photo.bounds.midX)
            #expect(photoRaster.frame.height == photo.bounds.height)
            #expect(photoRaster.frame.width / photo.bounds.height <= 0.5 / 0.85)
            for field in photo.subviews.compactMap({ $0 as? NSTextField }) where !field.isHidden {
                #expect(photo.bounds.contains(field.frame))
                for control in buttons(photo) where control.alphaValue > 0 && (control.toolTip == "Pin Tab" || control.toolTip == "Close Tab") {
                    #expect(!field.frame.intersects(control.frame))
                }
            }
        }
    }

    @Test func rotatingPhotoAspectsKeepOneCaptionAndCenter() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        strip.frame.size = CGSize(width: 1040, height: 118)
        func sample(_ w: Int, _ h: Int) throws -> CGImage {
            let bitmap = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(bitmap.makeImage())
        }
        let tall = try sample(60, 100), wide = try sample(150, 100)
        var caption: CGRect?
        for image in [tall, wide, try sample(400, 100), nil, wide] {
            let context = MissionTabStrip.PhotoContext(previous: image == nil ? nil : wide, next: tall)
            strip.apply([.init(id: 1, title: "Lake", subtitle: "", symbol: "photo", picture: image,
                               isSelected: true, isPinned: false, photoContext: context)])
            strip.layoutSubtreeIfNeeded()
            let chip = try #require(buttons(strip).first { $0.toolTip == "Lake" }?.superview)
            let label = try #require(chip.subviews.compactMap { $0 as? NSTextField }.first)
            if caption == nil { caption = label.frame }
            #expect(caption == label.frame)
            guard let image else { continue }
            let layers = try #require(chip.subviews.first?.layer?.sublayers)
            let main = try #require(layers.first { ($0.contents as AnyObject?) === image && $0.opacity == 1 })
            #expect(main.frame.midX == chip.bounds.midX)
            #expect(main.contentsGravity == .resizeAspect)
            for side in layers where side.opacity < 1 {
                #expect(!main.frame.intersects(side.frame) || side.frame.isEmpty)
            }
        }
    }

    @Test func landscapePreviewFillsCardDuringResize() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        let bitmap = try #require(CGContext(data: nil, width: 150, height: 100, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        strip.apply([.init(id: 1, title: "Lake", subtitle: "", symbol: "photo", picture: bitmap.makeImage(),
                           isSelected: true, isPinned: false)])
        let artwork = try #require(buttons(strip).first { $0.toolTip == "Lake" }?.superview?.subviews.first)
        for height: CGFloat in [90, 118, 186] {
            strip.frame.size = CGSize(width: 1040, height: height)
            strip.layoutSubtreeIfNeeded()
            let raster = try #require(artwork.layer?.sublayers?.first { $0.contents != nil })
            #expect(raster.frame == artwork.bounds)
        }
    }

    @Test func sameNamedFoldersShowDistinctParents() {
        func tab(_ id: Int, _ path: String) -> MissionTabStrip.Tab {
            .init(id: id, title: "Clips", subtitle: "", symbol: "folder", picture: nil,
                  isSelected: id == 1, isPinned: false, folderPath: path)
        }
        let a = tab(1, "/Volumes/West/Media/Clips")
        let b = tab(2, "/Volumes/East/Media/Clips")
        let c = tab(3, "/Volumes/West/Rushes/Clips")
        #expect(MissionTabStrip.folderHints([a]).isEmpty)
        #expect(MissionTabStrip.folderHints([a,b,c]) == [1: "West / Media", 2: "East / Media", 3: "Rushes"])
    }

    @Test func fullBleedTabsAtAllHeights() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        let host = Host()
        host.tabs[0] = .init(id: 10, title: "Autumn in the valley and a long walk along the mountain ridge", subtitle: "42 photos", symbol: "folder", picture: nil, isSelected: true, isPinned: true)
        strip.refresh(host: host)
        let pin = try #require(buttons(strip).first { $0.tag == 10 && $0.toolTip == "Unpin Tab" })
        let close = try #require(buttons(strip).first { $0.tag == 10 && $0.toolTip == "Close Tab" })
        let chip = try #require(pin.superview)
        for h: CGFloat in [64, 100, 168, 64] {
            strip.frame = NSRect(x: 0, y: 0, width: 1140, height: h + 18)
            strip.layoutSubtreeIfNeeded()
            let artwork = try #require(chip.subviews.first)
            #expect(chip.frame.size == MissionTabStrip.cardSize(stripHeight: h + 18))
            #expect(artwork.frame == chip.bounds)
            #expect(pin.frame.midY == close.frame.midY)
            #expect(pin.frame.minX < 10 && close.frame.maxX > chip.bounds.width - 10)
            #expect(pin.alphaValue == 1)
            #expect(close.alphaValue == 0)
            for text in chip.subviews.compactMap({ $0 as? NSTextField }) where !text.isHidden {
                #expect(chip.bounds.contains(text.frame))
                #expect(!text.frame.intersects(pin.frame))
                #expect(!text.frame.intersects(close.frame))
            }
        }
        #expect(MissionTabStrip.cardSize(stripHeight: 1000).height == 168)
    }

    @Test func movingAccessoryDoesNotFeedItsMotionBackIntoTheDrag() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 400, width: 800, height: 200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let strip = MissionTabStrip()
        strip.frame.size = CGSize(width: 800, height: strip.displayedHeight)
        window.contentView?.addSubview(strip)
        strip.layoutSubtreeIfNeeded()
        let edge = try #require(strip.hitTest(NSPoint(x: 400, y: 3)))
        let start = strip.displayedHeight
        let delta: CGFloat = start > 100 ? -18 : 18
        func send(_ type: NSEvent.EventType, at y: CGFloat) throws {
            let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 400, y: y),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { edge.mouseDown(with: event) }
            else if type == .leftMouseDragged { edge.mouseDragged(with: event) }
            else { edge.mouseUp(with: event) }
        }
        let origin = window.frame.origin
        try send(.leftMouseDown, at: 60)
        try send(.leftMouseDragged, at: 60 - delta)
        #expect(strip.displayedHeight == start + delta)
        window.setFrameOrigin(NSPoint(x: origin.x, y: origin.y - delta))
        try send(.leftMouseDragged, at: 60)
        #expect(strip.displayedHeight == start + delta)
        window.setFrameOrigin(origin)
        try send(.leftMouseDragged, at: 60)
        try send(.leftMouseUp, at: 60)
        #expect(strip.displayedHeight == start)
    }

    @Test func updatesAndPreferenceWritesWaitUntilResizeEnds() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let key = "mission-tab-preview-height"
        let expandedKey = "mission-tab-last-expanded-height"
        let saved = defaults.object(forKey: key)
        let savedExpanded = defaults.object(forKey: expandedKey)
        defer {
            defaults.set(saved, forKey: key)
            defaults.set(savedExpanded, forKey: expandedKey)
        }
        defaults.set(118, forKey: key)
        let strip = MissionTabStrip()
        let host = Host()
        strip.refresh(host: host)
        strip.frame.size = CGSize(width: 840, height: 118)
        strip.layoutSubtreeIfNeeded()
        let edge = try #require(strip.hitTest(NSPoint(x: 200, y: 3)))
        func event(_ type: NSEvent.EventType, y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 200, y: y), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        edge.mouseDown(with: try event(.leftMouseDown, y: 60))
        edge.mouseDragged(with: try event(.leftMouseDragged, y: 48))
        host.tabs[0] = .init(id: 10, title: "Updated", subtitle: "", symbol: "folder", picture: nil,
                             isSelected: true, isPinned: false)
        strip.refresh(host: host)
        #expect(defaults.integer(forKey: key) == 118)
        #expect(host.refreshes == 0)
        #expect(buttons(strip).contains { $0.toolTip == "Lake" })
        edge.mouseUp(with: try event(.leftMouseUp, y: 48))
        #expect(defaults.integer(forKey: key) == 130)
        #expect(host.refreshes == 1)
        strip.refresh(host: host)
        #expect(buttons(strip).contains { $0.toolTip == "Updated" })
    }

    @Test func compactTabsRetainTheirWidthAndAccessibleControls() throws {
        _ = NSApplication.shared
        let strip = MissionTabStrip()
        let host = Host()
        host.tabs[0] = .init(id: 10, title: "Lake", subtitle: "42 photos", symbol: "folder",
                             picture: nil, isSelected: true, isPinned: true)
        strip.refresh(host: host)
        let chip = try #require(buttons(strip).first { $0.toolTip == "Unpin Tab" }?.superview)
        strip.frame.size = CGSize(width: 1000, height: MissionTabStrip.compactHeight)
        strip.layoutSubtreeIfNeeded()
        let compactWidth = chip.frame.width
        let artwork = try #require(chip.subviews.first)
        #expect(artwork.isHidden)
        #expect(chip.bounds.height == 28)
        #expect((strip.layer?.backgroundColor?.alpha ?? 0) == 0)
        let label = try #require(chip.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(!label.isHidden && chip.bounds.contains(label.frame))
        for control in buttons(chip) where control.toolTip == "Unpin Tab" || control.toolTip == "Close Tab" {
            #expect(!label.frame.intersects(control.frame))
        }
        strip.frame.size.height = 186
        strip.layoutSubtreeIfNeeded()
        #expect(chip.frame.width == compactWidth)
        #expect(!artwork.isHidden)
    }
}
