import AppKit

/// One tracking area on the actual grip. An enclosing scroll view or viewer may
/// cover both sides of it, so leaving must explicitly retire our cursor.
@MainActor public final class MissionResizeCursor: NSResponder {
    private weak var grip: NSView?
    private let shape: NSCursor
    private var dragging = false
    private var ownsCursor = false

    public init(grip: NSView, cursor: NSCursor) {
        self.grip = grip
        // With unclipped AppKit views visibleRect can span the entire window.
        grip.clipsToBounds = true
        shape = cursor
        super.init()
        grip.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.inVisibleRect, .activeInKeyWindow, .cursorUpdate, .mouseEnteredAndExited, .mouseMoved],
            owner: self))
        NotificationCenter.default.addObserver(self, selector: #selector(resigned(_:)),
                                               name: NSWindow.didResignKeyNotification, object: nil)
    }
    public required init?(coder: NSCoder) { nil }

    @objc private func resigned(_ note: Notification) {
        if let window = note.object as? NSWindow, window === grip?.window { cancel() }
    }

    private func update(_ event: NSEvent) {
        guard let grip, !grip.isHiddenOrHasHiddenAncestor, let window = grip.window,
              event.window === window, window.isKeyWindow,
              dragging || grip.bounds.intersection(grip.visibleRect).contains(grip.convert(event.locationInWindow, from: nil))
        else { releaseCursor(); return }
        if NSCursor.current !== shape { shape.set() }
        ownsCursor = true
    }
    private func releaseCursor() {
        if ownsCursor && NSCursor.current === shape { NSCursor.arrow.set() }
        ownsCursor = false
    }
    public func begin(_ event: NSEvent) { dragging = true; update(event) }
    public func end(_ event: NSEvent) { dragging = false; update(event) }
    public func cancel() { dragging = false; releaseCursor() }
    public override func mouseEntered(with event: NSEvent) { update(event) }
    public override func cursorUpdate(with event: NSEvent) { update(event) }
    public override func mouseMoved(with event: NSEvent) { update(event) }
    public override func mouseExited(with event: NSEvent) {
        if !dragging { releaseCursor() }
    }
}
