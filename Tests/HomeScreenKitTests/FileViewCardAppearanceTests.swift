import AppKit
import Testing
@testable import HomeScreenKit
@testable import HomeScreenModel

@MainActor struct FileViewCardAppearanceTests {
    @Test func widePosterKeepsSummaryAndProgressWhileTheCoverLoads() {
        let summary = CardSummary(photos: 48, folders: 3, insidePhotos: 72, bytes: 390_000_000,
                                  first: Date(timeIntervalSince1970: 1_767_225_600),
                                  last: Date(timeIntervalSince1970: 1_769_904_000),
                                  histogram: [1, 1, 2, 3], viewed: 0.5, seen: 24, new: 6)
        var metrics = GridMetrics()
        metrics.wideFolderPosters = true
        let card = PosterCard(item: HomeCardItem(id: "coast", title: "Coast", tooltip: "/Coast",
                                                 symbol: "folder", summary: summary, waiting: true))
        card.metrics = metrics
        card.usesFileViewAppearance = true
        let band = metrics.posterBand(width: 300)
        card.frame = CGRect(x: 0, y: 0, width: 300, height: (300 / GridMetrics.wideFolderCoverAspect).rounded() + band.height)
        card.layoutSubtreeIfNeeded()

        #expect(card.isShowingSymbol)
        #expect(card.shimmer == nil)
        #expect(!card.insideLabel.isHidden)
        #expect(card.insideLabel.stringValue.contains("48 photos · 3 folders (72)"))
        #expect(!card.viewedLabel.isHidden)
        #expect(card.viewedLabel.stringValue == "24 / 48")
        #expect(!card.yearsLabel.isHidden)
        #expect(!card.progressBar.isHidden)
        #expect(card.progressFrame.maxY == card.pictureFrame.maxY)
        #expect(card.progressFrame.width > 0)
        #expect(card.progressFrame.width < card.pictureFrame.width)

        card.showsFileViewData = false
        card.layoutSubtreeIfNeeded()
        #expect(card.insideLabel.isHidden && card.viewedLabel.isHidden && card.yearsLabel.isHidden)
        #expect(!card.progressBar.isHidden)
        #expect(!card.newPill.isHidden)

        card.usesFileViewAppearance = false
        metrics.wideFolderPosters = false
        card.metrics = metrics
        card.layoutSubtreeIfNeeded()
        #expect(!card.isShowingSymbol)
    }

    @Test func photoKeepsSelectionLastOpenedAndUnreadIndependentOfData() throws {
        let card = PhotoCard(item: HomeCardItem(id: "frame", title: "Frame.jpg", tooltip: "/Frame.jpg",
                                                symbol: "photo", format: "JPEG"))
        card.frame = CGRect(x: 0, y: 0, width: 180, height: 120)
        card.style = .aspect
        card.aspect = 1.5
        card.usesFileViewAppearance = true
        card.showsFileViewData = false
        card.showsNames = false
        card.isSelected = true
        card.isLastOpened = true
        card.isUnseen = true
        card.isPaired = true
        card.layoutSubtreeIfNeeded()

        #expect(card.pictureRect == card.bounds)
        #expect(!card.ring.isHidden)
        let halo = try #require(card.lastOpenedHighlight)
        let chip = try #require(card.lastOpenedChip)
        #expect(!halo.isHidden)
        #expect(halo.frame.contains(card.ring.frame))
        #expect(!chip.isHidden)
        #expect(card.dotLayer?.isHidden == false)
        #expect(card.chipLayer?.isHidden == false)
        #expect(card.factsLabel.isHidden)

        card.isSelected = false
        card.isLastOpened = false
        card.isUnseen = false
        card.isPaired = false
        card.layoutSubtreeIfNeeded()
        #expect(card.ring.isHidden && halo.isHidden && chip.isHidden)
        #expect(card.dotLayer?.isHidden == true)
        #expect(card.chipLayer?.isHidden == true)

        card.usesFileViewAppearance = false
        card.layoutSubtreeIfNeeded()
        #expect(card.pictureRect == card.bounds.insetBy(dx: 8, dy: 8))
    }
}
