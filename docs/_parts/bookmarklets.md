### Bookmarklets in Pinned and Essentials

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
