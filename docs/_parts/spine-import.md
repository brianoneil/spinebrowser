# SpineImport: what the readers do, and what docs/arc-import.md got wrong

## For the spec

### Reading Arc

The import reads Arc's own files into a plan first. Nothing in Spine changes until you confirm.

- **Spaces come over whole.** Name, emoji, colour, and the Pinned list in Arc's order, with folders, folders inside folders, and empty folders kept. A Space you never named arrives as "Space 2", numbered within its profile.
- **Tabs keep the name you gave them.** The page's own title comes along separately, so clearing the name later brings it back.
- **Favorites come per profile.** The default profile's become Essentials. Another profile's are listed as extras.
- **Bookmarklets survive.** A pinned `javascript:` link comes over as a bookmarklet. Browser pages (`chrome://`, `arc://`, `about:`, `file:`) and blank tabs don't.
- **Split views stay together.** A split saved in Pinned keeps its panes in order.
- **History keeps its shape.** Each page brings its visit count, first and last visit, and its last ten visit times. Frames and redirects Chromium hides from its own history stay out.
- **The archive keeps when and where.** Each archived tab keeps when Arc shelved it, whether the timer or you did, and the Space it came from.
- **Extensions come as a list.** Each one is named and linked to its Chrome Web Store page. Arc's built-in helpers aren't listed.
- **Search and routing come along.** Arc's search engine, and Air Traffic Control rules that match on a link's address. Rules keyed on the app a link came from don't carry.
- **Damage costs only what's damaged.** A file that won't read leaves its part empty and the rest comes in. Single items that won't read are counted, so the preview says "3 items couldn't be read" instead of failing.
- **The Markdown export works too.** On iPhone and iPad, where Arc's folder can't be reached, the export rebuilds the same Favorites, Pinned tabs and folders. It can't carry Arc's mix of tabs and folders, so each level lists its tabs first, then its folders. Names, emoji and colours aren't in it.

## Corrections to docs/arc-import.md

Checked against Brian's Arc folder on 2026-12-14.

- **History uses a rollback journal, not WAL.** The profile has `History-journal`, no `History-wal`. The reader copies `History` with any `-wal`, `-shm` and `-journal` beside it and opens the copy read-write, so SQLite can replay whichever one Arc left.
- **1,002 pages, but 966 import.** 22 rows are `hidden` (subframes and redirects) and the rest are `chrome://`, `file:` and similar. The reader skips both.
- **192 archived tabs, 190 import.** Two are `arc://` pages.
- **10 of the 20 custom names match the page's saved title.** Arc writes `item.title` when you rename, even to the same text. The reader treats any non-empty `item.title` as a custom name, which gives the doc's 20.
- **"20 of 43 tabs"** is now 44 in the file: 36 Pinned, 6 Favorites across the two profiles, 2 in Today.
- **Profile markers carry a `machineID`** as well: `{"custom": {"_0": {"machineID": …, "directoryBasename": "Profile 1"}}}`. The reader ignores it.
- **Money's Pinned container has an empty `childrenIds`**, so the `parentID` fallback runs on real data, not only on damaged files.
- **Built-in extensions aren't in `Extensions/`.** The four Chromium component extensions (`location: 5` in `Secure Preferences`) load from inside Arc.app. The folder also holds a `Temp` directory, and an extension can have two version folders at once (Capital One Shopping does); the newest wins.
- **Firefox drops empty folders and flattens split views.** The doc says the reader follows Firefox; on those two points it doesn't, by design.
