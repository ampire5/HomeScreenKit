/// Share click semantics with hosts that have no AppKit grid. A double click selects
/// before opening. Modified activation leaves the current selection intact.
public struct BrowserCardCommand {
    public let selection: BrowserCollection.SelectionAction?
    public let open: HomeClick?

    public init(multiple: Bool, middle: Bool, command: Bool, shift: Bool,
                double: Bool, otherModifiers: Bool = false) {
        if multiple && !middle && !double && !otherModifiers && (command || shift) {
            selection = shift ? (command ? .extendingRange : .range) : .toggle
            open = nil
        } else if middle || command || shift {
            selection = nil
            open = HomeClick.from(shift: shift, command: command, middle: middle, supportsTabs: true)
        } else {
            selection = .single
            open = double ? .open : nil
        }
    }
}
