import Foundation

enum BrowserPage {
    static func html(
        startFragment: String,
        itemName: String,
        itemsName: String,
        globalSearchName: String?,
        bridgeName: String = "pilot",
        assets: [String: String] = [:]
    ) -> String {
        let item = escapeHTML(itemName)
        let items = escapeHTML(itemsName)
        let bridge = escapeHTML(bridgeName)
        let searchAttribute = globalSearchName.map { " data-global-search=\"\(escapeHTML($0))\"" } ?? ""
        return #"""
<!doctype html>
<html lang="en">
<head>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src home-window:; base-uri 'none'; form-action 'none'">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<style id="gridStyle">\#(assets["grid.css"] ?? gridCSS)</style>
</head>
<body data-item-name="\#(item)" data-items-name="\#(items)" data-bridge-name="\#(bridge)"\#(searchAttribute)>
\#(assets["grid.html"] ?? gridHTML)\#(startFragment)
<script>window.addEventListener('error', event=>{window.err=event.message+' '+event.lineno})</script>
<script>
\#(assets["grid.js"] ?? gridJS)</script>
</body>
</html>
"""#
    }

    static let gridCSS = String(decoding: PackageResources.grid_css, as: UTF8.self)
    static let gridHTML = String(decoding: PackageResources.grid_html, as: UTF8.self)
    static let gridJS = String(decoding: PackageResources.grid_js, as: UTF8.self)

    private static func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
