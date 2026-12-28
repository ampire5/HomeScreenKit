# HomeScreenKit architecture

Current package map; update with changes to ownership, targets or the HomeSource contract. `Package.swift` is the
authority for dependencies. Applications supply media/filesystem policy; this package supplies reusable UI and models.

## Targets and responsibilities

| Target | Role | Entry points |
|---|---|---|
| HomeEverything | Optional indexed folder lookup for both hosts | `Sources/HomeEverything/IndexedFolderSearch.swift` |
| GridMetal | Immutable grid frames, Metal texture cache and transitions | `Sources/GridMetal/GridAtlas.swift`, `GridTransition.swift` |
| HomeScreenModel | Browser entries, locations, sort/filter/history and layout rules | `Sources/HomeScreenModel/BrowserEntry.swift`, `Sources/HomeScreenModel/BrowserHistory.swift` |
| HomeScreenKit | Home/sidebar/browser UI, cards and source contract | `Sources/HomeScreenKit/HomeSource.swift`, `Sources/HomeScreenKit/HomeView.swift`, `Sources/HomeScreenKit/HomeBrowserView.swift` |
| HomeChrome | Shared glass, palette, icons and chrome | `Sources/HomeChrome` |
| FilmstripModel | Layout, scroll, hit and resize policies | `Sources/FilmstripModel` |
| Filmstrip | Strip views and reveal/presentation | `Sources/Filmstrip/FilmstripView.swift`, `Sources/Filmstrip/FilmstripRowsView.swift` |
| SlotModel | Slot/tab geometry, state and timing | `Sources/SlotModel` |
| SlotChrome | Slot capsule UI | `Sources/SlotChrome/SlotCapsuleView.swift` |
| Slots | Slot view/controller lifecycle | `Sources/Slots/SlotsController.swift` |

HomeScreenKit depends on HomeScreenModel, HomeChrome and GridMetal. Filmstrip depends on FilmstripModel/HomeChrome;
Slots depends on SlotModel/SlotChrome/HomeChrome. Models do not depend on the applications. The demo executable
exercises the package with synthetic data.

## Integration and ownership

A host can import only `HomeScreenModel` and retain one `BrowserTab` per logical browser.
Pass it to HomeView when using AppKit. A tab has one active image provider and listing consumer.
BrowserTabTests, BrowserListingLoaderTests and BrowserImageDemandTests run without a window.

For a grid-only host call BrowserTab.open with a BrowserListingSource, a location and
BrowserCollection.Options(fileNoun: "clip"). On change, read listingStatus and the installed
collection. The subscription starts before cache delivery. BrowserTab+Listing handles
cached verification, order changes and errors. A failed relist retains a complete snapshot.
The AppKit host uses the same subscribe and receive paths with its own presentation callbacks.
BrowserTab.cards stores review marks, facts, summaries and decoder availability. The host
owns unreadable-file observation. A custom native renderer can share BrowserGridBridge
for bounded resident identity tracking, and BrowserImageStore for revision-tagged JPEG
bytes. A grid retains one active viewport and validates each incoming generation and
sequence. BrowserGridBridgeTests cover stale requests, bounds and repeated large-list
scrolls. BrowserImageStoreTests cover priority eviction, resident bytes and revisions.
BrowserGridAppearance carries shape, name placement, metadata visibility and folder
style. Persistence belongs to the host.
BrowserCardCommand resolves pointer modifiers. BrowserCollection.visibleStart excludes
folded folders from selection and bulk commands. BrowserTab.perform validates the active
phase, location and entry again after a selection callback. BrowserTab.rearrange submits
a filter or sort to the current subscription. BrowserHistory stores the optional anchor
with its existing bounded per-location memory.
BrowserCollection.updateLastViewed resolves all aliases and ignores older history replies.
The native grid can explicitly supply its layout offset when using the same collection.

- Implement `BrowserListingSource` to supply direct streams, cached snapshots and child folders.
  `tab.listings` chooses the direct or recursive stream, excludes direct snapshots from recursive
  walks, cancels superseded subscriptions and suppresses their late results and completion.
  A complete snapshot can be followed by live updates. The provider handles I/O and watches.
- BrowserTab+Rename resolves the visible selection and validates its revision before
  asking the host to rename. A result from a closed or replaced listing is discarded,
  including a return to the same location. Hosts can use presentPilotRename to update
  the listing without a native grid. See BrowserTabRenameTests. MissionNavigationBar
  accepts history, sidebar visibility, crumbs, filter and a command callback directly.
  Set siblingFolders before supplying crumbs to enable a separate chevron before
  each folder. MissionSiblingMenu requests the parent only when opened and builds
  large submenus on demand. Closing cancels the request. Changing the path or
  calling cancelSiblingMenu on hide also revokes selection. See MissionSiblingMenuTests.
  Hosts can set showsGridControls to false for embedded tool pages. Back and Forward
  stay available. Collection titles, nouns, sort keys and empty hints belong to the host.

- Call `tab.requestImages` with visible IDs first and a trailing margin. `tab.images.deliver`
  receives deduplicated IDs, the visible count, photo width and cover width. The empty request
  cancels outstanding demand. The host chooses the media decoder and cache policy.
- Report scroll position with `rememberViewport`. Transition to `.parked` for temporary
  occlusion or `.hidden` when switching to a viewer. Both preserve the collection, anchor
  and subscription, release image demand and wait for a fresh viewport on return to `.visible`.
  Transition to `.closed` once to cancel listing, pending order publication and sidebar work.
- BrowserTab.navigate records the current selection and viewport offset for Back, Forward and
  Up. The host resolves the parent location and applies Arrival when loading the destination.
  The source-specific Back fallback stays in HomeBrowserView. See BrowserTabTests for view-independent command coverage.
- Reset the collection on navigation, set its order,
  accept listing updates and submit ordering with source options. Above the inline threshold
  one sort builds the filtered entries, date groups and ID/URL indexes off the main actor.
  Only the latest pending job is retained. Navigation, filter and order changes invalidate
  obsolete results. Install the snapshot and reconcile selection by stable ID.
- Supply direct children via `folders`. Call `follow` on navigation and `listingComplete`
  when the displayed listing arrives. Ancestor reads run serially and a later follow supersedes
  them. Expanding another branch leaves the collection intact. Read presentation windows on
  change and route destinations returned by `perform` through host commands.
- The application provides media, persistence and window management. Views own focus, viewport
  geometry and presentation. Each host chooses its own rendering and transport.

`HomeSource` is a main-actor, class-bound protocol. The application retains its source; HomeView/HomeBrowserView
hold it weakly. A source produces streamed listings, pictures, menus, open/rename/trash actions and persisted sort
choices. BrowserCollection owns selection and history. HomeBrowserView owns visible cards and layout and presents changes delivered by BrowserTab.subscribe.
It delegates actual filesystem/media operations to the source. `HomeView` composes browser/sidebar and inspector
integration. A host can supply a retained AppKit page in `HomeSourceInfo.page`, including a hosted SwiftUI view.
The browser hides the page on navigation and shows the same view on return. A page with ongoing work can use
AppKit visibility callbacks to pause and resume it. Search configuration and result actions belong to the host.
Filmstrip and slot hosts supply their own items and callbacks; they do not create an app media cache.

A host preparing a first return can provide an in-memory grid source through `initialToolbarSource(for:)` and
transfer that detached browser once through `takePreparedBrowser()`. Preparing the toolbar does not navigate.
A Home view that adopts the browser also adopts its BrowserTab and starts its sidebar request when attached to a window.
When the host supplies a tab, collection or sidebar explicitly, the Home view uses that state.

Each browser owns its native toolbar and retains the items it has displayed. Before the window takes the toolbar,
navigation updates item state without creating controls. The delegate supplies only the active items, then inserts
newly needed ones in browser order. A host that supplies a start-page action gets the house button. Separate
toolbar identifiers keep AppKit from broadcasting one window's item insertions to another. The browser also creates
its path control, status bar, progress detail, empty state and error presentation on demand.

Hosts supply a Favorites source and an ordered sidebar section from the same saved folders. HomeScreenKit
handles branch selection, drag and menu reordering, and discards replies from superseded sidebar reloads.
When the section changes while the Favorites source is open, HomeView reloads its cards. HomeFavorites
formats duplicate names using mounted volume roots, with a path fallback for offline volumes. The source's
cards request the hosts' folder covers and use a centered folder name while a cover is unavailable.

A folder can opt into HomeSource's recursive listing. HomeBrowserView owns the toolbar toggle and cancels the
current stream when the mode changes. It skips the direct listing cache and leaves sidebar children to the direct
folder source. The hosts persist successful walks in their SQLite catalogs using relative-path snapshots.
The mode starts off for new navigation and sessions. File View tabs retain it in memory.

BrowserSelection.Bookmark stores the primary ID, selected IDs and range anchor.
BrowserCollection intersects the bookmark with each incoming prefix. The first
explicit selection supersedes a pending restore, even if it reselects the same ID.
Only the host persists a bookmark.
See BrowserSelectionTests.resumeRangeAcrossPartialListingsUnlessUserSelects.

MissionNavigationBar displays the existing ThumbsProgressPanel on demand.
The host supplies current progress and actions, and closes the popover on hide
or location change. See MissionProgressTests.

A host changing presentation can use HomeBrowserView.resumeFolder to resume a live
folder history, primary selection, anchor and supported recursion. The browser
installs the supplied filter before it subscribes to the listing. Normal navigation
clears the filter. See HomeBrowserFilterTests.liveFolderHandoffFiltersFirstListingAndResetsOnMove.

Apps can opt into multiple card selection through `HomeBrowserView.allowsMultipleSelection`.
BrowserSelection resolves toggles and ranges. The browser maps clicks and context menus to selection actions. The app reads
`selectedEntries` in listing order. Existing card commands still receive the card they were opened on.

Set `usesPreviewTabs` before enabling tabs to mount MissionTabStrip. FilePreviewTabs maps stable session UUIDs
to local chip IDs, keeps up to 16 existing posters of at most 2 MiB each and never opens a background folder.
FileTabSession decodes older snapshots without pinnedIDs. addSavedPins leaves the active browser alone.
FilePreviewTabsTests checks pin persistence, close protection and background restore.

With `HomeBrowserView.usesMetalPosters`, PosterPlane renders visible PhotoCard pictures into one transparent
IOSurface using GridAtlas. The document scrolls it with the native cards, which keep focus and decorations.
Each new picture has a fresh texture revision. One preparation and one queued invalidation bound work. Hiding
cancels preparation and clears the atlas. The native pictures stay in place until GPU completion and on
failure or when a surface would exceed 64 MiB. No display link runs for the poster plane.

With `HomeView.fileTabsEnabled`, `HomeFileTabs` keeps the navigation, selection and scroll for each folder tab
while the same `HomeBrowserView` renders the selected tab or the current app source. A tab switch uses the
browser's listing cancellation and generation guards. The sidebar's Open in New Tab command uses these tabs
or asks the host to open a native window tab. The host owns the lifetime of the versioned
`FileTabSession` snapshot and associates media opens with a tab ID when it wants to return to that tab.
With tabs enabled, the browser’s grid viewport starts below the strip. Document coordinates exclude the strip
and toolbar, while saved session anchors retain their existing offset convention. The sidebar starts below the
toolbar alongside the tabs. Tab controls retain their identity across location and order changes. Overflow keeps
the selected tab in view and offers all tabs through a native menu.

Hosts opt in to a transient folder search with `HomeView.sidebarSearchEnabled`.
`HomeSidebar` saves focus and position, with results separate from the current browser location.
`SidebarTree.findFolders` searches a snapshot of loaded branches off the main actor. Shift-/
can instead call the host's `sidebarGlobalSearch`. New input, parking, hiding and dismissal
cancel outstanding results. Hosts that intercept typing call `handleSidebarSearchKey` before
type select. Hosts using `HomeView.pilotSearchFolders` can order local results by rank, name,
or parent path and filename. The tree keeps the best matches in that order within the result limit.
The optional HomeEverything product depends on HomeScreenModel and EverythingMac’s EverythingCore
and EverythingSearchUI. Supply IndexedFolderSearch.folders via HomeView.sidebarIndexedFolders or
HomeSidebar.indexedFolders to receive indexed sizes. Everything sorts before paging. Resolve one page
using an MNT_NOWAIT snapshot and the most specific mapping. The sidebar shows up to 100 unique paths,
keeps an explicit keyboard choice on reordering and marks missing byte counts with a dash in Size order.
Local branch search never connects to the index.
See `IndexedFolderTests`, `SidebarFolderMatchesTests` and `SidebarFolderSearchTests`.

An opt-in external presentation can consume the ordered folder listing from
`HomeBrowserView.pilotEntries` and report a viewport through `pilotWindow` and
`pilotReportScroll`. The app owns the renderer and transport. The kit keeps selection,
history, filters and request order. Parking cancels image demand and clears the live IDs.
The ordinary grid resumes from the visible anchor when the host turns off the pilot.
For a single renameable selection, onPilotRename supplies the entry, index and UTF-16
selection length. commitPilotRename validates the entry ID and pilotSelectionRevision
before asking the source to rename it. The editor remains in the host presentation.
See HomeBrowserRenameTests for selection changes while editing.
A host can opt a bounded set of collection sources in via pilotSourceIDs. Empty by default, this
keeps other application pages native. The separate pilotPlaces flag opts in the Places grid. pilotDateSections and pilotSortKeys expose the browser's
existing group lengths and allowed sort fields. The pilot and native card menu use the same actions.
`HomeView.pilotSidebarRows` slices the same tree as the native sidebar. While covered, the
native sidebar stops updating row views. A host can read the existing section roots via
`pilotStartRoots()` even for collapsed sections, and get the ancestor chain of the top visible
row via `pilotSidebarAncestors(of:)` without changing the open browser location. See `HomeBrowserPilotTests` and `HomeSidebarTests`.

For native window tabs, retain a MissionTabHost and call MissionTabStrip.refresh(host:)
when the group or its previews change. The strip observes the native tab group and
asks the host to schedule refreshes. It holds the host weakly between drags. A drag
retains its source host and window controller through completion. Only hosts with
the same non-nil dragDomain can exchange tabs. The application validates IDs and
owns window operations. MissionTabMount reserves the strip's height while the
host moves the retained strip between views. See MissionTabHostTests.

Hosts can reserve the top of the split panes with `HomeView(source:tabStripHeight:)`.
`setTabStripHeight` adjusts the existing pane constraints and inspector inset.
`pilotSelectionRevision` lets asynchronous commands reject a changed selection.
MissionResizeCursor tracks a clipped resize edge in the key window. The strip
uses its full 8 pt bottom margin as a hit target and shows a centered grip that highlights
on hover or drag. Leaving or losing key status retires the resize cursor. The edge is
excluded from both AppKit window dragging (mouseDownCanMoveWindow) and host title actions. A double-click or
the edge's keyboard activation toggles compact and last expanded height.

MissionTabStrip uses the host's backdrop and retained artwork with a dark caption
gradient. Its 242 pt nominal card width depends only on available horizontal space.
Card height defaults to 72 pt and ranges from 28 to 168 pt plus 18 pt of strip margins; the compact end
shows titles and controls, with artwork fading in as height increases. PhotoContext
centers the current image with aspect fit and dims the optional adjacent images.
The title stays at the lower edge across aspect changes. Folder mosaics keep their
full-bleed layout and a single portrait fits in the center. The flipped document tracks the top of
the clip view. The host frame, strip layout and artwork update in one transaction
with implicit actions disabled. The scrolling offset and
artwork identity remain stable during vertical resizing. Vertical wheel and trackpad input over the strip scroll the
tabs horizontally, using point deltas or the native scroll view line distance. Horizontal input keeps its direction. The edge records absolute
screen-space pointer travel even when the fullscreen host moves, queues only the latest height for a view-bound display link, pauses
when no motion is pending, and invalidates the link on end/cancel. The local
`displayedHeight` is authoritative for intrinsic size and container layout while
resizing. UserDefaults and a shared tab refresh are committed after release or a
cancelled gesture. Preview/model updates arriving in the meantime apply afterwards.
MissionTabHostTests cover stable IDs, widths, compact controls and deferred updates;
Loupe's MissionTabStripTests and real-window resize workload cover the edge and
mount. AppKit
periodic drag updates scroll the strip near its edges while dragging. A valid
drop uses the same pinned boundary for the marker and the final insertion.
MissionTabHostTests cover stable IDs and retained controls.
The tab context menu addresses the clicked ID without selecting it. Before
dispatching pin, detach or close it rechecks host identity, pin state and
membership. The last tab cannot detach or close through the menu.

The file search field returns focus through filterReturnView on Escape. Tree
search moves to results on Down and restores the previous viewport when closed.
Control-click is a context action in the grid and the tree.

`MissionNavigationBar` uses browser history, the shared filter delegate and the current breadcrumb
locations while the host hides its toolbar. The host can request the same sibling
menu for the current folder without maintaining a second path or loader. The host supplies sidebar visibility and
name filter availability.
The header offers recursion only for supported folders. HomeViewTests exercises the
direct header and the handoff back to native controls. The sidebar retains a suspended query, scroll offset
and field selection while hidden and cancels outstanding search work.
With `HomeBrowserView.showsFolderSectionControls`, `FileViewControls` stays outside the folder
scroll view and wraps at narrow widths. Shape, names and card style use the browser's actions.
The browser passes the data visibility flag to live cards. See `FileViewControlsTests`,
`FileViewCardAppearanceTests` and `FileViewPreviewTests` for component renders at two widths.

`GridHeader` stays above the cards of a mixed
folder. A collapsed leading run shifts grid slots relative to listing indices. Selection commands
exclude hidden folders. The browser keeps anchors for collapse and section jumps without another
listing. `selectedCardPicture` and `onSelectedCardPicture` expose only pictures already supplied to a
live card. See `HomeBrowserGridTests` and `MixedFolderWindowTests`.

A native host with its own grid may present `HomeSidebar` directly. Install the current
`SidebarNavigation.presentation`, enable search consistently with the model, forward disclosure and
section callbacks to `SidebarNavigation`, and route destination and stable row menu callbacks through
the host. Retain the same view across visibility changes. Call `suspendPresentation()` before
hiding and `resumePresentation()` after revealing to preserve its viewport and search focus.
Hosts can provide `onPresentSources` for their own source picker, and opt into search ordering
with `searchSortEnabled` and `sortedGlobalSearch`. Local matches retain their branch scope;
indexed queries receive the selected field and direction.
The sidebar keeps the complete logical tree for navigation and reuses row views within the visible range.
It builds the rendered rows, their branch identities and the followed row together when the tree changes.
Scroll geometry uses the uniform row height and does not depend on offscreen views. Visible rows expose opening,
disclosure and context menu actions through AppKit accessibility. The current location remains marked while
keyboard focus moves through the tree. The sidebar width limits the displayed indentation. File URLs already
in standard form bypass Foundation's reachability checks when comparing locations or looking up unreadable files.

Flow: source location → BrowserListingLoader → BrowserCollection → layout → visible cards → source image requests →
`setImage` delivery. Card reuse and visibility determine picture demand, not the size of the whole collection.
Each live card exposes its title, selection and opening action through AppKit accessibility. Cards kept in the hidden
reuse pool expose no actions. The accessibility action uses the same activation as a double-click.
When Date orders folders, all card styles show the entry's sorting date instead of the contents' date span;
summary delivery and card reuse preserve that choice. Other sorts retain the contents' dates and histogram.
A card selection and a hover are distinct events; inspector consumers must follow the intended selection contract.

## Concurrency and lifetime

The package uses Swift 6 language mode with compiler-checked concurrency and no default global-actor isolation.
View mutations and shared prebuilt `ChromeGlyph` values are main-actor work. `Icons.set` and Lucide's font/image
caches use locks so image rendering remains callable from background work; cached font access never escapes
the lock, and font construction returns a fresh caller-owned font. KVO callbacks read split items through their
main-actor view owner; window notifications extract the actor-owned window before entering main-actor work.
The browser cancels old listing/order/loading work and uses a generation check
when navigating; sources must likewise stop obsolete reads and watchers. A stream may deliver an answer after
cancellation, so publishing must remain generation-bound. Source I/O/thumbnail decoding belongs off the main actor.
The package's motion/reveal work must stop at rest and honor visibility; do not add perpetual polling to cards.
Slots keep content ownership distinct from reveal and placement. Reusing hidden pages is preferable to rebuilding.
The app disables `SlotsController.isEnabled` while a browser covers the player. This suspends presentation,
edge reveal, page visibility and layout reservations without changing saved tabs, pinning or shown state.

## Change and verification map

- Listing, selection, rename, navigation: `HomeBrowserView.swift` and `HomeSource.swift`; use
  `Tests/HomeScreenKitTests` and `Tests/HomeScreenModelTests`.
- Grid/card behavior: `Sources/HomeScreenModel/GridLayout.swift` and card views; test large/reused grids.
- Chrome: `Sources/HomeChrome`; tests in `Tests/HomeChromeTests`.
- Filmstrip: `Sources/FilmstripModel` then `Sources/Filmstrip`; matching model/view test targets.
- Slots: `Sources/SlotModel` then `Sources/Slots`; matching model/chrome/controller tests.

Run `swift test --jobs 4`. The `homescreen-demo` supports synthetic data and snapshot/bench options documented in
[README](../README.md); application real-window benches additionally check integration costs. New public API needs
a released kit tag before app pins change. Keep application-specific persistence and media policy outside the kit.

## Shared browser interactions

- HomeScreenModel SidebarSearch consumes a SidebarPresentation snapshot and a host indexed
  lookup closure. A new query cancels the previous task. Parking cancels pending work while
  retaining the query and completed results. Hosts pause it on hide and clear it on close.
- TabOverviewNavigation operates on ordered stable IDs. The host supplies search text and
  the pinned group and owns actual window moves, thumbnails and key routing.
- MissionNavigationBar.setToolbarStyle accepts A (compact)
  and B (icons with labels). The host owns persistence, observes changes, updates the
  bar's preferredHeight constraint and handles toolbarStyle context menu coordinates.
  Styling retains the live grid and input handlers. The app owns window actions.
- Native hosts own card formatting and pass the visible anchor directly to BrowserTab.
  Invalidate the native frame on resident image or mark changes.
- A host handling the grid's folderSection message validates the listing and place, uses the
  visible folder offset for file operations and returns folded in the next snapshot.
  BrowserCollection keeps folded selection recoverable until selection changes. HomeBrowserPilotTests
  cover native bulk commands and visibility. MissionNavigationBar asks the host for the visible
  content responder when dismissing a filter.

## Integrating a clip browser

A host can use the AppKit HomeView or supply its own native renderer.
BrowserTabTests and BrowserGridBridgeTests cover logical tab navigation and the
bounded resident viewport. A video application supplies time-based frames through
its own bounded decoder and cache.

1. Keep a BrowserTab for each logical tab. Use BrowserListingSource and
   BrowserCollection.Options(fileNoun: "clip") for streamed entries.
2. For a custom renderer, connect BrowserGridBridge to a BrowserImageStore.
   Reset the image store on navigation and validate each generation before
   submitting a fresh viewport.
3. Resolve thumbnail demand by stable ID. Before delivery validate the
   generation and look up the current slot with byID.
4. Use the tab's collection, selection and sidebar APIs to dispatch the
   focused native view's actions. The application owns opening, editing, saved
   settings and playback.
5. Keep a MissionTabHost per window if using the native strip. Give compatible
   windows the same drag domain. The application owns transfer and detach.
   On hide, park demand and retain the tab. On close, cancel outstanding work.

MissionNavigationBar.makeWindowToolbar() provides native AppKit toolbar items to a
window that owns its toolbar. The header itself becomes the path and filter item.
The host retains the bar and switches the item source on browser entry and exit.
Standalone hosts keep the embedded title row. See MissionNavigationBarTests.

## Native grid

HomeScreenModel owns FolderGridLayout, keyboard movement across folder and photo rows,
NavigationPinch and the GridHover input state. GridMetal has no application dependency.
Hosts pass a device, typography and ordered GridCell snapshots. A key identifies an image revision.
The main-actor GridAtlas coalesces work into one serial preparation and one replaceable request.
Each superseded continuation finishes with nil. Clearing advances the generation and discards pending
work. The worker joins its bounded upload lanes before publishing read-only PreparedGrid resources.
The host checks visibility and generation before accepting a frame after presentation. GridTransition
projects hit regions and images together. The host owns the display link, selection, input events,
listing data, image demand and opening content. GridAtlas.prepare can retain
quad coverage extending outside the viewport. PreparedGrid.encode clips the
translated result at the viewport, sampling crop and selection effects against
the presentation time. GridScrollMotion advances within a caller-supplied
coverage interval and records the latest actual presented offset. It pauses
travel at the coverage limit, resumes without accumulating missed displacement,
and retires its receipts on cancellation. GridSlideMotion supplies the
sideways arrival curve and frame style. The same projection applies to pixels
and hit rectangles. Hosts control visibility and update the media-demand
window independently of the render clock. See GridScrollMotionTests,
GridSlideMotionTests and GridTranslationTests.
MissionTabStrip.showsCaptions changes only visual
labels and their veil. Buttons retain their accessible names.

### Host previews

HomeBrowserView offers optional file preview activation by middle click, Option-click,
smart magnify and a spread over a photo. The host owns the preview content and receives
visible entries and pointer positions. PhotoCard removes the overlay when recycled.
GridScrollView keeps resizing on unhandled magnification. A host can request wide filmstrip
slots. Other clients keep their existing activation and geometry.

HomeScreenModel.VideoCardScale derives detail from the picture size in points. GridLayout
reserves caption rows only when visible. PhotoCard uses the same thresholds for badges,
duration and mouse movement tracking. Hosts use allowsMosaic and allowsSkim to stop work
when a card shrinks. VideoCaption reserves the same title and optional data rows
that PhotoCard draws below the image. Metadata on hover uses the image without
changing the grid geometry. The optional Card Details menu and preferences belong
to the host. The chosen presentation remains a host preference.

Video hosts can install a mode group with configureVideoCards. HomeToolbarController
retains it across toolbar reattachment and hides it on custom pages. The host supplies
the options and selection and handles activation. Other hosts omit the group.

MissionTabStrip accepts the folder path separately from the title. It derives a short parent
suffix only for name collisions and keeps the full path in the tooltip. The path comparison
uses supplied strings without filesystem calls. PhotoCard draws the codec and overall bitrate
from FileFacts, keeping the photo badge policy unchanged. Video duration shares a short
caption row when it fits. Grid hosts can size thumbnails up to 960 points.


### Shared grid presentation

HomeScreenModel defines GridDensity, MediaPresentation, GridFocus and the optional GridTabAppearance.
HomeFileTabs captures size, density, presentation and order for hosts opting into onTabPresentation.
HomeBrowserView resolves visible Cinema rows from current file facts, anchors reflow and supplies
PhotoCard with the common row height. Selection and last-opened markers are independent.
GridMetal accepts normalized component rectangles backed by existing photo samples.
The upload worker composites them on cache miss in the same bounded slot as a regular cover.
Each variant has a distinct texture key. A previous texture may be drawn during replacement
while it remains in the LRU. Only the requested texture counts toward readiness.
Hosts own sample selection and cancellation.

HomeGridTools lays out both the HomeBrowserView grid row and the MissionNavigationBar
host's grid row. HomeToolbarController retains the actions and control state.
Navigation, filters, sorting, shape, previews, details, zoom and inspector wrap in groups
below the tabs. Window toolbars own breadcrumbs, search and application actions.
MissionTabStrip keeps the new-tab button outside the scroll document.
Single and multiple tabs share the saved preview height. The new-tab target is independent of artwork sizing.

HomeGridTools maps expanded toolbar choices to a single NSGlassEffectView per
group below the tabs. Each choice is a retained NSButton that forwards its action
to the source controller. MissionTabStrip uses native glass buttons for New Tab
and Tab Overview, with equal heights independent of the scrolling document.

HomeView.configureTabSources opts a host into a new-tab destination and names
the sources that participate in each tab's history. The plus button and Command-T
use that destination. Opening a folder explicitly bypasses it. FileTabSession
stores an optional source ID alongside the existing folder representation.
Older sessions and unregistered sources still resolve to Places when no folder
is present. Other hosts retain their previous default navigation.
