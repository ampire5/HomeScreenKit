import Foundation
import Testing
import HomeScreenModel
@testable import GridMetal

struct GridInteractionTests {
    @Test func finiteHoverAndNewCardReset() {
        var hover = GridHover()
        let edge = CGPoint(x: 1, y: 0)
        let entered = hover.move(to: "A", position: edge, animated: true, now: 1)
        #expect(entered)
        #expect(hover.value(at: 1).position == CGPoint(x: 0.5, y: 0.5))
        #expect(hover.value(at: 1.1).animating)
        #expect(hover.value(at: 1.2).position == edge)
        #expect(!hover.value(at: 1.2).animating)
        let unchanged = !hover.move(to: "A", position: edge, animated: true, now: 2)
        #expect(unchanged)
        let switched = hover.move(to: "B", position: edge, animated: false, now: 3)
        #expect(switched)
        #expect(!hover.value(at: 3).animating)
        #expect(hover.value(at: 3).amount == 0)
    }

    @Test func arrowNavigationAcrossSections() {
        let grid = FolderGridLayout(viewportSize: CGSize(width: 800, height: 600),
            totalCount: 20, folderCount: 5, folded: false, preferences: .init(square: true))
        let left = grid.pad + 1
        #expect(grid.destination(from: 4, moving: .down, midpoint: left) { _ in true } == 5)
        #expect(grid.destination(from: 5, moving: .up, midpoint: left) { _ in true } == 4)
        #expect(grid.destination(from: 5, moving: .right, midpoint: left) { $0 != 6 } == 7)
        #expect(grid.destination(from: 0, moving: .left, midpoint: left) { _ in true } == nil)
    }

    @Test func coverEdgesAndFit() {
        func make(_ cover: Bool) -> GridCell {
            GridCell(key: "a", rect: CGRect(x: 0, y: 0, width: 100, height: 100), caption: .zero,
                     title: "A", selected: false, folder: false, cover: cover)
        }
        var card = make(true)
        let wide = CGRect(x: 0, y: 0, width: 300, height: 150)
        #expect(card.textureRegion(imageAspect: 2, destination: wide) == SIMD4<Float>(0, 0, 1, 1))
        #expect(card.textureRegion(imageAspect: 1, destination: wide) == SIMD4<Float>(0, 0.25, 1, 0.5))
        #expect(make(false).textureRegion(imageAspect: 1, destination: wide) == SIMD4<Float>(-0.5, 0, 2, 1))
        #expect(card.textureRegion(imageAspect: 2) == SIMD4<Float>(0.25, 0, 0.5, 1))
        card.hoverAmount = 1
        card.cropAnchor = CGPoint(x: 1, y: 1)
        let right = card.textureRegion(imageAspect: 2)
        let bottom = card.textureRegion(imageAspect: 0.5)
        #expect(right.x + right.z == 1)
        #expect(bottom.y + bottom.w == 1)
        card.cropAnchor = .zero
        #expect(card.textureRegion(imageAspect: 2).x == 0)
        #expect(card.textureRegion(imageAspect: 0.5).y == 0)
        var fit = make(false)
        fit.hoverAmount = 1
        #expect(fit.textureRegion(imageAspect: 2) == SIMD4<Float>(0, -0.5, 1, 2))
    }
}
