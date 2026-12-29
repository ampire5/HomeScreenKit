import Foundation
import HomeScreenModel

extension VideoCardScale {
    var detailed: Bool { width >= 400 }
    var badgeSize: CGFloat { width >= 620 ? 13 : detailed ? 12 : width >= 260 ? 11 : 10 }
    var inset: CGFloat { width >= 620 ? 15 : detailed ? 12 : width >= 260 ? 9 : 6 }
    var nameSize: CGFloat { width >= 620 ? 16 : detailed ? 14 : width >= 260 ? 13 : 12 }
    var timeSize: CGFloat { showsMetadata ? badgeSize + 1 : 11 }
}
