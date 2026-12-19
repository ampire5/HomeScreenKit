import AppKit
import Testing
import WebKit
@testable import HomeScreenWeb

@MainActor struct BrowserDocumentLifetimeTests {
    @Test func nativeUseAndTeardownAvoidWebViewCreation() {
        _ = NSApplication.shared
        let document = BrowserDocument()
        document.images.retain([1], visible: 1)
        document.images.jpeg(Data([1,2,3]), at: 1)
        #expect(document.images.count == 1)
        #expect(!document.ownsInput)
        #expect(document.webIfCreated == nil)
        document.stop()
        #expect(document.webIfCreated == nil)
    }

    @Test func collectionReusesSingleWebView() {
        _ = NSApplication.shared
        let document = BrowserDocument()
        let first = document.web
        #expect(first === document.webIfCreated)
        #expect(first === document.web)
        document.stop()
        #expect(first.navigationDelegate == nil)
    }
}
