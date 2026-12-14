# Coming from Arc

Spine is modeled on Arc, so moving over should take one click and keep everything that matters: Spaces, Favorites, Pinned tabs and their folders, the names you gave tabs, and your history. This doc covers what Arc actually stores, what Spine is missing to hold it, and how the import works.

**TL;DR**

- **Arc's "Export data" Markdown is lossy.** It copies Favorites into every Space, mixes them with top-level Pinned tabs, and drops tab names, emoji and colors. Use it as a fallback only.
- **The real source is Arc's own folder on the Mac.** `StorableSidebar.json` has the full tree, and Arc's Chromium profile has history and extensions. Firefox ships an Arc importer built on the same file.
- **Spine needs two things before an import can be faithful:** folders in Pinned, and tab names that stick. The rest maps onto what Spine already has.

---

## What Arc keeps, and where

All of it lives in `~/Library/Application Support/Arc/`.

| File | What's in it | Import? |
|---|---|---|
| `StorableSidebar.json` | Spaces (name, emoji, gradient, profile), Favorites per profile, Pinned and Today trees with folders and split views, custom tab names | **Yes.** The core of the import |
| `User Data/Default/History` | Chromium SQLite: `urls` (count, last visit) and `visits` (every visit) | **Yes** |
| `StorableArchiveItems.json` | Archived tabs with `archivedAt`, `reason` (auto/manual), source Space | Yes, optional |
| `User Data/Default/Extensions/` | Installed extensions, one folder per Chrome Web Store id | Offer to reinstall |
| `StorableLinkRouting.json` | Air Traffic Control rules | Later, with routing |
| `User Data/Default/Preferences` | Chromium prefs: search engine, etc. | Search engine only |
| `SidebarItemsFaviconCache/` | Favicons for sidebar items | Nice to have |
| `User Data/Default/Login Data`, `Cookies` | Passwords and sign-ins, encrypted with the "Arc Safe Storage" Keychain item | **No.** See below |
| `StorableWindows.json`, `StorableCommandBarAdditionalRanking.json` | Window layout, sidebar width, command bar ranking | No |

### Brian's Arc, for scale

This is the data the import has to handle on day one. Counts only.

- **4 Spaces:** Personal 🧠, Money 💰, Treks 🥾, BrainIvy 💼. Three have gradients; BrainIvy has none.
- **Favorites:** Gmail, Perplexity, Claude. A second profile ("Profile 1", synced from another Mac) has its own set with YouTube in place of Perplexity.
- **Pinned:** 36 tabs and 8 folders. Personal holds `Treks` → `Trek - 2026 / 2025 / 2023 / 2024 / Future treks`, plus `Camping` and `Pull Requests`. Folders nest **two levels deep**, and two are empty.
- **20 of 43 tabs carry a name you gave them**, not the page's title.
- **One bookmarklet**, a `javascript:` URL that checks a response header, pinned as a tab.
- **History:** 1,002 pages, 1,476 visits, 225 pages visited twice or more. (Read again at import time: 966 rows, 898 pages once `#fragment` links fold into their page, which is how Spine keeps history.)
- **Archive:** 192 tabs, 87 archived by the timer, 105 by hand. (190 at import time: the archive moves.)
- **Extensions:** Proton Pass, Raindrop.io, Capital One Shopping, Rakuten.
- **Search engine:** Google.
- **One routing rule:** `meet.google.com` opens in the most recent Space. Other apps' links open in Little Arc.
- **No** Boosts, Easels or Notes.

### Why the Markdown export falls short

Lay the export next to `StorableSidebar.json` and the gaps show:

- **Favorites repeat.** Gmail, Perplexity and Claude sit under `## Favorites` in all four Spaces. They're one global set.
- **Pinned leaks into Favorites.** Personal's `## Favorites` lists 13 links. Three are Favorites; ten are top-level Pinned tabs.
- **Order flattens.** In Arc, Personal's Pinned list interleaves tabs and folders. The export puts loose tabs first.
- **Names, emoji and colors are gone.** Every tab comes back as a bare URL.

The Markdown can still be reconstructed well: a link under `## Favorites` in **every** Space is a Favorite, and the rest are that Space's top-level Pinned tabs. On Brian's file that rule recovers the JSON's split exactly. It stays the path for iPhone and iPad, where Arc's folder isn't reachable.

---

## What Spine needs first

Ranked by how much of Brian's Arc they unlock. **All seven are built**, on the `t3/arc-parity` branch. Each section below is the brief it was built from; the spec has what shipped.

| # | What | Where it's specified |
|---|---|---|
| 1 | Folders in Pinned | [§4.14](mvp-spec.md), sync in [sync.md](sync.md) |
| 2 | Tab names that stick | §4.15 |
| 3 | Bookmarklets | §4.16 |
| 4 | Search engine choice | §4.5 and §4.11 |
| 5 | Split views as Pairs | In the import (below) |
| 6 | Link rules | §4.17 |
| 7 | Profiles | §4.18 |
| — | Reordering by drag | §4.19 |

### 1. Folders in Pinned (P0)


Eight of Brian's folders hold 17 of his 36 Pinned tabs, nearly half. Without folders the import dumps them into one long list, and that's not his browser anymore.

- **Model.** A `Folder` with `id`, `spaceID`, `parentID` (nil at the top), `title`, `isOpen`, and an order. `BrowserTab` gains `folderID`. Pinned becomes an ordered tree of tabs and folders, so the top-level interleaving survives.
- **Depth.** Arc nests freely. Support any depth in the model and indent the Sidebar to three levels, flattening deeper ones visually.
- **Empty folders stay.** Brian keeps `Trek - 2024` and `Pull Requests` empty on purpose. They're placeholders.
- **The Spine.** The Sidebar shows a folder row with a disclosure. Spines and the Rail need a decision: a folder as one item that opens a popover, or only the open folders' tabs shown. Design it in Paper first.
- **Actions.** New folder, rename, drag tabs in and out, delete (its tabs move up a level).
- **Sync.** A new `Folder` record kind, and `folderID` plus order on `SyncedTab`. Older builds that don't know folders show the tabs flat.

### 2. Tab names that stick (P0)

Arc lets you rename a pinned tab, and Brian did that 20 times. Spine's `BrowserTab.title` follows the page, so a name would get overwritten on the next load.

- Add `customTitle`. `displayTitle` prefers it. Pages never write it.
- **Rename** in the tab's menu and a "rename" command. Clearing the name goes back to the page's title.
- Sync carries `customTitle`. The page's own title stays local, as it does today.

### 3. Bookmarklets (P1)

A `javascript:` link in Pinned or Essentials should run on the page you're on, like it does in Arc. Today `NavigationInput` turns it into a search.

- A kept tab whose URL is `javascript:` is a bookmarklet. Tapping it runs the script in the focused window's page and never opens a tab.
- Run it with `callAsyncJavaScript` in the page's world, the same as typing it into the address bar in Safari.
- Show it with a script glyph instead of a favicon.

### 4. Search engine choice (P1)

Brian searches with Google in Arc. Spine hard-codes DuckDuckGo. The spec already lists a configurable engine for the command bar; build it now so the import can carry Arc's choice. Offer Google, DuckDuckGo, Bing, Kagi, Ecosia, Perplexity, and a custom template with `%s`.

### 5. Split views in Pinned → Pairs (P1)

Arc can save a split view inside Pinned. Brian has none today, but the format supports it, and Firefox handles it. Spine already has the Pair: a two-tab split imports as a Pair, both tabs Pinned. Arc allows up to four panes; the first two become the Pair and the rest import as plain tabs next to it.

### 6. Link routing (P2)

Brian's one rule sends Meet to the most recent Space, which is what Spine does with every outside link anyway, so nothing is lost. The import brings over rules that name a Space and drops the "most recent Space" ones.

### 7. Profiles (P2)

Arc ties Favorites to a profile. In Spine a profile belongs to a Space, and Essentials always use Main. The import uses the default profile's Favorites as Essentials and offers the others' as an optional folder. A Space on another Arc profile gets a Spine profile of the same name, so its sign-ins stay apart here too (sign-ins themselves don't come over).

### Not coming over

- **Passwords.** Arc encrypts them with a Keychain key Spine can't read, and Spine doesn't keep passwords anyway: it uses iCloud Keychain through AutoFill. The import tells you how: in Arc, **Settings ▸ Passwords ▸ Export**, then **Passwords ▸ File ▸ Import Passwords** on the Mac. Brian also has Proton Pass, which offers to come back as an extension.
- **Sign-ins.** Cookies are encrypted and sandboxed. Sites ask you to sign in once.
- **Mute state, unread dots, sidebar width, window layout.** Small, per-device, not worth carrying.
- **Gradients.** Arc's gradients don't fit Spine's fixed bindings. Each Space gets the nearest one (below).

---

## How the import works

**Built.** What shipped is in §4.20 of the [spec](mvp-spec.md). This section is the plan it was built from, with four things that changed along the way:

- **Ways in.** Settings and the command bar. Arc isn't offered on first run: nothing nags.
- **Extensions** are on the last screen, after the import, not in the preview.
- **Space colours.** A Space joining one you have keeps its own cloth. A new one takes the nearest cloth no other Space wears, so on Brian's data Money gets Moss and Treks gets Ochre.
- **The record of what came in** lives beside the rest of Spine's state (`ArcImport.json` in Spine's own data folder). Past eight Spaces, the extra ones start switched off in the preview.

### Where it starts

- **Mac.** Settings ▸ **Bring in from Arc**, and an "import" command in the command bar. If Arc is installed (`NSWorkspace` finds `company.thebrowser.Browser`), first run offers it too.
- **iPhone and iPad.** The same row opens the Files picker. It takes the Markdown export or a copy of `StorableSidebar.json` sent over by AirDrop. With Pro sync on, importing on the Mac brings everything over by itself.

### Reaching Arc's folder

The Mac app is sandboxed and holds `files.user-selected.read-write`. The import opens an `NSOpenPanel` already pointed at `~/Library/Application Support/Arc`, with one button: **Use this folder**. That grant covers the whole read. Nothing is kept, so it asks again next time.

Arc holds `History` open. Copy it with its `-wal` file to a temp folder first, then read the copy.

### The preview

Nothing changes until you confirm. The sheet shows what was found, with a switch per group:

- **Spaces** (one row each, with emoji, the binding it'll get, and its tab and folder counts)
- **Favorites → Essentials**
- **History**, with the page count
- **Archive**, with the tab count
- **Extensions**, each with an Add button that installs from the Chrome Web Store by id
- **Search engine**: "Search with Google, like in Arc"

Then **Bring it in**. When it's done, the Sidebar opens on the first imported Space.

### What maps to what

| Arc | Spine |
|---|---|
| Space title, `iconType.emoji_v2` | Space name, emoji |
| Space gradient (`windowTheme.background`) | Nearest binding by hue; under 12% saturation or no theme is Graphite |
| `topAppsContainerIDs` (default profile) | Essentials |
| Space `pinned` container | Pinned, with folders |
| `list` item | Folder (title from the item) |
| `splitView` item | Pair (first two tabs) |
| `tab` item | Tab: `savedURL`, `savedTitle`, `item.title` → `customTitle` |
| Space `unpinned` container | Skipped. Arc's own timer would have shelved them. |
| `StorableArchiveItems.json` | Archive, keeping `archivedAt` and the source Space |
| History `urls` + `visits` | `Visit`: count, first and last visit, the last ten visit times |
| `chrome://`, `arc://`, `about:` URLs | Skipped |

On Brian's data the binding match comes out as Personal → Lapis, Money → Verdigris, Treks → Verdigris, BrainIvy → Graphite. Two Spaces share a binding; the preview lets you change any of them.

### Merging into what's there

A fresh install already has Personal and Work.

- **Spaces merge by name**, ignoring case. Arc's Personal folds into Spine's Personal and takes Arc's emoji. A Space Spine doesn't have is added.
- **Eight Spaces is the cap.** Past it, the preview asks which to leave out.
- **No duplicates.** A URL already in Essentials, or Pinned in that Space, isn't added again.
- **Running it twice is safe.** The import keeps a map from Arc ids to Spine ids in `Application Support/ArcImport.json`. A second run adds only what's new and never undoes your edits.
- **History has no Space in Arc.** It goes to the first imported Space, Personal for Brian. The preview names the Space and lets you pick another. Spine caps history at 3,000 pages and keeps the most recent.
- **Sync.** Imported Spaces, tabs, folders and history are ordinary records, so they go up on the next sync. Import before turning sync on, or with it on; the merge-by-name rule already handles seeded Spaces.

### Reading the file safely

`StorableSidebar.json` is undocumented and changes between Arc versions. The reader follows Firefox's `ArcMigrationUtils` on these points:

- Swift dictionaries are flat arrays of key, value, key, value. A trailing key with no value is dropped.
- `containers` holds a `global` entry (the main sidebar) and `littleBrowser` entries (Little Arc). Read only `global`.
- Spaces list their containers as `containerIDs` (`"pinned", id, "unpinned", id`) or, in newer files, `newContainerIDs` (`{"pinned": {}}, id`). Read both.
- Children come from `childrenIds`. When that's empty, fall back to items whose `parentID` matches.
- Track visited ids and stop at 32 levels, so a damaged file can't loop.
- Profile markers are `{"default": true}` or `{"custom": {"_0": {"directoryBasename": "Profile 1"}}}`.
- Arc's dates are seconds since 2001, Apple's reference date. Chromium's history times are microseconds since 1601.
- Anything that won't decode is counted and skipped, like Spine's own `LossyArray`. The preview says "3 items couldn't be read" rather than failing.

---

## How it's built

A new local package, `Packages/SpineImport`, keeps the readers pure and testable, like `SpineSync`.

| Piece | Job |
|---|---|
| `ArcSidebarReader` | `StorableSidebar.json` → `ImportPlan` |
| `ArcMarkdownReader` | The Markdown export → `ImportPlan`, with the Favorites rule above |
| `ArcArchiveReader` | `StorableArchiveItems.json` → archived tabs |
| `ChromiumHistoryReader` | History SQLite → visits, through the system `sqlite3` library |
| `ArcExtensionsReader` | Extension ids and names, with `__MSG_` names resolved from `_locales` |
| `ImportPlan` | Plain values: Spaces, folders, tabs, visits, archive, extension ids, search engine. No app types. |
| `Model/ArcImporter.swift` (app) | Applies a plan to `Library`: merge, dedupe, id map |
| `Views/ImportSheet.swift` (app) | Picker, preview and result |

Fixtures: a scrubbed copy of Brian's sidebar and Markdown (URLs swapped for example.com), plus a hand-made file with a split view, a Little Arc container, a `newContainerIDs` Space, a cycle and an untitled Space.

Tests that matter:

- Markdown and JSON readers produce the same Essentials and the same Pinned tree for Brian's data, folder order aside.
- Nested and empty folders survive.
- Custom names win over saved titles.
- `javascript:` survives as a bookmarklet; `chrome://` doesn't.
- A second import of the same file changes nothing.
- Merging into a fresh install leaves one Personal.

## Build order

1. **Folders and custom titles** in the model, Sidebar and sync. Paper boards first: folder rows in the Sidebar, Spines and Rail, plus rename.
2. **`SpineImport`** readers and tests, against the fixtures.
3. **Mac import** from Arc's folder: preview, merge, id map.
4. **Search engine setting**, then wire it into the import.
5. **Bookmarklets.**
6. **History, archive and extensions** in the import.
7. **iPhone and iPad** Files import for the Markdown export and the JSON.
8. Split views as Pairs, and link rules once routing exists.

## Decisions made

- **Folders on Spines and the Rail.** A card that grows out of the folder (§4.14).
- **Where history goes.** One Space: the first that comes in, unless you pick another in the preview. Every Space would triple the count.
- **Other profiles' Favorites.** Off unless you switch them on. They land in a folder called Favorites, not in Essentials.
- **Archive.** All of it. It's searchable and costs nothing to keep.
- **Space colours.** The nearest cloth to Arc's colour that no other Space wears, so two green Spaces don't both come in Verdigris. Changeable in the preview.

---

*Sources: Brian's Arc folder (read in place, December 2026); Firefox's [`ArcMigrationUtils.sys.mjs`](https://github.com/mozilla-firefox/firefox/blob/main/browser/components/migration/ArcMigrationUtils.sys.mjs) and Arc migrator in `ChromeProfileMigrator.sys.mjs`; [`ivnvxd/arc-export`](https://github.com/ivnvxd/arc-export); Helium's [`arc_sidebar_importer.cc`](https://github.com/imputnet/helium/blob/main/chromium/chrome/utility/importer/arc_sidebar_importer.cc).*
