import AppKit
import Testing
@testable import HomeScreenKit
@testable import HomeScreenModel

/// Board «Эскизы файлов» (2026-10-27): badges on the picture, the band with the name on a small `auto` tile.
@MainActor @Suite struct PhotoCardFactsTests {
    private func card(_ facts: FileFacts, format: String, width: CGFloat, names: GridNames, video: Bool = false) -> PhotoCard {
        let item = HomeCardItem(id: "a", title: "a.file", tooltip: "a", symbol: "photo", format: format,
                                bytes: 1_150_000_000, facts: facts)
        let c = PhotoCard(item: item)
        c.names = names
        c.showsFacts = video
        c.showsFactsLine = true
        c.aspect = video ? 16.0 / 9 : 1
        c.frame = CGRect(x: 0, y: 0, width: width, height: width + 40)
        c.layoutSubtreeIfNeeded()
        return c
    }

    private func badges(_ c: PhotoCard) -> [String] {
        c.subviews.compactMap { $0 as? MediaBadge }.filter { !$0.isHidden }.map(\.label)
    }

    @Test func videoDetailTracksPictureSize() {
        let facts = FileFacts(width: 3840, height: 2160, duration: 60, codec: "HEVC", fps: 25)
        for width: CGFloat in [96, 136, 180, 230, 480, 580] {
            let c = card(facts, format: "MOV", width: width, names: .photo, video: true)
            #expect(c.lengthChip.isHidden == (width < 104))
            #expect(c.nameLabel.isHidden == (width < 152))
            #expect(badges(c).isEmpty == (width < 192))
            #expect(c.factsLabel.isHidden == (width < 540))
        }
        #expect(!VideoCardScale(CGSize(width: 300, height: 60)).allowsSkim)
    }

    @Test func videoCaptionRowsShareBaselines() throws {
        let facts = FileFacts(width: 3840, height: 2160, duration: 72, codec: "H.264", fps: 24, bitrate: 12_000_000)
        for width: CGFloat in [204, 440, 640, 820, 1080] {
            let c = card(facts, format: "MOV", width: width, names: .below, video: true)
            c.videoCard = true
            c.style = .square
            c.caption = VideoCaption(width: width, strip: false, names: .below, data: true)
            c.layoutSubtreeIfNeeded()
            let title = c.nameLabel.frame.minY + c.nameLabel.firstBaselineOffsetFromTop
            let time = c.lengthChip.frame.minY + c.lengthChip.baseline(in: c.lengthChip.frame.height)
            #expect(abs(title - time) < 0.01)
            let badges = c.subviews.compactMap { $0 as? MediaBadge }.filter { !$0.isHidden }
            #expect(badges.count >= 3)
            let baseline = c.factsLabel.frame.minY + c.factsLabel.firstBaselineOffsetFromTop
            for badge in badges {
                let label = try #require(badge.subviews.compactMap { $0 as? CardText }.first)
                #expect(label.centersCapHeight)
                let y = CardText.centeredBaseline(font: label.font, height: badge.frame.height, scale: 2)
                #expect(abs(badge.frame.minY + y - baseline) < 0.01)
            }
        }
    }

    @Test func filmstripKeepsLabelsOutsideFramesAndHonorsVisibility() throws {
        let facts = FileFacts(width: 3840, height: 2160, duration: 60, codec: "HEVC", fps: 25)
        let c = card(facts, format: "MOV", width: 440, names: .below, video: true)
        c.videoCard = true
        c.aspect = 5
        c.style = .square
        c.caption = try #require(VideoCaption(width: 440, strip: true, names: .auto, data: true))
        c.layoutSubtreeIfNeeded()
        #expect(c.nameLabel.frame.minY > c.pictureRect.maxY)
        #expect(c.lengthChip.frame.minY > c.pictureRect.maxY)
        #expect(c.nameLabel.frame.maxX < c.lengthChip.frame.minX)
        #expect(!badges(c).isEmpty)
        c.showsFileViewData = false
        c.showsDuration = false
        c.metadataOnHover = true
        c.caption = VideoCaption(width: 440, strip: true, names: .auto, data: false)
        c.layoutSubtreeIfNeeded()
        #expect(badges(c).isEmpty && c.lengthChip.isHidden)
        c.isHovered = true
        c.layoutSubtreeIfNeeded()
        #expect(!badges(c).isEmpty && c.lengthChip.isHidden)
        c.isHovered = false
        c.layoutSubtreeIfNeeded()
        #expect(badges(c).isEmpty)
    }

    @Test func customBadgeOrderAndIndependentOpeningMarker() {
        let video = card(FileFacts(width: 3840, height: 2160, duration: 60, codec: "H.264", fps: 25),
                         format: "MP4", width: 360, names: .below, video: true)
        video.videoCard = true
        video.metadataFields = ["rate", "codec"]
        video.isSelected = true
        video.isLastOpened = true
        video.layoutSubtreeIfNeeded()
        #expect(badges(video) == ["25p", "H.264"])
        #expect(video.lastOpenedChip?.isHidden == false)
        video.isSelected = false
        video.layoutSubtreeIfNeeded()
        #expect(video.lastOpenedChip?.isHidden == false)
        video.isLastOpened = false
        video.layoutSubtreeIfNeeded()
        #expect(video.lastOpenedChip?.isHidden == true)
    }

    @Test func photoBadgesAndVideoBadges() {
        let photo = card(FileFacts(width: 6000, height: 4000, iso: 400), format: "ARW", width: 220, names: .below)
        #expect(badges(photo) == ["RAW", "24\u{00A0}MP"])
        let video = card(FileFacts(width: 3840, height: 2160, duration: 60, codec: "H.264", fps: 25, bitrate: 14_200_000, transfer: .hlg),
                         format: "MP4", width: 300, names: .below, video: true)
        #expect(badges(video) == ["H.264", "14.2 Mb/s", "UHD", "HLG", "25p"])
        #expect(video.factsLabel.stringValue == "1.1\u{00A0}GB")   // the rest is on the picture
        let small = card(FileFacts(width: 6000, height: 4000), format: "JPG", width: 100, names: .below)
        #expect(badges(small).isEmpty)
    }

    @Test func badgesAreNeutralAsTheGuideAsks() throws {
        let video = card(FileFacts(width: 3840, height: 2160, duration: 60, codec: "HEVC", fps: 25, transfer: .hlg),
                         format: "MOV", width: 300, names: .below, video: true)
        let badges = video.subviews.compactMap { $0 as? MediaBadge }
        let hlg = try #require(badges.first { $0.label == "HLG" }), uhd = try #require(badges.first { $0.label == "UHD" })
        #expect(hlg.layer?.backgroundColor == uhd.layer?.backgroundColor)
        #expect(hlg.layer?.borderWidth == 0)
    }

    @Test func aPhotoHasNoPathTooltip() {
        #expect(card(FileFacts(width: 6000, height: 4000), format: "JPG", width: 220, names: .below).toolTip == nil)
    }

    @Test func autoNamesShowABandOnHover() {
        let c = card(FileFacts(width: 6000, height: 4000, exposure: 1.0 / 250), format: "JPG", width: 140, names: .auto)
        #expect(c.nameLabel.isHidden)
        c.isHovered = true
        c.layoutSubtreeIfNeeded()
        #expect(!c.nameLabel.isHidden && !c.factsLabel.isHidden)
        #expect(c.nameLabel.frame.maxY <= c.pictureRect.maxY)   // over the picture, not under it
    }
}
