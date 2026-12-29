import AppKit
import Testing
@testable import HomeScreenKit

@MainActor @Suite struct HomeBrowserPilotTests {
    @Test func externalFolderPresentationUsesTheRealListingAndImageWindow() async throws {
        let source = FakeHomeSource()
        let folder = URL(fileURLWithPath: "/Volumes/T/pilot")
        let collection = BrowserEntry(url: folder.appendingPathComponent("Trips"), name: "Trips", kind: .folder)
        let picture = BrowserEntry(url: folder.appendingPathComponent("Lake.jpg"), name: "Lake.jpg", kind: .file)
        let other = BrowserEntry(url: folder.appendingPathComponent("Trail.jpg"), name: "Trail.jpg", kind: .file)
        let entries = [collection, picture, other]
        let view = HomeBrowserView(source: source)
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        view.pilotActive = true
        var phases: [String] = []
        view.onPilotListing = { [weak view] in
            if let phase = view?.pilotPhase { phases.append(phase) }
        }
        view.show(.folder(folder), selecting: nil)
        await settle { !source.listed.isEmpty }
        source.yieldPartial(folder, [collection])
        await settle { phases.last == "partial" }
        source.yield(folder, entries)
        await settle { phases.last == "complete" }

        #expect(view.isGridHidden)
        #expect(view.pilotEntries == entries)
        #expect(view.pilotFolderCount == 1)
        #expect(view.pilotIndex(picture.id) == 1)
        #expect(view.liveCardCount == 0)
        #expect(source.wanted.isEmpty)

        view.pilotWindow([picture.id, "stale", other.id], visible: 2, width: 178)
        #expect(view.visibleIDs == [picture.id])
        #expect(view.liveIDs == [picture.id, other.id])
        #expect(source.wanted == [[picture.id, other.id]])
        #expect(source.visibleCounts == [1])
        #expect(view.coverWidth == 178)

        view.pilotClick(picture.id, action: "select", command: false, shift: false)
        #expect(view.selectedEntry?.id == picture.id)
        #expect(view.pilotMarks(picture.id).selected)
        view.pilotClick(picture.id, action: "newTab", command: false, shift: false)
        #expect(source.opened.last?.1 == .openNewTab)
        view.setPhotoMarks(unseen: [picture.id], paired: [picture.id])
        #expect(view.pilotMarks(picture.id).unseen)
        #expect(view.pilotMarks(picture.id).paired)

        let image = CardSnapshots.picture(0x447766)
        var received: [String] = []
        view.onPilotImage = { id, _ in received.append(id) }
        view.setImage(image, for: collection.id)
        view.setImage(image, for: picture.id)
        #expect(received == [picture.id])
        #expect(view.selectedCardPicture === image)

        view.setUnavailable(true, for: picture.id)
        #expect(view.pilotEntry(picture.id)?.isDimmed == true)
        view.setUnavailable(false, for: picture.id)
        #expect(view.pilotEntry(picture.id)?.isDimmed == false)
        view.allowsMultipleSelection = true
        view.selectAll(nil)
        #expect(view.pilotSelectionCount == 3)
        view.setPilotFoldersFolded(true)
        view.tile()
        #expect(view.pilotSelectionCount == 2)
        #expect(view.selectedEntries.map(\.id) == [picture.id, other.id])
        view.pilotClick(collection.id, action: "open", command: false, shift: false)
        #expect(view.location == .folder(folder))
        view.setPilotFoldersFolded(false)
        #expect(view.pilotSelectionCount == 3)
        view.setPilotFoldersFolded(true)
        view.selectAll(nil)
        view.setPilotFoldersFolded(false)
        #expect(view.selectedEntries.map(\.id) == [picture.id, other.id])
        view.pilotClick(picture.id, action: "select", command: false, shift: false)

        view.pilotPaused = true
        #expect(source.wanted.last == [])
        #expect(view.liveIDs.isEmpty)
        let requests = source.wanted.count
        view.pilotWindow([picture.id], visible: 1, width: 178)
        #expect(source.wanted.count == requests)
        view.pilotPaused = false

        view.filterText = "Lake"
        await settle { view.pilotEntries.map(\.id) == [picture.id] }
        #expect(view.pilotEntries.map(\.id) == [picture.id])
        view.pilotActive = false
        view.layoutSubtreeIfNeeded()
        #expect(!view.isGridHidden)
        #expect(view.liveCardCount == 1)
        #expect(view.selectedEntry?.id == picture.id)
    }

    @Test func externalSourcePresentationIsOptInAndKeepsNativeCommands() async throws {
        let source = FakeHomeSource()
        let folder = BrowserEntry(url: URL(fileURLWithPath: "/Volumes/T/Trips"), name: "Trips",
                                  kind: .folder, subtitle: "External disk")
        let view = HomeBrowserView(source: source)
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        view.pilotActive = true
        view.show(.source("favorites"), selecting: nil)
        await settle { source.listedSources == ["favorites"] }
        source.yieldSource("favorites", [folder])
        await settle { view.pilotIndex(folder.id) != nil }

        #expect(!view.isGridHidden)
        view.pilotSourceIDs = ["favorites"]
        #expect(view.isGridHidden)
        #expect(view.liveCardCount == 0)
        #expect(view.pilotItem(folder.id)?.subtitle == "External disk")

        view.pilotWindow([folder.id], visible: 1, width: 180)
        #expect(source.wanted.last == [folder.id])
        let image = CardSnapshots.picture(0x447766)
        var received: [String] = []
        view.onPilotImage = { id, _ in received.append(id) }
        view.setImage(image, for: folder.id)
        #expect(received == [folder.id])

        view.pilotClick(folder.id, action: "select", command: true, shift: false)
        #expect(source.opened.last?.1 == .openNewTab)
        view.onOpenFileTab = { _ in }
        let menu = try #require(view.pilotContextMenu(folder.id))
        #expect(menu.items.map(\.title) == ["Show in Finder", "Open in New Tab"])
        #expect(view.selectedEntry?.id == folder.id)

        view.pilotSourceIDs = []
        #expect(source.wanted.contains([]))
        #expect(!view.isGridHidden)
        #expect(view.selectedEntry?.id == folder.id)

        view.pilotSourceIDs = ["favorites"]
        view.show(.source("unrelated"), selecting: nil)
        #expect(!view.isGridHidden)
        #expect(view.pilotContextMenu(folder.id) == nil)
    }
}
