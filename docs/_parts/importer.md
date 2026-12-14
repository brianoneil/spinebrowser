### Bring in from Arc

One sheet brings an Arc browser over: Spaces, Favorites, Pinned tabs and folders, the names you gave tabs, history, the archive, link rules and the search engine. Nothing changes until the last tap, and running it again only adds what's new.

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

**Now out of date in docs/arc-import.md**

- "Where it starts": Arc isn't offered on first run; the ways in are Settings and the command bar.
- "The preview": extensions are on the last screen, not the preview. Link rules and Favorites from another profile are rows of their own.
- "What maps to what": joining Spaces keep their own binding, and new ones avoid cloths already worn, so on Brian's data Money gets Moss and Treks gets Ochre (Personal and Work already wear Verdigris and Lapis), not Verdigris twice.
- "Merging into what's there": the ledger lives in Spine's own data folder (Application Support/Spinebrowser/ArcImport.json), not at the top of Application Support. "The preview asks which to leave out" past eight: new Spaces past the cap start off instead.
- "Brian's Arc, for scale": this Mac's Arc now reads as 966 history rows (898 pages once #fragments drop, which is how Spine keeps history) and 190 archived tabs, not 1,002 and 192.
- "Decisions to make": history goes to one Space (the first in, or the one you pick); other profiles' Favorites go to a folder, off by default; the whole archive comes over.
