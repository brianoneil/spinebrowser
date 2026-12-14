# SpineImport

Reads Arc's data into an `ImportPlan`: plain values, no app types. The app decides how a plan merges into its own model. Pure Foundation plus the system SQLite library.

## Entry points

```swift
let plan = ArcImport.plan(arcFolder: url)       // ~/Library/Application Support/Arc, everything
let plan = ArcImport.plan(markdown: text)       // Arc's "Export data" Markdown
let plan = ArcImport.plan(sidebarJSON: data)    // a copy of StorableSidebar.json
let plan = ArcImport.plan(file: url)            // a picked file, JSON or Markdown, told apart by content
```

None of them throw. A missing file leaves its part of the plan empty. A file that's there but won't parse is named in `plan.unreadableFiles`. Single items that won't read are counted in `plan.skipped`, so the preview can say "3 items couldn't be read".

`ArcImport.defaultFolder` is Arc's folder in the real home folder, even from inside the sandbox. The app still needs the person's grant to read it.

## The plan

- `spaces`: `ImportSpace` in sidebar order. `id`, `name` (untitled ones get "Space N" within their profile), `emoji`, `themeColor` (the average of Arc's gradient as sRGB; the app picks its nearest colour), `profile` ("Default", "Profile 1") and `items`.
- `items` is a tree of `ImportItem`: `.tab(ImportTab)`, `.folder(ImportFolder)`, `.split(ImportSplit)`. Empty folders stay. `allTabs` and `allFolders` flatten it.
- `ImportTab` has `url`, the page's `title`, and `customName` when the person renamed it. `isBookmarklet` is true for `javascript:`.
- `favorites`: one `ImportFavorites` per profile. `plan.favorites(for: "Default")` gives one profile's tabs.
- `visits`: one `ImportVisit` per page, newest first, with `visitCount`, `firstVisit`, `lastVisit` and up to ten `recentVisits`, newest first.
- `archive`: `ImportArchivedTab` with `archivedAt`, `spaceID` and `reason` (`.automatic` or `.manual`).
- `extensions`: `ImportExtension` with the Web Store `id`, resolved `name`, `version` and `webStoreURL`.
- `searchEngineHost`: "google.com", "duckduckgo.com". Chromium's default is Google when none is stored.
- `linkRules`: `ImportLinkRule`, a `match` text and a `destination` (`.space(id)`, `.mostRecentSpace`, `.littleArc`).
- `profiles`: `ImportProfile`, the directory and the display name from Local State, default first.

Only `http`, `https` and `javascript:` URLs survive, trimmed. `ImportURL.normalized(_:)` is the rule.

## The readers

Each one is usable on its own and returns its values with a skipped count (`ImportPart`), or nil when the file isn't readable at all.

| Reader | Reads |
|---|---|
| `ArcSidebarReader.read(_:)` | `StorableSidebar.json` → spaces, favorites, profiles |
| `ArcMarkdownReader.read(_:)` | The Markdown export → the same plan shape |
| `ArcArchiveReader.read(_:)` | `StorableArchiveItems.json` |
| `ArcLinkRoutingReader.read(_:)` | `StorableLinkRouting.json` |
| `ChromiumHistoryReader.read(historyFile:profile:)` | `User Data/<profile>/History`, from a temporary copy |
| `ArcExtensionsReader.read(extensionsFolder:preferences:profile:)` | `User Data/<profile>/Extensions` |
| `ChromiumPreferencesReader.searchEngineHost(preferences:)` | `User Data/<profile>/Preferences` |
| `ChromiumPreferencesReader.profileNames(localState:)` | `User Data/Local State` |

The sidebar rules follow Firefox's `ArcMigrationUtils`: Swift dictionaries as flat key, value arrays; only the `global` container; `containerIDs` or `newContainerIDs`; children from `childrenIds`, then `parentID`; a visited set and a 32-level cap. Two differences: empty folders are kept, and split views stay together.

The Markdown rule: a link under `## Favorites` in every Space is a Favorite, and the rest of that list are the Space's top-level Pinned tabs. Other headings are folders, nested by depth. The export can't carry Arc's mix of tabs and folders, so each level lists tabs first, then folders.

## The merge

`ImportMerge.merge(plan, choices:, into:, ledger:)` takes a plan, the person's `ImportChoices`, a plain `ImportLibrary` snapshot of what the app holds, and the `ImportLedger` from earlier runs. It returns `ImportChange`s in the order to apply them, the new ledger and an `ImportTally`. New things carry ids the merge planned; the app maps them to the ids it really gave with `ImportLedger.remapped(_:)`. `ImportMerge.outlook` says where each Space would land and what it would bring, and `defaultChoices` switches everything on except deleted Spaces and new ones past the cap.

Spaces join by name. Arc's order holds, folders included. An address already in Essentials, or pinned in that Space, isn't added again. An Arc id in the ledger never comes in twice, whether or not its twin still stands.

## Tests

`swift test`. The fixtures are hand-made, synthetic, or scrubbed from a real Arc by `Tests/Support/scrub-arc-fixtures.py`, which swaps every URL for `https://example.com/<n>` and every title and tab name for a number. Set `SPINE_IMPORT_REAL_ARC=1` to also read this Mac's Arc folder and print counts only.
