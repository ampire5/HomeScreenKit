import AppKit
import HomeScreenModel
import HomeScreenWeb
import Testing
import WebKit

@MainActor @Suite struct BrowserFolderLayoutTests {
    @Test func mixedSectionsSwitchInPlaceAndKeepIndependentSizes() async throws {
        _ = NSApplication.shared
        let page = BrowserDocument()
        page.web.frame = CGRect(x: 0, y: 0, width: 1100, height: 720)
        defer { page.stop() }
        var ready = false
        page.onReady = { ready = true }
        page.load()
        let stop = ContinuousClock.now + .seconds(8)
        while !ready && ContinuousClock.now < stop { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ready)
        var options = BrowserGridAppearance(style: .aspect, names: .below, metadata: true)
        let initial: [String: Any] = ["gen": 3, "place": 1, "folders": 101, "total": 1301,
            "surface": "folder", "selection": 2, "title": "Mixed", "options": options.message]
        _ = try await page.web.callAsyncJavaScript("pilot.reset(data);layout();render();window.sampleWidth=photoLayout.width;window.sampleCard=cards.get(2).card",
                                              arguments: ["data": initial], in: nil, contentWorld: .page)
        for style in [CardStyle.cards, .list, .posters] {
            options.folderStyle = style
            let result: Any? = try await page.web.callAsyncJavaScript("""
                pilot.appearance({options:data, sort:'name', ascending:true});
                layout();
                render();
                if(folderCards.dataset.style!==data.folderStyle || active!==2 || cards.get(2)?.card!==window.sampleCard)
                    return 'identity';
                if(photoLayout.width!==window.sampleWidth || photoLayout.media!==photoLayout.width/1.5)
                    return 'photo layout';
                if(data.folderStyle==='list' && folderLayout.columns!==1) return 'list';
                if(position(100).y+folderLayout.row>position(101).y) return 'overlap';
                if(gridKeyboardDestination(100,'ArrowDown',0)<101) return 'section crossing';
                pilot.scrollTo(.6);
                viewport.scrollTop = .8 * (viewport.scrollHeight - viewport.clientHeight);
                viewport.dispatchEvent(new Event('scroll'));
                await Promise.resolve();
                if (lastTop !== viewport.scrollTop || frameRequest !== 0) return 'deferred jump';
                if(cards.size>maxRange || first<101) return 'viewport';
                pilot.scrollTo(0);render();window.sampleCard=cards.get(2).card;
                return 'ok'
                """, arguments: ["data": options.message], in: nil, contentWorld: .page)
            #expect(result as? String == "ok")
        }
        let resized = try await page.web.evaluateJavaScript("""
            (() => {
                const change = value => {
                    syncSizes({photo:177,linked:false,folder:value});
                    layout();
                    return folderLayout.width;
                };
                const a=change(110), b=change(310);
                return a < b && photoLayout.width===window.sampleWidth;
            })()
            """)
        #expect(resized as? Bool == true)
    }
}
