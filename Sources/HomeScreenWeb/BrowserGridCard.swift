import Foundation
import HomeScreenModel

/// Builds a grid item for the WebKit transport from the logical browser's card data.
public enum BrowserGridCard {
    public static func item(index: Int, entry: BrowserEntry, marks: BrowserCardMarks, isCollection: Bool,
                            imageSource: String?, noun: String = "photo") -> [String: Any] {
        var details = [String]()
        if isCollection, let subtitle = entry.subtitle, !subtitle.isEmpty { details.append(subtitle) }
        var state = entry.badge ?? ""
        if entry.isContainer {
            if let count = entry.summary?.photos ?? entry.count { details.append(count == 1 ? "1 \(noun)" : "\(count) \(noun)s") }
            if let count = entry.summary?.folders, count > 0 { details.append(count == 1 ? "1 folder" : "\(count) folders") }
            if let seen = entry.summary?.seen { details.append("\(seen) viewed") }
            if let problem = entry.summary?.problem { state = String(describing: problem) }
            else if let n = entry.summary?.new, n > 0 { state = "+\(n)" }
        } else if let width = entry.facts?.width, let height = entry.facts?.height { details.append("\(width) × \(height)") }
        if let bytes = entry.summary?.bytes ?? entry.size, bytes > 0 {
            details.append(bytes >= 1_048_576 ? String(format: "%.1f MB", Double(bytes) / 1_048_576) : "\(max(1, bytes / 1024)) KB")
        }
        if entry.isDimmed { state = "Unavailable" }
        return ["identity": String(entry.id.hashValue), "i": index, "name": entry.name, "folder": !isCollection && entry.isContainer, "dimmed": entry.isDimmed, "unavailable": marks.unavailable, "detail": details.joined(separator: " · "),
                "selected": marks.selected, "last": marks.lastOpened, "unseen": marks.unseen, "paired": marks.paired,
                "progress": entry.summary?.viewed ?? entry.progress ?? 0, "state": state, "src": imageSource ?? ""]
    }
}
