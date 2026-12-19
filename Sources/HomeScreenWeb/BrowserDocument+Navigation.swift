import AppKit
import WebKit

extension BrowserDocument {
    public enum Navigation: Equatable { case parent, openSelected }

    public var ownsInput: Bool {
        guard let web = webIfCreated, let view = web.window?.firstResponder as? NSView else { return false }
        return view === web || view.isDescendant(of: web)
    }

    /// Forward only window chrome keys. Editors and the sidebar keep their own behavior.
    /// Call for the currently presented grid, with the token supplied to its last reset.
    public func routeNavigation(_ event: NSEvent, place: Int, perform: (Navigation) -> Void) -> Bool {
        guard event.type == .keyDown, (123...126).contains(event.keyCode), !ownsInput,
              let web = webIfCreated, let window = web.window, window.isKeyWindow, window.attachedSheet == nil,
              (window.tabGroup?.selectedWindow ?? window) === window, !web.isHiddenOrHasHiddenAncestor else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty || flags == .shift || (flags == .command && event.keyCode >= 125) else { return false }
        let responder = window.firstResponder
        guard !(responder is NSTextInputClient), !(responder is NSSlider), !(responder is NSTableView),
              !(responder is NSPopUpButton), !(responder is NSSegmentedControl),
              !(responder is NSStepper), !(responder is WKWebView) else { return false }
        guard window.makeFirstResponder(web) else { return false }
        if flags == .command {
            if !event.isARepeat { perform(event.keyCode == 126 ? .parent : .openSelected) }
        } else {
            let key = ["ArrowLeft", "ArrowRight", "ArrowDown", "ArrowUp"][Int(event.keyCode) - 123]
            send("navigateGrid", ["key": key, "shiftKey": flags == .shift, "place": place])
        }
        return true
    }
}
