import AppKit
import WebKit

/// Hosts a local browser page. The caller owns its placement and presentation.
@MainActor public final class BrowserDocument: NSObject, WKNavigationDelegate {
    public private(set) var webIfCreated: WKWebView?
    public var web: WKWebView {
        if let webIfCreated { return webIfCreated }
        let view = makeWebView()
        webIfCreated = view
        return view
    }
    public let images = BrowserImageStore()
    public var receive: (([String: Any]) -> Any?)?
    public var onReady: (() -> Void)?
    public var onTermination: (() -> Void)?
    public var onFailure: (() -> Void)?

    private let startFragment: String
    private let itemName: String
    private let itemsName: String
    private let globalSearchName: String?
    private let messages = BrowserMessages()
    private var bridgeName: String?
    private var navigation: WKNavigation?
    private var allowsInitialNavigation = false
    private var ready = false
    private var stopped = false

    public init(startFragment: String = "", itemName: String = "file", itemsName: String = "files",
                globalSearchName: String? = nil) {
        self.startFragment = startFragment
        self.itemName = itemName
        self.itemsName = itemsName
        self.globalSearchName = globalSearchName

        super.init()
        messages.owner = self
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(images, forURLScheme: BrowserImageStore.scheme)
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        web.appearance = NSAppearance(named: .darkAqua)
        web.underPageBackgroundColor = NSColor(srgbRed: 0.078, green: 0.082, blue: 0.098, alpha: 1)
        web.allowsLinkPreview = false
        return web
    }

    #if DEBUG
    private var live: BrowserLiveUI?
    private var pendingReload = false
    private var pendingStyles = false
    private var paused = false
    public var onLiveReload: (() -> Void)?

    public func enableLiveUI(_ session: BrowserLiveUI) {
        guard !stopped else { return }
        live?.detach(self)
        live = session
        web.isInspectable = true
        session.attach(self)
    }

    public func pauseLiveUI(_ pause: Bool) {
        paused = pause
        if !pause { flushLiveChanges() }
    }

    func liveUpdate(stylesOnly: Bool) {
        guard !stopped, bridgeName != nil else { return }
        if stylesOnly { pendingStyles = true } else { pendingReload = true }
        flushLiveChanges()
    }

    private func flushLiveChanges() {
        guard !paused, ready, let live, let bridgeName else { return }
        if pendingReload {
            onLiveReload?()
            load()
        } else if pendingStyles {
            pendingStyles = false
            let styles = ["gridStyle": live.files["grid.css"] ?? "", "startStyle": live.files["start.css"]]
                .compactMapValues { $0 }
            web.callAsyncJavaScript("""
                if (document.body?.dataset.bridgeName !== token) return;
                for (const [id, css] of Object.entries(styles)) {
                    const node = document.getElementById(id);
                    if (node && node.textContent !== css) node.textContent = css;
                }
                """, arguments: ["styles": styles, "token": bridgeName], in: nil, in: .page, completionHandler: nil)
        }
    }
    #endif

    public func load() {
        guard !stopped else { return }
        retireLoad()
        web.stopLoading()

        // Each document captures a different handler name, including when a load
        // replaces a page whose messages are still in flight.
        let name = "pilot_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        bridgeName = name
        web.configuration.userContentController.addScriptMessageHandler(messages, contentWorld: .page, name: name)
        var fragment = startFragment
        var assets: [String: String] = [:]
        #if DEBUG
        pendingReload = false
        pendingStyles = false
        if let live {
            fragment = live.fragment(startFragment)
            assets = live.files
        }
        #endif
        let html = BrowserPage.html(startFragment: fragment, itemName: itemName, itemsName: itemsName,
                                    globalSearchName: globalSearchName, bridgeName: name, assets: assets)
        allowsInitialNavigation = true
        navigation = web.loadHTMLString(html, baseURL: nil)
        if navigation == nil {
            retireLoad()
            onFailure?()
        }
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        #if DEBUG
        live?.detach(self)
        live = nil
        onLiveReload = nil
        #endif
        retireLoad()
        webIfCreated?.stopLoading()
        webIfCreated?.navigationDelegate = nil
        messages.owner = nil
        receive = nil
        onReady = nil
        onTermination = nil
        onFailure = nil
    }

    public func send(_ method: String, _ value: Any, completion: ((Bool) -> Void)? = nil) {
        guard ready, let name = bridgeName else {
            completion?(false)
            return
        }
        let script = """
        if (document.body?.dataset.bridgeName !== bridgeName) throw new Error('Inactive document');
        window.pilot[method](value);
        """
        web.callAsyncJavaScript(script, arguments: ["bridgeName": name, "method": method, "value": value],
                                in: nil, in: .page) { [weak self] result in
            guard self?.bridgeName == name, case .success = result else {
                completion?(false)
                return
            }
            completion?(true)
        }
    }

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard webView === web, allowsInitialNavigation, action.navigationType == .other,
              action.request.url?.absoluteString == "about:blank", action.targetFrame?.isMainFrame == true else {
            decisionHandler(.cancel)
            return
        }
        allowsInitialNavigation = false
        decisionHandler(.allow)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === web, let navigation, navigation === self.navigation, !ready else { return }
        allowsInitialNavigation = false
        ready = true
        #if DEBUG
        flushLiveChanges()
        guard ready else { return }
        #endif
        onReady?()
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web, bridgeName != nil else { return }
        retireLoad()
        onTermination?()
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(webView, navigation: navigation)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(webView, navigation: navigation)
    }

    private func failed(_ webView: WKWebView, navigation: WKNavigation?) {
        guard webView === web, let navigation, navigation === self.navigation else { return }
        retireLoad()
        onFailure?()
    }

    private func retireLoad() {
        ready = false
        allowsInitialNavigation = false
        navigation = nil
        guard let name = bridgeName else { return }
        bridgeName = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: name, contentWorld: .page)
    }

    fileprivate func reply(to message: WKScriptMessage, using replyHandler: (Any?, String?) -> Void) {
        guard ready, message.name == bridgeName, message.webView === web, message.frameInfo.isMainFrame,
              let data = message.body as? [String: Any] else {
            replyHandler(nil, "Inactive document")
            return
        }
        replyHandler(receive?(data) ?? NSNull(), nil)
    }
}

@MainActor private final class BrowserMessages: NSObject, WKScriptMessageHandlerWithReply {
    weak var owner: BrowserDocument?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard let owner else {
            replyHandler(nil, "Inactive document")
            return
        }
        owner.reply(to: message, using: replyHandler)
    }
}
