# Spinebrowser — MVP Specification

**An Arc/Zen-style browser for the iPhone Duo, iPad and Mac.**

Version 0.2 — 2026-11-21
Status: Draft for review

---

## 1. Vision

Arc proved the sidebar-first browser; Zen proved the model survives without The Browser Company. Neither exists on a dual-screen phone. Spinebrowser takes the Arc/Zen vocabulary — Spaces, pinned/ephemeral tabs, command bar, glance-style peeking, split view — and rebuilds it around the iPhone Duo's two displays, where "split view" stops being a layout trick and becomes the physical form factor.

**One-line pitch:** Arc's sidebar on the left screen, the web on the right — and when you want two pages, each screen gets one.

**Working name:** Spinebrowser (the hinge is the spine; the two screens are the pages).

---

## 2. Research basis

This spec synthesizes three research streams (full reports in session history):

### From Arc (The Browser Company)
- Sidebar-first chrome; three-tier tab persistence: **Favorites** (cross-space), **Pinned** (per-space), **Today** (ephemeral).
- **Auto-archiving** of unpinned tabs on a timer (default ~12h) — tabs as temporary working state.
- **Spaces** (themed workspaces) + **Profiles** (per-space identity/cookies).
- **Command Bar** (Spotlight-for-the-browser) as the primary interface.
- **Little Arc / Peek** — lightweight link consumption that doesn't pollute the workspace.
- **Split View** up to 4 panes; **Boosts** (per-site CSS/JS customization); chrome-less, gradient-themed design language.
- Mobile lessons from Arc Search: auto-archiving, built-in ad/tracker blocking, reader mode, bottom-bar ergonomics.

### From Zen Browser
- **Workspaces** ≈ Arc Spaces, with the killer upgrade: workspace ↔ **container binding** (per-workspace cookie jars).
- **Essentials** tier above pinned tabs, visible in every workspace.
- **Glance**: modifier-click (or automatic from Essentials/pinned tabs) opens a floating, fully-browsable link preview; expand-to-tab or split from the overlay.
- **Compact Mode**: auto-hide chrome, reveal on edge-hover.
- Tab **auto-unloading** for memory; floating URL bar as a launcher; per-site **Boosts**.
- Community lessons: users forgave Zen's rough edges for open development; they missed Arc's auto-archiving, polish, and automatic behaviors.

### From dual-screen / foldable UX (Microsoft, Samsung, Google, Apple)
- **Microsoft's five canonical patterns**: extended canvas, list-detail, two-page, dual view, companion pane.
- **The seam is sacred**: never place text, buttons, or dialogs across the hinge; mask media, split controls.
- **Continuity is non-negotiable**: fold/unfold/rotate must never lose state or trigger reloads.
- **Apple precedent**: iPad Safari Split View (two independent windows, draggable tabs/links between them).
- **Dual-pane browsing is the killer feature**: "open link in other pane" is the canonical dual-screen gesture.
- Technical: one `WKWebView` per pane, multi-scene support, posture-aware layouts (book/tabletop).

---

## 3. Product principles

1. **The seam is the feature.** Arc put split view in software; the Duo puts it in hardware. Every Arc feature is re-examined through "what does this become with two screens?"
2. **One screen = one logical unit.** Spanning is an enhancement, never a requirement. The app is fully usable folded (single screen).
3. **Tabs are temporary.** Arc's core insight: unpinned tabs auto-archive. Default ON.
4. **Chrome recedes.** Content is full-bleed; UI appears on summon (tap, edge-swipe, command bar).
5. **Craft is a feature.** Arc's cult following came from micro-affordances, motion, and theming — budget for it from day one.
6. **No AI in MVP.** Arc Search's "Browse for Me" and Dia-style features are explicitly out of scope. (See §10, Future.)

---

## 4. MVP feature set

Priority legend: **P0** = ship blocker, **P1** = ship if on schedule, **P2** = cut first.

### 4.1 Spaces (P0)

Zen-style Workspaces, simplified for phone:

- Named workspaces with emoji icon + color theme (gradient tints the chrome, per Arc/Zen).
- Horizontal swipe on the sidebar (left screen) to switch spaces; switching swaps the tab list instantly, no reloads.
- Default: two spaces ("Personal", "Work") created at onboarding; max 8.
- Per-space: pinned tabs, today tabs, theme. Favorites/Essentials are global (visible in every space).
- **Profiles.** A Space can have its own cookies and sign-ins: see §4.18. Until you make one, every Space shares the one cookie jar.

### 4.2 Three-tier tabs (P0)

The Arc/Zen model, adapted:

| Tier | Behavior | UI |
|---|---|---|
| **Essentials** | Global, persist forever, never auto-archive | Top row of the sidebar, icon grid |
| **Pinned** | Per-space, persist across launches, never auto-archive | Sidebar section with favicon + title |
| **Today** | Ephemeral; **auto-archive after 12 hours** (configurable: 6h/12h/24h/off) | Sidebar list, most recent first |

- Archived tabs recoverable from an Archive view (grouped by day, searchable).
- Tab unload: tabs inactive >30 min unload from memory (Zen-style); reload on activation. Pinned tabs lazy-load after app restart. On by default; Settings can turn it off (§4.11).
- Long-press a Today tab → Pin, Move to Essentials, Close, Move to Space.

### 4.3 The Spine (P0) — tabs on the left edge

The tab UI lives on the **left** edge of the open display, opposite the system's right-hand control column. This matches Apple's sidebar placement (280pt) and Safari 27.3's Vertical Tabs. On the open display it has four states:

| State | Width | What it shows | Use |
|---|---|---|---|
| **Sidebar** | 280pt | Space header + binding switcher, Essentials grid, Pinned, Today (with copper countdown), Search or command | Default; organizing, switching spaces |
| **Spines** | 56pt | Chrome-style tabs rotated 90°: favicon upright, title running top-to-bottom like a book spine, vertical scroll, tap to switch. Active spine joins the page; × on the active spine. Pinned spines sit above a rule, Today below, as in Rail | Reading with names visible; ~3 tabs per screen |
| **Rail** | 56pt | Favicons only, stacked; active tab marked | Many tabs; ~3× density of Spines |
| **Hidden** | 0pt | Nothing; swipe in from the left edge and the Sidebar slides over the page as an overlay, then slides away after a pick | Full-bleed reading, video |

- Drag the Spine's right edge to snap between detents: 0 → 56 → 280. Pinch the 56pt strip to toggle Spines ↔ Rail. The system-column Spine button cycles states.
- Spines and Rail share 56pt, so switching between them never reflows the page.
- Active tab highlighted; audio indicator on tabs playing media; tap to switch, swipe to close.
- Closed (cover display), the Spine becomes a shelf — see §4.9.

### 4.4 The Pair (P0) — the headline feature

The open display is one canvas, so split view is in-app: **two browser windows, side by side, at most two**.

- **Pair with another tab…** Use the split button, the command bar or ⌥⌘P to choose the second tab. Search Today and Pinned in the current Space by title or site. Tabs already in a Pair or on screen in another window stay put. Choose New tab to type an address in the second pane. Cancel leaves the current page alone.
- **Independent instances.** Each window has its own history, scroll state, and space (and its own cookies once Profiles ship). For example, Work in Lapis on the left and Personal in Verdigris on the right. Each window's top bar is tinted by its binding.
- **Divider on the fold.** The 12pt gutter sits on the crease (x 475.5), so the crease hides in it. Flat, you can drag the divider to resize, with a magnetic detent at the fold. When the device bends, it locks to 50/50.
- **Spine drops to the Rail (56pt)** to give both pages room. A swipe from the left edge slides the full Sidebar over the Pair, with a scrim. Long-press a tab to open it on the left, open it on the right, or start a new Pair. You can also drag a tab row onto a window.
- **A Pair is kept like one tab.** It sits in the Spine as one row, its two tabs side by side; in Spines and the Rail it's one item with both icons stacked. Pick any other tab and the Pair waits in the list as it was. Tap either half to bring both windows back with that side focused. Only you change a Pair: drop a tab or link on a window, Open on the left or right, Swap sides, Separate tabs, Close both tabs. Closing one of its tabs leaves the other on screen alone. Each Pair remembers its own divider.
- **Drag and drop between windows:** images, text, links, whole tabs. A tab carried over a window shows a drop zone (Open here, or Swap sides when it's already across); over a single page the zone splits on the fold to start a Pair. A link carried out of one page turns the other window's bar into a drop zone, and the page below keeps its own drops so editors still take images and text.
- **Drop to keep.** Essentials and Pinned take drops too. A tab moves to that tier; a link becomes a new tab kept there. Nothing on screen changes.
- **Divider.** Double-tap the grip to send it back to the fold.
- **Focus.** Exactly one window is focused, shown by an outline in its binding's ink. The system column acts on the focused window; tap the other window to move focus.
- **Open on the other side.** Long-press a link and Glance opens over the *other* window, with "Keep on right" to promote it there (see §4.6).
- **Closing:** the focused window takes the cover screen. The Pair stays intact, and you swipe the URL pill to flip between the two windows. On the Shelf, the Pair shows as one card. Opening the device restores both windows to their sides of the crease.
- **Upright:** there's no side-by-side layout. The Pair behaves as it does on the cover (the focused window shows, the other is behind the pill), and rotating back to landscape restores the split.
- **Spanned mode** (single page across the whole canvas) is the default when flat with no Pair.

### 4.5 Command bar (P0)

Arc's Cmd-T, reimagined for touch:

- Floating, centered panel (Zen floating-URL-bar style), summoned by: tap on the collapsed URL pill, swipe-down on a pane's top edge, or hardware keyboard Cmd-L.
- Single field for: URL entry, web search (configurable engine), open-tab search/switching, archive search, and **commands** ("pin tab", "move to space", "split", "archive all today tabs").
- Fuzzy matching across tabs and history; shows which pane a result will open in (defaults to active pane).
- **Opening the bar.** Before you type, the bar shows where you're likely headed. A link on the clipboard gets its own row, **Go to copied link**. Below it come open tabs, then **Frequent** (sites you keep coming back to) and **Recent** (pages you were on lately that aren't open now), then a few commands. Anything already open as a tab switches to it instead of opening a copy.
- **Top hit.** Type an address and it's the first, highlighted row, every time: a quiet arrow, then the address a size up from the rows around it. The destination is the point, so no "Go to" label competes with it; in a Pair the subtitle names the window it lands in. Return takes you there, even when an open tab's letters happen to line up. When that exact page is already open as a tab in this Space or an Essential, the top hit is that tab, marked **Switch**, and Return brings it forward instead of opening a copy (§4.27). Hold ⌘ on Return to open a new tab anyway.
- **The field finishes the address.** Type the start of a place you've been and the field fills in the rest, tinted to match the top hit, with the cursor waiting after what you typed: "nyt" → nyt*imes.com*, "wik" → wik*ipedia.org* (any part of the host can start it), "nytimes.com/se" → a section you read once you've typed the slash. Keep typing and the suggestion follows along; the first Backspace takes back only the suggestion, and nothing fills back in until you type again; moving the cursor into it keeps it; Return goes where the field says, and the top hit row shows the same place.
  - **What can complete.** An open tab in this Space or Essentials, which switches to that tab instead of opening a copy. Otherwise a site you've visited twice, or once today or within the hour, so a site you just found completes the second time you reach for it. The search engine never completes.
  - **Commands keep their names.** A command whose name starts with what you typed beats history, so "set" still runs Settings. An open tab still completes, since switching to it is the point.
  - Typing an address in full completes nothing: what you typed is the top hit, as above.
- **Ranking.** After the top hit, open tabs lead, so you switch instead of duplicating. A command whose name contains what you typed as one run ("set" → Settings) outranks tabs that only match letter by letter, and it outranks the web-search fallback. History matches follow, the sites you visit most first; they need what you typed as one run, since letters scattered through a long history match everything. Return runs the top result.
- **Visits count when you go somewhere.** A link, back or forward, or an address you typed counts as a visit. A tab reloading its page at launch doesn't. Each page keeps its visit count, first and last visit, and its last ten visit times, and recent visits weigh more, so a site you open daily beats one you opened fifty times last year. One visit isn't a habit: Frequent needs two. The search engine never counts as Frequent.
- **Clipboard.** iOS can tell whether the clipboard holds a link without reading it, so the row shows with no alert. Tapping it reads the link, and iOS may ask once to allow pasting.
- **You choose the engine.** Settings has one row for it, **Search with**. The default is DuckDuckGo, so nothing changes until you pick another.
- **Typing a search goes to that engine.** Whatever isn't an address becomes a search, and the **Search “…”** row opens the same results.
- **Custom takes an address with `%s`.** Spine puts what you typed where `%s` is. The address has to be http or https. Empty, missing `%s` or not an address: Spine searches with DuckDuckGo until it works, and the footnote under the field says so.
- **Queries are encoded as you'd expect.** A space is `%20`, `+` is `%2B` and `&` is `%26`, so "c++ & rust" reaches the engine as one question.
- **The engine never completes and never counts as Frequent.** Every search would otherwise make it your top site. This holds for whichever engine is chosen, and for a custom address it holds for that address's host. Switching engines frees the old one: a visit to duckduckgo.com counts as any site would. On Google, google.com stays out of Frequent and completion for the same reason (docs.google.com and mail.google.com are other sites, and count).
- **Local to the device.** The engine doesn't sync. Saved settings from an older build load with DuckDuckGo, and an engine a newer build adds reads as DuckDuckGo here.
- Design: Paper page **Modes v2**, boards 05 (Glance & command bar) and 14 (history & completion: the empty bar, then typing "nyt").

### 4.6 Glance (P1)

Zen's Glance, touch-native. Peek at a link without opening a tab.

- **Long-press a link and Glance opens over the other side.** In a Pair it covers the other window; on a single page it takes the far side of the fold; on the cover it takes the page. The card is a live page, not a snapshot, and it grows from the link you pressed (spring response 0.32, scale 0.92 → 1). WebKit's own link menu stays away.
- **Keep it, or let it go.** "Keep on right" (or left) promotes the peek into that window, live page and scroll intact. On a single page it starts a Pair with the kept tab on that side; on the cover it reads "Keep as tab". Long-press Keep for "Keep as a tab" and "Copy link". Swipe the card's header or foot down, tap ×, or tap the dimmed window and it's gone without a trace in Today.
- **Focus follows the source.** The window you peeked from keeps its outline, and the system column still acts on it.
- **Pinned apps never wander.** Off-site links in Essentials and pinned tabs open in Glance on their own. Same site means the same registrable domain: mail.google.com and accounts.google.com stay put.
- Links followed inside a Glance stay in the card. Reader links peek too (§4.7).
- Design: Paper page **Modes v2**, board 05 (Glance & command bar).

### 4.7 Reader mode with two-page layout (P1)

Reader sets the article in New York on its own paper, and it takes the shape of the posture.

- **Offered only where there's an article.** Mozilla's Readability (bundled, Apache-2.0) checks each page as it finishes loading, in its own script world. Where it finds one, the URL pill grows a Reader button, and the iPad bar keeps one beside Share. Reader is also in the command bar ("Show Reader"), the Pair window menu, and View ▸ Show Reader (⇧⌘R). Back closes Reader before it walks history.
- **The page stays loaded underneath.** Leaving Reader puts you back exactly where you were. Following a link from Reader leaves Reader and loads it in the tab; long-press peeks in a Glance. Going to another page closes Reader. Reader is runtime state: a relaunch shows the page.
- **Flat, or in a window of the Pair:** one scrolling column, 60–66 characters wide, with the chip "Aa · Reader · 6 min left" at the top left. The chip recedes with the pill.
- **Book (bent, crease down the middle):** the crease becomes the gutter. The article runs across two pages a spread; text keeps 35.5pt off the crease on the left page and 26pt on the right, as Settings does. Folios sit under each page. Tap the outer third of either page, tap a margin, or swipe to turn. Images stay inside a page, so none crosses the gutter. The Spine becomes a thumb index cut into the left page's edge, each tab in its space's cloth and the open one in paper. A Glance or the command bar takes the right-hand page.
- **Tabletop (bent, crease across):** the page stands on the raised half, one page at a time; everything you touch lies flat. The console has the title, "Page 3 of 12 · 6 min left" in copper, a copper scrubber, big Previous and Next buttons, Aa, and "Show the page".
- **Type:** Aa sets size 15–24pt (18/29 by day, 18/30 at night), New York or San Francisco, and paper: Match, Day, Sepia or Night. **True black at night** is Reader's own OLED option. Changes reflow in place and keep your page. They're saved with Settings.
- Time left counts the words still ahead at 230 a minute.
- The reader page loads only the article, with scripts off and its own cookie-free data store.
- Design: Paper page **Modes v2**, board 08 (Book · reader with thumb index); the console follows board 09.

### 4.8 Privacy & blocking (P0)

- Built-in tracker/ad blocking (WebKit content-blocker ruleset, ship a maintained list). On by default; Settings can turn it off, and pages on screen reload so the change shows at once.
- Clear browsing data from Settings: cookies, site data, caches, favicons, history and the archive. Open tabs stay and reload fresh, so no signed-in page lingers.
- Auto-deny cookie-consent banners where possible (Arc Search behavior).
- Per-space history, kept on this device in its own file. When what you type matches a page in the archive, it shows under Archive, not in History too.
- No accounts, no telemetry in MVP. Local-only state. (Sync is §10.)

### 4.9 Continuity & posture handling (P0)

- Fold/unfold/rotate: preserve scroll position, tab state, form input, in-flight loads. **Never reload on geometry change.**
- Folded (single screen): sidebar becomes an edge-swipe overlay; panes become a tab switcher; the app is a complete single-screen Arc-style browser, not a degraded mode.
- Half-folded tabletop: content top, controls bottom (Samsung Flex Mode pattern).
- Support both single-scene-spanned and dual-scene models; tabs live in a scene-agnostic shared model.

### 4.10 Theming & craft (P1)

- **The space is the theme.** Each space wears one of the seven bindings. Its cloth tints the Spine, its Pair bars and its inks. Long-press the space header, a space dot or the strip's space mark for **Edit space** (name, emoji, binding, with a live strip of the cloth) and **New space**, up to eight. The command bar has both. Deleting a space shelves its tabs in the archive, behind a confirmation.
- Theme: Match system (default), Day or Night. **True black at night** drops the night desk to #000 for OLED; pages and the Spine keep their tone. It's the first Spine Pro feature (§4.11). Reader has its own OLED option (§4.7).
- Motion: spring animations on sidebar reveal, space switch, glance open. Reduce Motion fades instead.
- **The signature moment: tabs shelve themselves.** When Today tabs archive, on the timer or with "Archive all Today tabs", each row tilts like a book leaned on its neighbour and slides down onto the shelf, half a second, together. "2 shelved" shows in copper by the Today label for a few seconds; tap it for the archive. A tab you close just fades.

### 4.11 Settings (P0)

The habits you set once. Settings take the inner display: the Spine and the page step aside, and the system column keeps one control, Back, in the same spot as the browser's Back. Open it from the command bar (type "set", or pick **Settings**).

**Layout.** On the open display the sheet is a two-page spread whose gutter is the crease. Each column is measured from the `.division` reserved region (left column ends 38pt before it, right column starts 26pt after it), so the spread holds unchanged when the Duo bends into a book. Left page: title, Tabs, Privacy, Pro. Right page: Appearance, Search, Links, Coming from Arc, Extensions, About and a colophon. The left page runs taller than the open display, so the sheet scrolls; at rest Pro's label and first row show above the fold. Where there's no room for a spread (the cover, open upright) the same sections stack in one scrolling column. Settings stay open through fold and unfold.

| Section | Control | Default | What it does |
|---|---|---|---|
| Tabs | **Archive Today tabs after** 6h · 12h · 24h · Never | 12h | Sets the auto-archive timer (§4.2). A shorter time shelves anything already past it straight away. A copper line under it counts down to the next shelving; Never says Today tabs stay until you close them. |
| Tabs | **Unload idle tabs** | On | Off keeps every tab's web view in memory. |
| Tabs | **Take video with you** | On | Switch away from a tab whose video is playing and the video moves to Picture in Picture; come back and it goes home (§4.23). iPhone and iPad only. |
| Appearance | **Theme** Match system · Day · Night | Match system | Day and Night override the system appearance for the whole app, web content included. |
| Appearance | **True black at night** (Pro) | Off | At night the desk goes #000. Disabled while the theme is Day. Free, the row wears a Pro mark and the switch opens the paywall; a purchase made there turns it on. If Pro lapses, the desk returns to its night tone and the setting stays saved. |
| Search | **Search with** DuckDuckGo · Google · Bing · Kagi · Ecosia · Perplexity · Custom | DuckDuckGo | Picks the engine for anything typed in the command bar that isn't an address. The row is a menu, since seven choices don't fit a segmented control. Custom opens a field for your own address, with a footnote: "%s stands for what you type." Until the address works, the footnote says so and Spine searches with DuckDuckGo. |
| Links | **Link contains** · Space menu · **Add** | No rules | Adds a rule: links from other apps whose host and path contain the text open in that Space. Empty, it says what a rule does, with an example. |
| Links | **Remove** on a rule | — | Takes the rule out. Links it caught open in the Space you're in again. |
| Privacy | **Block trackers and ads** | On | Adds or removes the bundled rule list on every web view and reloads the pages on screen. The footnote quotes how many domains the list blocks, counted from the bundled file. |
| Privacy | **Clear browsing data…** | — | Madder, behind a confirmation. Clears what §4.8 lists, then says so in place: "Cleared. Sites will ask you to sign in again." |
| Pro | **Get Spine Pro…** · **Restore purchases** | — | Shown to free customers. Get Spine Pro opens the RevenueCat paywall, and its footnote quotes the store's own prices. Restore brings back a purchase made with the same Apple Account and says so in place when it finds none. |
| Pro | **Spine Pro** · **Manage purchase…** | — | Shown to paid customers. Spine Pro reads Active with the renewal or end date, or "Yours for life." Manage purchase opens RevenueCat's Customer Center (on Mac, the App Store's subscription page). |
| Developer | **Web Inspector** | Off | Opens every page to WebKit's Web Inspector (§4.26). The footnote says where to find it: Safari's Develop menu on a connected Mac, and on the Mac, Inspect Element in the page's right-click menu, with ⌥ for links. |
| About | **Version** · **Your data** | — | Marketing version and build. Your data is on this phone (on iPad, this iPad; on Mac, this Mac), with no accounts and no telemetry. |

- Settings persist with the rest of local state. Every setting decodes with a default, so a setting added later never wipes saved tabs.
- Toggles switch on the switch itself, as in iOS Settings. Each segment and swatch is its own accessibility element with a selected trait.
- Design: Paper page **Settings** (day, night, command-bar entry; Pro: free at rest, free scrolled, paid).

### 4.12 iPad

The same browser, minus the fold. Everything above holds on iPad; this is what changes.

- **The app draws its own bar.** iPadOS has no system column, so the controls come inside: one row of glass buttons on the desk, above the page. The Spine toggle and back/forward lead; Reader, Share, Pair and New tab trail. Reader appears only when the focused page has an article. The bar acts on the focused window, like the system column. The Duo keeps its system column.
- **The cloth runs to the top.** The Spine sits under the 24pt status bar and, in a window, under the window controls. Its content starts below both. The page sits below the bar.
- **No fold, no crease.** The divider of a Pair rests wherever you leave it, with 240pt for each window. The bead marks the even split instead of the fold: a magnetic detent, filled when the divider sits on it. Double-tap the grip to split evenly. Nothing ever locks.
- **Width decides the layout, not the device.** Under 600pt the window takes the cover's layout: the Spine slides in over the page and a Pair shows its focused side. Under 1000pt the window starts in Spines, so an 11-inch in portrait has room to read. Widen it and the Sidebar comes back. A Pair stays available in portrait.
- **Every window is its own browser.** Each window keeps its own Space, focus, Spine and Pair. Spaces, tabs, Pairs, the archive and settings are shared: pin a tab in one window and it's pinned in both. A window comes back to the tabs it had.
- **One tab, one window.** A page lives in one place at a time. Pick a tab that another window shows and it moves here; that window falls back to its most recent tab that isn't on screen anywhere. A new window starts on a fresh tab in the Space you were using.
- **Keyboard and menu bar.** Every command lives in the menu bar, so iPadOS lists them when you hold ⌘:

| Menu | Command | Shortcut |
|---|---|---|
| File | New Tab · New Window · New Private Window | ⌘T · ⌘N · ⇧⌘N |
| View | Change the Spine · Reload · Zoom In · Zoom Out · Actual Size · Show Reader | ⌃⌘S · ⌘R · ⌘+ · ⌘− · ⌘0 · ⇧⌘R |
| History | Back · Forward · Show History · Show the Archive | ⌘[ · ⌘] · ⌘Y · ⇧⌘Y |
| History | Downloads | ⇧⌘J |
| Tabs | Search or Command · Reopen Closed Tab · Close Tab | ⌘L · ⇧⌘T · ⌘W |
| Tabs | Copy Link · Copy Link as Markdown · Archive Today Tabs | ⇧⌘C · ⇧⌥⌘C · ⇧⌘K |
| Tabs | Next Tab · Previous Tab · Tab 1 to 8 · Last Tab | ⌃Tab · ⌃⇧Tab · ⌘1–⌘8 · ⌘9 |
| Tabs | Pin Tab · Pair with another tab… · Focus the Other Window · Swap Sides | ⌘D · ⌥⌘P · ⌥⌘→ · ⌥⌘S |
| Spaces | Each Space by name | ⌃1–⌃9 |

  Find on the page is the system's Edit ▸ Find (⌘F). Pair commands stay grey until a Pair is open.
- **Pointer.** Tabs, Pairs and Essentials lift under the pointer, and the pointer melts into them. Touch never sees it.
- **Copy.** Words that name the fold have a no-fold version: the divider reads "Even split", the colophon says "Made for the page", and Settings says "this iPad".
- Design: Paper page **iPad — no fold** (01 landscape with the Sidebar · 02 the Pair without a crease · 03 portrait with Spines · 04 two windows in Stage Manager · 05 keyboard, menu bar and pointer).

### 4.13 Mac

The same browser, with a pointer and a menu bar. Everything above holds on the Mac; this is what changes.

- **A native Mac app.** A second macOS target shares the same model and SwiftUI views as the iPhone and iPad. The window keeps the desk-and-paper layout: cloth on the left, paper on the right. The traffic lights sit over the cloth, and the page sits below the app's bar.
- **No fold, no crease, no postures.** The Mac reports no `.division` region, so the crease paths never run. The Pair's divider rests wherever you leave it, with 240pt for each window, and the bead marks the even split. Book and Tabletop Reader are unreachable; Reader stays in its flat column.
- **Width decides the layout, as on iPad.** Under 600pt the window takes the cover's layout: the Spine slides in over the page and a Pair shows its focused side. Under 1000pt the window starts in Spines; widen it and the Sidebar comes back. A Pair stays available while there is room for two windows.
- **Every window is its own browser.** Each window keeps its own Space, focus, Spine and Pair. Spaces, tabs, Pairs, the archive and settings are shared, and a page lives in one window at a time. A new window starts on a fresh tab in the Space you were using.
- **Pointer and keyboard.** Tabs, Pairs and Essentials lift under the pointer. Right-click a link for the link menu: **Glance**, **Open in New Tab**, **Open in the Other Window**, **Copy Link**. Right-click a tab for its menu. ⌘-click opens a link in a new tab; ⌥-click opens it in the other window. Two-finger swipe goes back and forward.
- **The menu bar carries every command.** The iPad table holds, with these added:

| Menu | Command | Shortcut |
|---|---|---|
| Spine | Settings… | ⌘, |
| Edit | Find · Find Next · Find Previous | ⌘F · ⌘G · ⇧⌘G |
| File | Print… | ⌘P |

  Find uses a find bar over the focused page. Print prints the focused page. Close Window, Enter Full Screen, Services, Hide and Quit are the system's own.
- **Default browser.** Spine declares `http` and `https`, so macOS can make it the default. Settings has a **Make Spine the default browser** row; the system asks for consent. Links opened in other apps land as a tab in the window you were using, and opening Spine with no window opens one. The iOS web-browser entitlement plays no part.
- **Downloads, uploads and print.** Downloads go to Downloads and never take the page with them (§4.22). Uploads use the standard open panel. Print prints the page.
- **Settings is a window.** ⌘, opens it. It holds the same sections in one column, with the same habits. "Your data" says "on this Mac". Pro is the same entitlement: **Get Spine Pro** opens the RevenueCat paywall, **Restore purchases** brings back a purchase made with the same Apple Account, and **Manage purchase** opens the App Store's subscription page, since RevenueCat's Customer Center has no macOS version.
- **Media.** Pages may ask for the camera and microphone; the system's own prompt is the only one.
- **Distribution.** Mac App Store, universal purchase with the iPhone and iPad app, one Pro entitlement. The app is sandboxed.
- **Copy.** "This Mac"; the divider reads "Even split"; the colophon says "Made for the page".
- Design: Paper page **Mac — no fold** (01 window with the Sidebar · 02 Spines · 03 the Pair · 04 command bar and Glance · 05 Settings · 06 pointer and right-click · 07 app icon).

### 4.14 Folders in Pinned

Pinned can hold folders, and folders can hold folders. Arc has them, and a Space with thirty pinned tabs needs them.

- **A folder is one line of Pinned.** It sits among the tabs wherever you put it. Its tabs keep their order, and an empty folder stays: it's a placeholder, as in Arc.
- **In the Sidebar a folder opens in place.** Tap the row and what it holds steps in below it, 18pt a level, three levels deep. The mark fills with ink and leans open. Closed, the row shows its count.
- **In Spines and the Rail a folder is one item.** The Rail shows the folder mark in a tab's slot. Spines shows the mark, the name down the spine, and the count at its foot.
- **Tap it and its card comes out.** The Rail gave up names to fit, and a folder gives them back for one pick. The card lists what the folder holds by name, with folders inside it opening in place. It shows ten rows, then scrolls.
- **The folder is the card's tab.** The folder's slot turns to paper and runs straight into the card, one sheet, like the tab on a file folder. There's never a doubt which folder a card belongs to. It's the rule the Spine already has: the tab on screen joins the page, and an open folder joins its card. In Spines the whole spine is the tab.
- **The card stays on screen.** Its top lines up with the folder. Near the foot of the window it rides up, and the tab joins it lower down its edge. With a keyboard up it stands on the keyboard.
- **Pick a tab and the card goes back.** The folder that holds the page on screen then sits on paper, joined to the page, with the page's icon on its corner. So you can see where you are without opening anything.
- **Tap away, tap the tab, or press Escape to close.** No scrim: nothing is lost by leaving. The strip stays live, so tapping another folder slides the same sheet over to it.
- **Filing.** Long-press a tab: **Move to folder**, **New folder with this tab**, **Move out of** its folder. Or drag a tab or a link onto a folder. Hold it there a moment and the card opens, so it can go a level down. Drop a filed tab on Pinned to take it back out. A Today tab filed in a folder is pinned on the way in.
- **Making and naming.** **New folder** is in the command bar, on the Pinned label's menu, and on every tab's menu. A new folder arrives ready to be named. Long-press a folder: **Rename**, **New folder inside**, **Move to the top of Pinned**, **Remove folder, keep its tabs**. Return or tapping away keeps a name; Escape puts the old one back.
- **Removing a folder never closes a tab.** What it held moves up a level, to where the folder sat.
- **Keyboard.** With a card out, ↑ and ↓ move through its rows, → and ← open and close a folder, Return picks. ⌘1–⌘8 and ⌃Tab count the tabs in folders that are open in the Sidebar, and skip closed ones.
- **Motion.** The slot turns to paper first. Then the card pours out of it on the Spine's spring, growing up, down and out together, and its rows follow a beat apart. Closing takes the same path back, faster. A tab landing in a folder makes its mark nod once. Reduce Motion swaps all of it for one crossfade.
- **Night.** The card is the raised surface with a hairline edge and no shadow.
- **Sync.** With Pro, folders travel with the tabs in them: name, nesting and order. Which folders are open stays a habit of each device. See [sync.md](sync.md).
- Design: Paper page **Folders in the Spine** (the four ways a folder could open, and the four ways to tie the card to its folder).

### 4.15 Tab names

A tab can carry a name of your own, and it sticks. The page can retitle itself all it likes; your name stays. Arc has this, and twenty of the tabs in a typical Arc import wear one.

- **Rename.** Long-press a tab: **Rename**. The title becomes a field in place, the way a folder's name does. The whole title is selected, so typing replaces it. Return or tapping away keeps it; Escape puts things back.
- **A name left empty hands the title back.** Clear the field and the page's own title shows again. A tab with a name of its own also offers **Use the page’s title** on its menu.
- **Saying nothing changes nothing.** Return on a title you didn't touch doesn't pin the page's title as a name. The tab keeps following the page.
- **Pinned and Today, not Essentials.** Essentials show as icons alone, so there's no title to type into. A tab with no address has nothing to name yet. Neither offers Rename.
- **In a folder's card** the row is the field, the same as in the Sidebar. Folders closed above the tab open first, so its row is there to type in.
- **From Spines and the Rail** there's nowhere to type. Rename slides the Sidebar over the page with the row ready, folders opened down to it. If the tab's folder card is out, the card's row is the field and the Sidebar stays put.
- **Command bar.** **Rename tab** names the tab on screen, when it can be named.
- **Naming ends when you leave it.** Picking another tab, switching Space, or putting the Sidebar or the card away keeps what was typed. Closing the tab, or the tab going to the archive, drops it.
- **The name goes everywhere the title does.** Rows, spines, the Rail's tooltips, VoiceOver labels, the command bar's search and its results, the Pair, Reader's header. A closed or shelved tab goes to the archive under its name.
- **History keeps the page's title.** The history is a record of the web, not of how you filed it.
- **Sync.** The name syncs with the tab, later edit wins: see [sync.md](sync.md).

### 4.16 Bookmarklets

A bookmarklet is a script you keep in the Spine and run on the page in front. Arc has them, and the one you pinned there (it checks a response header and shows an alert) comes over with the import.

- **A kept tab whose address is a `javascript:` link is a bookmarklet.** It lives in Essentials, Pinned or a folder, like any kept tab. It never lives in Today: there's no page for it to be.
- **Tap it and the script runs on the page in the focused window.** It runs in the page's own world, as if you'd typed it in the address bar, so it sees what the page sees. With a Pair, it runs in the window you last touched. With no page on screen (a blank new tab) nothing runs.
- **It never opens.** The windows, the Spine and the Sidebar stay as they were. A folder's card goes back, as after any pick. It never counts as a visit, never takes a window, never becomes the tab that steps in when you close one, and never joins a Pair.
- **A small sign that it ran.** Its icon swells and flushes with the accent for a beat, and on iOS you feel a light tap. Reduce Motion drops the swell and keeps the flush.
- **The icon is a tile with curly braces.** No site to take an icon from, and no letter to borrow. Until you name it, it's called **Bookmarklet**. VoiceOver reads the name, then "bookmarklet".
- **Keeping one takes a decision.** Drop a `javascript:` link on Essentials, Pinned or a folder. Or paste one into the command bar: it offers one row, **Keep as a bookmarklet**, which pins it in the current Space.
- **Typing a script address runs nothing.** Browsers block it because people get tricked into pasting scripts, and Spine does too. The command bar doesn't search for it or go to it. The only thing it offers is to keep it.
- **Long-press a bookmarklet.** **Run**, **Move to Essentials** or **Move to Pinned**, **Move to folder**, **Move to space**, **Remove bookmarklet**. No Unpin (it can't live in Today, so removing it is the only way out) and no Pair items.
- **⌘1–⌘8 land on it and run it.** ⌃Tab steps past it: it's not a place you can be.
- **Alerts show.** A page's own `alert`, `confirm` and `prompt` open as a dialog over the window, which is what a bookmarklet that reports with an alert needs.
- **Sync.** A bookmarklet is an ordinary kept tab, so it syncs as one. An install from before bookmarklets lists it as a pinned tab with no icon and can't run it.
- **Archive and ⇧⌘T.** Removing a bookmarklet, or deleting its Space, doesn't put it on the shelf or in the tabs ⇧⌘T can bring back.
- **Extensions don't see it.** It's not in an extension's tab list.

### 4.17 Link rules

A link you open in another app lands in the Space it belongs to. Arc calls this Air Traffic Control. In Spine it's a short list of rules: "links containing meet.google.com open in Work."

- **A rule is some text and a Space.** The text is looked for, in any case, in the link's host and path. `meet.google.com` catches every Meet link; `github.com/acme` catches one organisation's. The scheme, query and anchor never count. The first rule that fits wins, in the order the list shows.
- **A matching link opens as a new tab in that Space.** The window moves there and the new tab is the one on screen, with focus, not the tab you last had open in that Space. The page you were on waits where it was. A Pair on screen goes to the Spine, as it does for any new tab.
- **No rule fits, nothing changes.** The link opens in the Space you're in, as it did before. A blank tab still waiting for an address takes it, unless the rule moves you to another Space: then the blank tab goes and the link gets a tab of its own there.
- **Only links from outside are routed.** Links you tap inside a page, addresses typed in the command bar and tabs you move by hand stay where you put them.
- **Rules go with their Space.** Delete a Space, or lose it to another device's sync, and its rules go too. Rules stay on the device that made them: sync doesn't carry them, so a Mac and an iPad can route differently.
- **Making one in Settings.** The **Links** section lists each rule as "text → 🗂️ Space". Remove a rule with the minus beside it, or touch and hold (right-click on the Mac) for **Remove**. To add one, type what the link contains, pick a Space, and press **Add**. Text a rule already uses is refused, since the first rule would always win. A pasted address loses its `https://`.
- **Making one from the page you're on.** Open the command bar on any page and pick **Always open example.com links in Work**. It names the site without its `www.` and the Space you're in, and it's offered only while no rule covers that site.
- **Where Settings shows it.** On the open display Links sits on the right page, after Appearance. Stacked, and in the Mac's settings window, it follows Appearance (on the Mac, the Browser row too). It shows on every device: rules do their work wherever Spine is the default browser.

### 4.18 Profiles

A Space can have its own cookies and sign-ins. Work signs in to one Google account, Personal to another, and both stay signed in at once. Arc and Zen both have it.

- **A profile is a set of website data.** Cookies, sign-ins, local storage and caches. Each Space uses one. Everyone starts on **Main**, the one cookie jar the browser has always had, so nobody is signed out by updating, and if you never touch Profiles nothing changes.
- **Pick it in the Space editor.** The Profile row sits under Binding: a menu with Main, your other profiles, and **New profile…**, which makes one, puts the Space on it and names it in place. On a profile other than Main the menu also has **Rename** and **Delete profile…**. The footnote says what a profile is, and that switching reloads the Space's tabs and starts their back history over.
- **A tab uses its Space's profile.** Essentials belong to no Space, so they always use Main. In a Pair each window uses its own tab's profile, so two accounts can sit side by side. A Glance uses the profile of the tab it came from.
- **Switching rebuilds the page.** Change a Space's profile, move a tab to a Space on another profile, or move a tab into or out of Essentials, and its page is made again under the new profile. It reloads at the address it was on. Its back history starts over, because a page's history can't cross profiles.
- **Keeping a Glance across profiles loads fresh.** A Glance kept in a window whose Space is on another profile can't take its live page along. The tab loads the link under its own profile instead.
- **Sign-in windows keep their opener's profile.** A page a site opens with `window.open` (OAuth, passkeys) shares the profile of the page that opened it, so the sign-in can report back, even when its tab lands in a Space on another profile. It moves to its own Space's profile the next time its page is rebuilt or reloaded from scratch.
- **Deleting a profile removes its data.** Its sign-ins, cookies and site data are deleted for good, after a confirmation that says so. Its Spaces move to Main and reload there. Main can't be renamed or deleted.
- **Clear browsing data clears every profile.** Main's, every other profile's, and any a deleted profile left on disk.
- **Extensions run in every profile.** One extension controller serves every page. Content scripts run in every page whatever its profile, and an extension's popup, options page and background worker run on Main. `chrome.storage` is one store per extension, shared across profiles. `chrome.cookies` sees Main, plus the profiles of open tabs.
- **Profiles stay on the device.** Cookies don't sync, so neither do profiles or which profile a Space uses. A Space synced from another device arrives on Main. Sync keeps each Space's profile when it rebuilds the Space list, including when it matches a Space here to one already in iCloud.
- **Free.** Profiles aren't Pro.
- **The Spine doesn't show profiles.** Which profile a Space is on shows in the Space editor and nowhere else, so the strip, Spines and Rail look as they did.
- Design: Paper page **Coming from Arc**, board "Arc parity — what came with it" (tab names, bookmarklets, order by hand, Search and Links, Profiles).

### 4.19 Reordering Pinned and Essentials

Nothing in Pinned or Essentials stays where it first landed unless you want it to. Drag it where it goes, or use the menu.

- **Drag anything in Pinned.** Tabs, Pairs and folders all pick up, in the Sidebar and in a folder's card. A Pair moves as one line. A folder takes everything in it along.
- **Rows part where it will land.** Over the top or bottom of a row, the rows open a gap and an accent rule with a ring at its head shows the place. Over the middle of a folder, the folder lights up instead, and the drop files it inside, as before. Below an open folder's name is the head of what it holds.
- **Drop it next to itself and nothing changes.** No rule shows where a drop wouldn't move anything.
- **A folder can't go inside itself.** Over its own folders, the drop is refused.
- **Today tabs pin on the way in.** Drop one anywhere in Pinned and it's pinned right there. So is a Pair from Today, both its tabs. A tab from another Space comes over to this one.
- **Links land where you drop them.** A link dragged from a page onto a row is kept at that spot. Dropped on the Pinned label or the empty space around it, it goes to the end, as before.
- **Essentials reorder too.** Drop on the left half of an icon to go in front of it, the right half to go behind. A Pinned or Today tab dropped there becomes an Essential in that spot. Folders and Pairs stay in Pinned.
- **Today keeps its own order.** Most recent first. It doesn't take drops.
- **Folders and Pairs don't open in a window.** Drag one over a page and the drop is refused.
- **Without dragging.** Long-press a Pinned tab, an Essential, a Pair or a folder: **Move up** and **Move down** step it one place within where it sits. VoiceOver offers the same two actions on every row.
- **Motion.** Rows make room on the Spine's spring, and the rule fades in. A light tap when something lands. Reduce Motion swaps the spring for a short ease.
- **In Spines and the Rail.** Unchanged for now: drag a tab onto a folder to file it, hold to open its card, then reorder inside the card.
- **Sync.** Order syncs with the tabs and folders it belongs to: see [sync.md](sync.md).

### 4.20 Coming from Arc

One sheet brings an Arc browser over: Spaces, Favorites, Pinned tabs and folders, the names you gave tabs, history, the archive, link rules and the search engine. Nothing changes until the last tap, and running it again only adds what's new. The plan, and what Arc keeps where, is in [arc-import.md](arc-import.md).

- **Ways in.** Settings ▸ **Coming from Arc** ▸ **Bring in from Arc…**, in its own section after Links. Or "Bring in from Arc" in the command bar, which "import" finds too.
- **Start.** On a Mac with Arc on it, **Choose Arc's folder…** opens the Mac's own panel on Library ▸ Application Support ▸ Arc, with one button: **Use this folder**. The grant covers this one read; Spine keeps nothing, so it asks again next time. Reading copies Arc's history first, so the sheet says "Reading Arc's folder…" for a moment. A folder with no Arc data says so in a sentence and stays on this screen.
- **No folder to read.** On iPhone and iPad, and on a Mac without Arc, the button is **Use an export file…**: the Markdown from Arc ▸ Settings ▸ Export data, or a copy of StorableSidebar.json sent over by AirDrop. The Mac offers it too, as **Use an export file instead…**. The export has no tab names, history or archive.
- **Passwords stay where they are.** The sheet says how to move them: export from Arc, import into the Passwords app.
- **Found in Arc.** A switch for each Space, with its emoji, what it brings ("27 tabs, 8 folders"), and where it lands: "Joins your Personal" or "A new Space". The cloth chip opens the seven bindings. A new Space starts on the cloth nearest its Arc colour by hue that no other Space wears; a grey Space, or one with no colour, is Graphite. A Space joining one you have keeps its own cloth unless you pick another.
- **And with them.** Favorites ("3 tabs become Essentials"), History ("898 pages, kept in Personal ▾", with a menu of Spaces), Archive, **Search with Google** (only when Arc's engine is one Spine knows and isn't the one you use now), Link rules, and Favorites from another Arc profile, which starts off. A row with nothing in it doesn't show. A footnote counts anything that couldn't be read.
- **Eight Spaces is the most.** New Spaces past it start off, and their switch stays off until another is.
- **It's all here.** The sheet says what came over in numbers, and the window is already on the first Space that came in. Arc's extensions follow, each with **Add**, which opens its Chrome Web Store page in a new tab and puts the sheet away. One you already have says "Added". If something goes wrong, the sheet says what in a sentence and nothing changes.

**How it merges**

- **Spaces join by name**, ignoring case and the space around it. Arc's Personal goes into Spine's Personal and takes Arc's emoji. The rest are new.
- **Arc's order holds.** Tabs and folders stay interleaved, folders nest, and empty folders stay. What comes in lands after what the Space already has.
- **No duplicates.** An address already in Essentials isn't added to Essentials again. An address pinned anywhere in a Space's Pinned, folders included, isn't pinned there again. Two tabs with one address in Arc both come in: they're yours.
- **Names come too.** A tab you renamed in Arc keeps that name; the page's saved title comes as its title. A `javascript:` tab comes in as a bookmarklet.
- **Split views become Pairs.** The first two panes pin in place as a Pair; any others come in as tabs beside it. A bookmarklet is never half a Pair.
- **Favorites.** The default profile's become Essentials. Another profile's, if you switch them on, go into a folder called Favorites in the first Space that comes in.
- **History** goes to one Space: the first that comes in, or the one you pick. Pages that Space already has are skipped, and history keeps its newest 3,000 pages, every Space's together.
- **Archive.** Each archived tab keeps its date and goes back to the Space its Arc Space became.
- **Link rules** come in when they name a Space that's coming in. Arc's "most recent Space" rule is what Spine does already, so it's dropped.
- **Running it twice is safe.** ArcImport.json, beside the rest of Spine's state, remembers what each Arc Space, folder, tab, archived tab and rule became. A second run adds only what's new in Arc. Something you deleted or moved after an import never comes back, and a Space you deleted stays out of the list.
- **Profiles.** A new Space that was on one of Arc's other profiles gets a Spine profile of the same name, made if it isn't there, so its sign-ins stay apart here as they did. Arc's default profile is Main. Sign-ins themselves don't come over.
- Design: Paper page **Coming from Arc**, board "Import — Bring in from Arc".

### 4.21 Tab actions

The small moves you make on a tab a dozen times a day: copy its link, open it twice, clear out Today, send a kept tab back where it belongs. Arc has them, and hands coming from Arc reach for the same keys.

- **Copy Link.** ⇧⌘C copies the address of the tab in the focused window. It's also on every tab's menu, on the address's menu, on a Glance's, and in the command bar. All of them run the same code, so a link copies the same way wherever you ask.
- **Trackers stay behind.** The copy loses the parameters that only say where a click came from: `utm_…`, `fbclid`, `gclid`, `dclid`, `msclkid`, `mc_eid`, `igshid`, `_hsenc`, `_hsmi`, `mkt_tok` and the other well-known ones. Everything else stays as written, in its order, and so does the `#anchor`. Only the copy is cleaned; the page stays on the address it had.
- **Copy Link as Markdown.** ⇧⌥⌘C copies `[title](address)`. The title is the one the Spine shows, so a tab you named copies under your name. Square brackets in the title are escaped and round brackets in the address become `%28` and `%29`, so the link parses wherever you paste it.
- **The address says so.** For a moment the URL pill reads "Link copied" or "Copied as Markdown" in the accent, then goes back to the site's name. A pill that had stepped aside comes back to say it. In a Pair, the bar of the window the link came from says it. VoiceOver speaks it.
- **Duplicate tab.** On every tab's menu, in the Tabs menu and in the command bar. It opens the address the tab is on as a new Today tab and shows it. A Today tab's copy sits right below it. A Pinned tab's or an Essential's copy lands at the top of Today (for an Essential, in the Space on screen), and the kept tab stays where it is. The copy takes the page's title; a name you gave the original stays with the original.
- **Archive other Today tabs** and **Archive Today tabs below**, on a Today tab's menu. The first shelves every other Today tab in the Space; the second shelves the ones listed below it. Pinned and Essentials are never touched, and a Pair's partner stays with its tab. The tabs go the way the countdown sends them: rows tilt onto the shelf together, the Today label says how many went, and each waits in the Archive to be reopened.
  - If the page on screen is one of those going, the tab you asked from takes the window.
  - A tab on screen in another window stays.
  - Each item shows only when it has tabs to shelve.
- **Archive Today Tabs** is ⇧⌘K in the Tabs menu: the command bar's "Archive all Today tabs", with a key. Tabs on screen stay, as before.
- **Back to the saved address.** A Pinned tab or an Essential keeps the address it was kept at while you browse away in it. **Back to the saved address** loads that address again: on the tab's menu, in the Tabs menu for the tab in the focused window, and in the command bar. The tab's menu and the command bar offer it only once the tab has left that address; the Tabs menu item stays grey until then.
  - Resting where the saved address redirects to counts as being there. So does moving within the page (its `#anchor`).
  - Today tabs follow the page, so they have nowhere to go back to.
- **Send Pinned tabs back.** One command for the Space: every Pinned tab that has wandered, folders included, goes back to its saved address. It's in the command bar, where "reset" finds it too, and in the Tabs menu as **Send Pinned Tabs Back to Their Saved Addresses**. Essentials and other Spaces are left alone. An unloaded tab opens on its saved address the next time you pick it.
- **Bookmarklets** have no page, so none of this is on their menu.
- **By touch and by key.** Every action is on a long-press menu or in the command bar on iPhone Duo and iPad, and in the menu bar on iPad and Mac.
- Design: no board of its own. The menus, the command bar rows and the pill's "Link copied" are the existing components.

### 4.22 Downloads

A file you save from the web goes to disk, shows up in one list, and tells you how it went. One list for the whole app, whichever window started it.

- **What downloads.** A response the page can't show, a response the server marks as an attachment, and a link with the `download` attribute, which keeps the name the link gives it. A file a page makes itself (a blob) downloads too. The page you were on stays put.
- **Where files go.** On the Mac, your Downloads folder. On iPhone and iPad, Spine's own Downloads folder, which the Files app shows under Spine. A name that's taken gets a number: `report.pdf`, then `report 1.pdf`. Spine doesn't ask where to save.
- **The Downloads view.** A sheet in the manner of the Archive: grouped by day (Today, Yesterday, then the date), newest first, searchable by name or site. Each row has the file's name, the site and the size.
  - **Running.** A ring and a bar fill as the file comes down, with "14.9 MB of 25.2 MB" beside the site. A server that doesn't give a size gets "1.4 MB so far" and a bar that breathes. × cancels.
  - **Done.** Tap the row, or **Open**. The Mac opens the file in its default app; iPhone and iPad show it in Quick Look.
  - **Failed.** The row says why in madder, in a sentence: "The connection dropped partway.", "You’re offline.", "There isn’t enough room to save it." **Resume** picks up where it stopped when the server allows it; otherwise **Try again** starts over.
  - **Cancelled.** **Download again** starts over.
  - **Moved or deleted.** A finished file that's no longer where Spine saved it says so, and offers **Download again** in place of Open. The list checks when it opens and when Spine comes back to the front.
- **Each row's menu** (the ⋯, a right-click or a long press): **Open**, **Show in Finder** on the Mac or **Share…** on iPhone and iPad, **Copy link**, **Remove from list**. Removing a row leaves the file alone.
- **Clear list** empties the list of everything that has stopped, and says so in place: "Cleared. Your files stay where they are." Running downloads stay.
- **The Spine says when something is downloading.** It shows while a download runs, for a few seconds after it finishes, and after a failure until you open the list. The rest of the time it isn't there. Tap it for the Downloads view.

| Spine | What shows |
|---|---|
| **Sidebar** | One line above Search or command: a ring, the file's name, and the percentage. Finished, a tick and "Downloaded". Several at once read "3 downloads". |
| **Spines** · **Rail** | A disc at the foot of the strip, above »: the ring around an arrow, then a tick. |
| **Hidden**, the cover, a phone, a narrow window | A glass disc in the page's lower left corner, the side the Spine comes in from. The overlay Sidebar carries the line. |

- **A failure gets a word.** The line reads "Failed" in madder, the strip's disc carries "Failed" beneath it, and the glass disc widens to "Download failed". With another download still running, the count sits beside the ring: "1 failed".
- **Ways in.** History ▸ **Downloads** (⇧⌘J), "Show downloads" in the command bar, and the indicator.
- **The list survives a relaunch.** It's saved in `downloads.json` beside the rest of Spine's state, newest 500. A download cut off by quitting comes back as failed: "Spine quit before this finished." The indicator says so until you look.
- **No half files left behind.** A download that's cancelled, or fails with nothing to resume, takes its partial file with it. One that can resume keeps its partial until you resume it, remove it, clear the list or quit.
- **Sign-ins hold.** A retry runs with the profile the download first used, so a file behind a login still comes down. If that profile is gone, it uses Main.
- **Local to the device.** The list doesn't sync.
- Out of scope here: choosing the folder, "ask where to save", renaming a file.
- Design: no Paper board yet. Built from the Archive view's layout and the Spine's own parts.

### 4.23 Sound and Picture in Picture

A tab that's making noise says so, and one click quiets it. On iPhone and iPad, a video you're watching follows you when you switch tabs.

- **The speaker.** A tab playing sound wears a speaker wherever it shows: at the end of its row in the Sidebar and in a folder's card, and as a badge on the favicon's lower corner in Essentials, Spines, the Rail and each half of a Pair. Nothing moves to make room. A row's title gives up 28pt at its end; the badge sits on the icon. Tabs you aren't looking at wear it too.
- **What counts as sound.** An `<audio>` or `<video>` that is playing, with its volume up, an audio track, and no mute from its page. A muted video that plays itself and a clip with no audio track don't count. Frames count, same-site or not, and so does an `Audio` a script plays without ever adding it to the page.
- **Mute.** Click or tap the speaker and the tab goes quiet. The mark becomes a struck speaker, and stays for as long as the tab is muted and its page has media, playing or paused. Click it again to hear the tab. **Mute tab** and **Unmute tab** are also in the tab's menu, in the Tabs menu as **Mute Tab** (no shortcut), and in the command bar, where the command leads while the tab is playing.
- **A mute holds.** It covers every frame, media that starts later, and every page the tab goes on to. It ends when you unmute, close the tab or quit. Mutes aren't saved.
- **The page doesn't see it.** A muted tab's page still reads its own `muted` as it set it, so a site's player doesn't show the mute, save it or fight it. Unmute, and each element goes back to what its page last asked for.
- **Picture in Picture** (iPhone and iPad). Tabs ▸ **Picture in Picture** (no shortcut), the tab's menu and the command bar send the page's main video to the system's Picture in Picture window, and bring it back. The main video is the one that's playing; between two, the larger. The command shows when the page has a video with a picture.
- **Take video with you.** On by default (§4.11). Switch away from a tab whose video is playing and the video moves to Picture in Picture. Come back and it goes home. The video stays put when it's paused, when the page only has audio, when the video is silent or muted by its page, and when the tab is still on screen as the other side of a Pair or in another window. A video you sent out yourself stays out when you come back.
- **A playing tab keeps its page.** A tab that's playing, or whose video is out, doesn't unload at 30 minutes (§4.2).
- **The Mac has the speaker and mute, and no Picture in Picture.** WebKit keeps Picture in Picture off in a Mac app's web views, and the switch isn't public API. The menu item, the command and the setting don't show there.
- **How it knows.** WebKit's public API reports none of this per tab, so each page reports it. A script in every frame watches the page's media elements and tells the app when something changes. It can't see Web Audio, which makes sound with no media element: a page that plays that way wears no speaker, and a mute doesn't reach it.
- **Background sound on iPhone and iPad.** The app declares the `audio` background mode, which Picture in Picture needs. With it, a page's sound keeps playing when Spine goes to the background, as it does in Safari.
- Design: no Paper board yet. The speaker is built from the Spine's row and icon tokens.

### 4.24 History

Every page you visit, by day, in one place. Before this, history only surfaced as command-bar results, and the only way to remove any of it was to clear all of it.

- **A sheet like the Archive.** Days run newest first, and so do the pages in each day: Today, Yesterday, then the date. A row has the site's icon, the page's title, the site and the time of the last visit that day. A page you visited on three days shows under all three.
- **It opens on the Space in front.** Spaces keep separate histories, and that holds here. The line under the title says whose history is showing ("Pages you visited in Work"). Its menu switches to **Every Space**, where each row also names its Space. With one Space there's no menu.
- **Search matches title and address.** Every word you type has to be in one or the other. Case and accents don't count. When nothing in this Space matches and another Space has a match, **Search every Space** is one tap away.
- **A row opens its page** as a new Today tab in the Space in front, and the sheet closes. If a tab in that Space, or an Essential, is already on that address, Spine switches to it.
- **A row's menu** (right-click, or touch and hold): **Open**, **Pair with current tab**, **Copy Link**, **Remove from History**. In a Pair, **Open in other pane** opens the page beside the focused tab. On touch, swipe left for Remove and Copy Link, right to pair the page with the current tab.
- **Removing comes in three sizes.** One row: that page's visits on that day, gone without a question. A day: the ⋯ on the day's label, **Remove This Day…**. A stretch of time: **Clear…** beside Done, with the last hour, today, or all of it. A day and a clear ask first, in the usual confirmation, and say what goes and from where. Each acts on what the sheet shows: one Space, or every Space. During a search the days lose their menu, since removing a day would take pages that aren't on screen.
- **History only.** Cookies, sign-ins, caches and the archive stay. Settings ▸ Clear browsing data still clears everything.
- **Removing trims.** A page keeps the visits outside what you removed, and its count drops by what went, so a site you open daily keeps its place in Frequent after you clear the last hour. A page with no visit left goes. A page with more visits than its ten kept times, and none of those left, stays at its first visit, unless that went too.
- **Removals sync.** With sync on, a removed page's record is deleted from iCloud and a trimmed page's is rewritten, so your other devices lose those visits on their next fetch. The confirmations say so. Sync adds visits up and never drops one, so a device that hadn't heard can send a removed visit back. The device that removed it remembers for 90 days and drops it again, which takes it off the others again. [sync.md](sync.md) has the details and the limits.
- **Ways in.** History ▸ **Show History** (⌘Y). **Show the Archive** moves to ⇧⌘Y. The command bar has **Show history**, next to **Show the archive**. Without a keyboard the command bar is the way in, as it is for the Archive.
- **Empty.** "No history", and "Pages you visit in Work land here, newest first." When other Spaces have history, **Show every Space** sits under it.
- No Paper board yet. The sheet is built from the Archive's parts and the same tokens.

### 4.25 Private windows

A window that keeps nothing. Use it to sign in to a second account, shop for a gift, or look something up without it joining your history. Close it and it's gone. Arc calls this Incognito.

- **Opening one.** **New Private Window** (⇧⌘N) sits beside New Window in the File menu and in the command bar: type "private", or "incognito". On the Mac and iPad it opens a second window. An iPhone shows one window at a time, so there the private window takes the ordinary window's place. The ordinary window waits behind it exactly as it was: same tabs, same Pair, same Spine.
- **It keeps nothing.** Its pages run on a data store that lives in memory. Each private window has its own, no other window shares it, and it goes when the window closes. Two private windows don't share sign-ins either.

  | An ordinary window leaves | A private window |
  |---|---|
  | Cookies, sign-ins, local storage, caches | In memory only, gone on close |
  | History | Records nothing |
  | The Archive | Shelves nothing. Its tabs have no countdown |
  | Saved tabs and window layout | Saves nothing. It doesn't come back after a quit, and the system doesn't restore it |
  | Closed tabs for ⇧⌘T | ⇧⌘T works while the window is open, then forgets |
  | The favicon cache | Icons stay in memory, fetched without the app's shared cache or cookies |
  | Open tabs on your other devices, history in iCloud | Publishes nothing |
  | The app switcher's picture of the window (iPhone, iPad) | Graphite cloth and the word Private |

- **One list in the Spine.** A **Private** header, then **Open tabs**. No Essentials, no Pinned, no folders, no Spaces to switch. Sidebar, Spines, Rail and Hidden all work, and the window keeps its own Spine width. A tab's menu offers Rename, the Pair and Close.
- **The command bar searches, goes and switches.** It searches the web, goes to addresses and switches among the window's own tabs. It offers Reader, Rename tab, the Pair, New tab, the Spine's widths and the private-window commands. Pinning, moving, archiving, Settings, the import, extensions, Spaces and folders are left out.
- **It suggests nothing from your history.** History belongs to a Space and a private window is in none. People open one to keep things apart, often with someone else looking at the screen. So Frequent, Recent, History and tabs on your other devices stay out of its command bar.
- **The Pair, Glance and Reader work.** A Glance uses the window's data store. Reader pages get a cookie-free store of their own, shared with no other window's Reader.
- **Extensions are off.** No content scripts, no buttons. An extension never learns a private window exists.
- **Links from other apps never open in it.** Neither do Handoff pages, and link rules route as they always do: to an ordinary window. On the Mac and iPad the link goes to an ordinary window, and opens one if none is open. On iPhone the ordinary window comes forward with the link and the private window waits behind it. **Back to the Private Window** in the command bar returns to it, tabs as you left them.
- **Nothing crosses the line.** A tab or link dragged out of a private window can't be dropped on an ordinary one, and the other way round. The drop is refused.
- **It says what it is.** A private window wears graphite cloth whatever your Spaces wear. The Spine's header reads Private. A **PRIVATE** mark sits in the address pill on iPhone and the Mac, and in the iPad's bar, so the window still says so with the Spine hidden. Each window of a Pair names it in its bar. A blank tab reads "A private page" and says what the window keeps. The Mac's window is titled Private.
- **Closing it.** Close the window, press the × in the Spine's header, or pick **Close the Private Window** in the command bar. Its tabs close and its data store goes. Nothing asks first, and nothing brings it back. On iPhone the ordinary window returns as it was.
- **Downloads stay.** A file you download from a private window is yours: it lands in Downloads and stays there.
- **Settings stay with ordinary windows.** A private window has no Settings, Archive or Space editor. A setting you change in an ordinary window reaches open private windows at once: tracker blocking, theme, search engine, Reader's type. Clear browsing data leaves open private windows alone; closing them clears them.
- **What it protects against.** People who use this device after you. Your own history, Archive and sync. Sites recognising you from cookies you already had: a private window starts with none.
- **What it doesn't.** Sites still see your address and can fingerprint your browser. Your network, employer and provider still see where you go. Sign in and the site knows it's you. Downloads stay on disk. Someone looking at the screen sees the page. With "Hide controls while reading" on and the controls swiped away, nothing on screen says Private until they come back.
- **Free.** Private windows aren't Pro.
- Design: no Paper board. It's built from parts the design language already has: the graphite binding, the Space header, the tab rows, and the command bar's Space mark for the PRIVATE mark.

### 4.26 Web Inspector

For people who build for the web: Spine's pages open to WebKit's Web Inspector. One switch, off by default.

- **The switch.** Settings ▸ **Developer** ▸ **Web Inspector**, in a section of its own above About. It persists with the other settings.
- **What it reaches.** Every page: tabs, both sides of a Pair, Glance cards and Reader. Pages already open change at once, with no reload, and new ones start that way. Turn it off and they all close to the inspector again. Extensions keep their own rules.
- **iPhone and iPad.** Pages show in Safari's Develop menu on a Mac the device is connected to. That's the whole feature there, and the row says so. Apple asks for two more switches: the Develop menu in Safari on the Mac (Safari ▸ Settings ▸ Advanced), and Web Inspector on the device (Settings ▸ Apps ▸ Safari ▸ Advanced).
- **Mac.** Pages show in Safari's Develop menu too. The page's right-click menu ends with **Inspect Element**, which opens WebKit's own inspector on what you clicked.
- **Links.** A right-click on a link is still a Glance (§4.6). Hold ⌥ and right-click, and the menu is Inspect Element alone. ⌥-right-click does the same anywhere on the page, even where a site puts up a menu of its own.
- **The inspector stays with its page.** It docks below the page it inspects. Switch tabs and it leaves with the page; come back and it's there. An inspector that's open when you turn the switch off stays until you close it.
- **Off is the browser as it was.** No Inspect Element, and ⌥-right-click on a link is a Glance like any other.
- **No menu command.** WebKit has no public way to open the inspector from a command, so there's no Show Web Inspector item and ⌥⌘I stays free. Inspect Element is the way in.
- **Not here.** View Source, a console of Spine's own, user-agent switching and per-site developer modes.
- **How.** Each page view's `isInspectable` follows the switch. On the Mac, Inspect Element comes from WebKit's `developerExtrasEnabled` preference, set by key-value coding, and a message handler that exists only while the switch is on tells the page's script to let ⌥-right-click through.
- Design: no Paper board. The row is a Settings switch like the others.

### 4.27 Reusing open tabs

Arc switches to a page that's already open instead of making a second tab. Spine does the same.

- **Links.** Clicking a link to a page already open in this Space or an Essential brings that tab forward instead of navigating or opening a copy. The exact page counts: the query is part of it, the `#fragment` isn't. When more than one tab shows it, the one used most recently wins; the tab you clicked in never counts as its own match.
- **Entering an address.** The command bar's top hit is the open tab, marked **Switch**, when what you typed is already open. A search still searches, even if an earlier search left the same results page open.
- **Forcing a copy.** ⌘-click or middle-click a link, or hold ⌘ on Return in the command bar, to open a new tab anyway. On a blank new tab, ⌘-Return still uses that tab.
- **What stays in front.** A Glance from a Pinned or Essential tab still peeks; a link inside a Glance stays in the card. A script's `window.open` always gets its own tab, so sign-in windows keep their opener. Reader links follow the same rule. Links from other apps reuse an open tab too.
- **How.** `TabReuse` in `Spinebrowser/Model/TabReuse.swift` decides the match; the command bar and `WebEngine`'s navigation and new-window delegates apply it. `Tools/TabReuseCheck` covers the rules.

### 4.28 Location

A page that wants your location has to ask, and you answer for that site.

- **Two yeses.** The site asks first. The first time you allow any site, the system asks about Spine too.
- **On the Mac, Allow lasts as long as the page stays loaded in that tab.** Reloading doesn't ask again. A new tab does. Nothing is saved.
- **Frames ask as themselves.** A frame needs the page's permission before it can ask, and the prompt names the frame's own site and the page it's in.
- **Background tabs wait.** The question comes up when you get to the tab.
- **Location off for Spine in System Settings?** After you allow a site, Spine says so and opens the right pane.

WebKit supplies the location on iPhone and iPad. On the Mac it has no source and no public way to add one, so Spine shows the prompt and a page script collects the position from Core Location. WebKit still checks every request first. `Tools/LocationCheck/run.sh` tests the rules against real pages.

### Explicitly out of MVP

- AI features (Browse for Me, summaries, smart archive)
- Boosts / per-site customization
- Easels / Notes / capture
- Sync across devices
- Extensions

---

## 5. Information architecture

```
App
├── Space 1..8 (active space drives both panes)
│   ├── Pinned Tabs []
│   └── Today Tabs []  (auto-archive timer)
├── Essentials []        (global)
├── Archive              (grouped by day)
├── History              (per Space, grouped by day)
└── Panes
    ├── Left pane  → active tab id
    └── Right pane → active tab id
```

Tabs are scene-agnostic entities; panes are views onto tabs. Closing a tab in one pane promotes the pane's most-recent tab.

---

## 6. Key flows

**First run (≤90 seconds):**
1. Pick two space themes (Personal/Work presets).
2. "Tabs clean themselves up after 12 hours — pin what you want to keep." (one screen, skippable)
3. Land in dual-pane: left = sidebar, right = welcome page with three gestures to try (open in other pane, command bar, glance).

**Research flow (the demo):**
1. Search in command bar → results on right pane.
2. Long-press a result → "Open on other screen" — wait, results are right; link opens left. Sidebar auto-collapses to an overlay strip; both panes now show content.
3. Compare; drag the left pane's tab into Pinned.
4. Walk away. Tomorrow, unpinned tabs have auto-archived; pinned research remains.

**Fold flow:**
1. User folds to single screen mid-session.
2. Right pane's tab becomes the visible tab; left pane's tab drops into Today (badge indicates "other screen's tab"); sidebar becomes edge-swipe overlay.
3. Unfold: both panes restore exactly — scroll, form state, everything.

---

## 6.5 Device geometry (verified)

iPhone Duo display specs (per App Store Connect rendered sizes ÷ @3x):

| Display | Points | Aspect | Size class |
|---|---|---|---|
| Inner (unfolded) | 669 × 951 | 1.42 | Regular × Regular, both orientations |
| Outer (folded/cover) | 466 × 678 | 1.45 | Compact × Regular (portrait) |
| iPhone 18 Pro (reference) | 402 × 874 | 2.17 | — |

Consequences:
- Each unfolded "page" is ~466 × 678 — the same shape as the cover screen. Folded and unfolded pages are geometrically continuous; folding parks one page, it does not resize it.
- The inner display is squat (1.42 vs 2.17). Single-column phone layouts stretched across it look wrong — the Duo posture layouts (§4.4) are the default, not an enhancement.
- Inner display reports Regular width with the phone idiom — idiom-based layout gates never fire; gate on size class.
- Common wrong answer: 626 × 890 (panel pixels ÷ 3). Use 669 × 951 (rendered ÷ 3).
- Posture geometry: open book = two 466×678 pages, vertical hinge (951×678 overall, landscape). Tabletop/flex = device rotated 90°, hinge horizontal across the 669pt width: two 669×466 halves, content top, controls bottom.

**System UI placement (verified 2026-11-15 against Apple's Duo tech talks, the HIG, and Xcode 27.2 simulator measurements):**
- **The inner display is one continuous screen**, 951×669 when held open, with 55pt corner radii. The crease is a `.division` reserved region at x 455.5–495.5 (40pt). It's inactive when flat and active only when partially folded.
- **The status area is the top of a right-hand column, not a top strip.** It's an 84×124 occlusion at x 867, y 0, with the clock stacked above a circular battery/Wi-Fi ring (tap the ring for Control Center).
- **App controls stack vertically under the status area**, as 48pt circles centered at x ≈ 902.5. The order is back/close, then the prominent action, then the toolbar groups; a tab bar sits at the bottom, ending 24pt above the edge. They are icon-only.
- **Safe area:** right 84, bottom 34, top 0, left 0. Layout margins are leading 20, trailing 84. There is no permanent Dynamic Island on the inner display.
- **The inner camera sits under the display** at x 677, y 21 (58×37), as an occlusion region that's present only while the camera is on.
- **Apple's sidebar opt-in** is 280pt on the left, which gives an Arc-like layout: tabs on the left, system controls on the right. Safari opts out of vertical bars on the open display and uses a top bar instead; we take the sidebar route.
- **Cover display (466×678):** the hinge is on the left. The camera / Dynamic Island is top-right, with the clock and status ring below it in an 84×174 column at x 382. Content is 382pt wide; the bottom inset is 34.
- **Open, upright (669×951):** bars go horizontal again. Status is top-right (144×82), the top inset is 82, and the crease is horizontal at y 455.5–495.5.
- **Split View** is a fixed 50/50 with the divider on the crease. Each app's controls go on its outer edge, and each half gets about 475pt. Closing returns to one app at a time.
- **Hardware:** Touch ID is in the side button (right edge when open); there's no Face ID. The UI favors right-handed use.

## 6.6 Design files

Paper file **Spinebrowser** (https://app.paper.design/file/01M7FY98GFMEZV8Y6CCC1S8F2Q):

- **Design Language:** Principles · 01 Color (the reading room, Bindings) · 01b Light & dark · 02 Typography · 03 Space & motion · 04 Device & system UI · 05 The Spine (all four states).
- **Modes v2 — Postures & the Spine:** 01 Open flat · Sidebar · 02 Spines at night · 03 The Pair, drag between windows · 04 Pair + Spine overlay · 05 Glance & command bar · 06 Closing → cover storyboard · 07 Cover Shelf · 08 Book with thumb index · 09 Laptop console · 10 Open upright · 11 Pairs kept, one row in the Spine · 12 Drag a tab onto a window · 13 Drag a link across the Pair · 14 Command bar, history & completion.
- **Settings:** 00 cover · 01 Settings, day, open flat · 02 Settings, night, open flat · 03 Open from the command bar.
- **iPad — no fold:** 01 Landscape · Sidebar · 02 The Pair, no crease · 03 Portrait · Spines · 04 Stage Manager, two windows · 05 Keyboard, menu bar, pointer.
- **Mac — no fold:** 01 Window with the Sidebar · 02 Spines · 03 The Pair · 04 Command bar and Glance · 05 Settings · 06 Pointer and right-click · 07 App icon.
- **Modes v1:** superseded. It used a two-screen model and a standard iPhone status bar.

## 7. Technical architecture

- **Platform:** Swift + SwiftUI (chrome/UI) with UIKit on iOS and AppKit on the Mac; **WKWebView** per pane. One model and one set of views back both targets, with a platform layer for the web view hosts, clipboard, images and text input. iOS/iPadOS is one target; macOS is a second target sharing the same sources. The Mac ships on the Mac App Store with universal purchase and the same Pro entitlement.
- **Process isolation:** separate `WKProcessPool` per pane; shared `WKWebsiteDataStore` in MVP (per-space data stores land with Profiles later — design the seam now).
- **Tab model:** single source of truth; panes and scenes render onto it. No tab state in view controllers. A shared `Library` holds spaces, tabs, Pairs, the archive, settings and the web views; each window's `BrowserStore` holds its panes, Spine and Pair, and saves under the window's scene id. A web view shows in one window at a time.
- **State restoration:** persist per-pane navigation state, scroll offsets, reader state; restore across launch and geometry change.
- **Scenes:** `UISceneSession` multi-scene support; one-window-spanned vs two-window modes behind an abstraction layer.
- **Seam geometry:** if/when Apple exposes viewport-segment APIs in WebKit, adopt; until then compute hinge zone from display geometry and keep a safe inset (never place interactive UI within it). Optionally inject segment info into pages via `WKUserScript` + CSS env polyfill.
- **Content blocking:** `WKContentRuleList` compiled at launch from a bundled list and toggled per user setting across every live web view. A per-page blocked count needs WebKit to report blocked loads; public API doesn't, so Settings quotes the list's size instead.
- **Memory budget:** target ≤2 loaded webviews per space beyond the two visible panes; Zen-style auto-unload at 30 min idle.

---

## 8. Design language

- **Chrome-less default:** full-bleed content; a floating URL pill (domain only) is the only persistent chrome, dismissible.
- **Sidebar** (left screen or overlay): blurred material background tinted by space gradient; SF Symbols; 44pt+ touch targets.
- **The seam:** treated as a hard layout boundary. No text, buttons, dialogs, or menus cross it. Media may mask under it in spanned mode.
- **Type:** SF Pro; reader mode offers a serif option.
- **Motion:** spring physics throughout (response ~0.4, damping ~0.8); 60fps floor; reduce-motion honored.

---

## 9. Success metrics (MVP)

| Metric | Target |
|---|---|
| Onboarding completion | ≥80% reach first dual-pane session |
| "Open in other pane" usage | ≥30% of DAU in week 1 |
| Auto-archive retention | ≤5% of users disable it |
| Fold/unfold state loss | 0 reported incidents |
| Cold start to interactive | <1.0s |
| Crash-free sessions | ≥99.5% |

---

## 10. Post-MVP roadmap (ordered)

1. **Profiles / per-space data isolation** (Zen container-binding equivalent). Built: §4.18.
2. **Sync** (end-to-end encrypted; iCloud-first). Built as a Pro feature: see [sync.md](sync.md).
3. **Boosts** (per-site appearance tweaks — tint, fonts, element zap; no JS injection initially).
4. **AI assist** (on-device page summaries; opt-in "Browse for Me"-style answers).
5. **Capture/Easel-lite** (live region capture that links back to source).
6. **Link routing rules** (Arc Air Traffic Control: domain → space). Built: §4.17.
7. **macOS** — the native Mac target (§4.13), shipped with the iPad release through universal purchase.
8. **Import from Arc** — Spaces, Favorites, Pinned folders, names and history. Built: §4.20 and [arc-import.md](arc-import.md).

---

## 11. Risks

| Risk | Mitigation |
|---|---|
| iPhone Duo SDK/geometry APIs unknown until Apple ships | Build against size classes + simulated hinge inset; abstract all seam logic behind one module |
| WKWebView memory with 2+ panes | Aggressive auto-unload; per-pane process pools; hard budget |
| Arc's "novelty tax" (learning curve killed mainstream adoption) | Onboarding teaches 3 gestures only; every advanced feature discoverable but never required |
| WebKit lacks viewport-segment CSS | Polyfill via WKUserScript; never depend on it for core layout |
| Scope creep toward "Arc everything" | §4.10 out-of-scope list is contractual; roadmap items need explicit re-prioritization |

---

*Research: Arc feature inventory, Zen feature inventory, dual-screen/foldable UX patterns (Microsoft Learn, MDN, Android/Samsung foldable docs, Apple multitasking docs). Gathered 2026-11-15.*
