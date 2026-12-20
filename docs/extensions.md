# Chrome extensions

Spinebrowser runs Chrome extensions straight from the Chrome Web Store. This is a working prototype on the Duo, iPad and Mac, on the `chrome-extensions` branch.

## The idea

A Chrome extension and a Safari web extension are the same thing on disk: a manifest, some scripts, some pages. WebKit ships an engine for them, `WKWebExtensionController`, and it answers to `chrome.*` as well as `browser.*`. So we don't write an extension runtime. We feed WebKit's.

That leaves three jobs for us:

1. **Get the extension.** The Chrome Web Store hands out a CRX for any extension id. A CRX is a ZIP behind a signature header. We take the header off and give WebKit the ZIP.
2. **Describe the browser.** Extensions ask about windows and tabs. We answer with thin adapters over `Library` and `BrowserStore`, and tell WebKit when a tab opens, closes, comes forward or changes page.
3. **Show what it asks for.** The extension's button, its popup, the tabs it opens, the yes at install.

## How it's built

| File | Job |
|---|---|
| `Extensions/ChromeWebStore.swift` | Reads an extension id from a store address, builds the download address, unwraps CRX2 and CRX3. |
| `Extensions/ExtensionStore.swift` | Owns the one `WKWebExtensionController`. Installs, loads, switches off and removes extensions. Is the controller's delegate. |
| `Extensions/ExtensionBridge.swift` | `ExtensionTab` and `ExtensionWindow`, what WebKit sees of ours. Presents popups. |
| `Extensions/ExtensionCompat.swift` | Prepares the copy of an extension that runs, with `spine-compat.js` added first everywhere it runs. |
| `Extensions/ZipArchive.swift` | A small ZIP reader, so the archive can be unpacked inside the sandbox and on iOS. |
| `Views/ExtensionsMenu.swift` | The puzzle piece: in the address pill on the Duo, a button in the bar on iPad and Mac. |
| `Views/SettingsView.swift` | The Extensions section. |

Every page shares one `WKWebViewConfiguration`, and that configuration now carries the controller. That's the whole hook for content scripts: WebKit injects them into any page it knows about. An extension's own pages (options, a welcome page) need that extension's configuration, so `WebEngine` picks it when a tab's address belongs to an extension.

Extensions start with the browser, not with the first page, so a window that opens on a blank tab still has its workers running.

Archives live in `Application Support/Extensions/<id>.zip`, beside `installed.json`. The Chrome id is the extension's `uniqueIdentifier`, so its storage survives a relaunch. That id is also what a site names when it messages the extension (Proton's sign-in page does), so it has to be the Chrome one.

A test profile (`SPINE_PROFILE`) gets an `Extensions-<profile>` folder and its own storage identity. A test copy never touches the extensions, or the sign-ins, of the app in use.

## What the browser has to tell WebKit

WebKit only knows the windows and tabs we announce. It reads the list once when an extension loads, and Spine's first window usually doesn't exist yet. Every window after that is announced with `didOpenWindow`; a window that isn't gets no tabs, and a page in it can't be matched to a tab. The page's content scripts then get "Tab not found" for every message they send, and none of them reach the extension. Dark Reader, Rakuten and the sample all hit it.

## The prepared copy

WebKit runs Chrome extensions, but not all of Chrome. So Spine doesn't run the download as it came. It unpacks it to `<id>.spine` and adds one script, `spine-compat.js`, first in the background worker, in every page the extension owns (popup, options, a frame it puts in a site) and in its content scripts. The original zip stays as downloaded. The copy is made on the first load and again whenever `ExtensionCompat.version` changes.

The script does two jobs.

**It keeps `chrome` and `browser` where WebKit looks.** WebKit hands a script its events by reading those two globals, and only if they are WebKit's own objects. Proton Pass swaps both for a `Proxy` a moment after it starts, to keep other scripts away from its API. Chrome doesn't care. WebKit then can't find the extension's API, and delivers nothing to that script, ever: not a message, not a port, not an event. The popup says it is "having difficulties activating" and the worker never hears a word. The script ignores the swap. The extension keeps the real objects it saved, so it works.

**It fills in what WebKit lacks, so a missing API doesn't stop the rest.** `runtime.onUpdateAvailable`, `requestUpdateCheck`, `getContexts`, `ContextType`, `action.getUserSettings`, and an `offscreen` namespace whose calls succeed and do nothing. It also drops the empty `cookies.onChanged` events WebKit sometimes fires, which make an extension that reads `({ cookie }) =>` throw on every change.

`Tools/ExtensionCompatCheck/run.sh` checks the ZIP reader (including archives that try to write outside their folder) and what the preparation changes.

## Using it

- Type "extensions" in the command bar. **Find extensions** opens the Chrome Web Store; **Manage extensions** opens Settings. Both are there with nothing installed.
- The store turns phones away, so its pages are asked for under a desktop browser's name. The layout still fits the window.
- Open an extension's page on the Chrome Web Store. The store's own button, dead anywhere that isn't Chrome, reads **Add to Spine** and works. A script on the store page wakes it and hands the click to the browser. It matches the English label, so other languages fall back to the next way in.
- Or use the puzzle piece, which turns verdigris on a store page. On the Duo it sits in the address pill. On iPad and Mac it's a button in the bar, because the Mac's address grows under the pointer and a button that slides is a bad place to hang a popup. Tap it, then **Add this extension**.
- With extensions running, the puzzle piece lists them, badge and all. Tap one for its popup: a sheet on the Duo's cover, a popover from the button on iPad and Mac.
- Settings ▸ Extensions switches each one on or off. Touch and hold to remove; right-click on the Mac.

## What we checked

On the Duo simulator.

With the sample in `docs/extension-sample` (Manifest V3):

- A content script lands on every page.
- The page messages the service worker and gets an answer, with `sender.tab` filled in.
- `chrome.storage.local` holds across a relaunch.
- `chrome.action.setBadgeText` reaches the menu.
- The popup opens, `chrome.tabs.query` finds the tab in front, `chrome.scripting.executeScript` changes the page.

With Dark Reader, installed from the store through the puzzle piece:

- It installs, opens its welcome page in a new tab (`chrome.tabs.create`), and darkens Wikipedia.
- Its popup works and knows the current site.
- Switched off, new pages load light.

On the iPad simulator, with both: content scripts run, storage holds across a relaunch, the menu lists both, and Dark Reader's popup opens as a popover from the puzzle piece.

On the Mac, through debug probes, because this machine can't record its screen: Dark Reader installs from the store, survives a relaunch, darkens Wikipedia, shows its button, and its popover opens at full size. The puzzle piece sits in the bar beside the address. Real mouse clicks sent into the popover reach its page.

With Proton Pass 1.46, installed from the store on the Mac, through the debug probes:

- Its background worker starts and stays up, and its popup shows the real sign-in screen. Before, the worker died on a missing API and the popup said it couldn't activate.
- **Sign in with Proton** opens `account.proton.me/pass`, and a message sent from that page reaches the worker. Sign-in comes back through that path.
- Next to Dark Reader (it darkens a page), Rakuten (its badge counts), Capital One Shopping, Link Trail and ColorZilla, all loaded together. The errors they threw at start-up are gone.

Not checked: signing in, and autofilling a saved login. Both need a Proton account.

To install without the UI, launch a debug build with `-SPINE_INSTALL_EXTENSION <id or path to a zip>`. Ids and paths can be comma-separated. On the Mac it's an environment variable of the same name, and the sandbox only reads paths inside the app's container. Two more, Mac-minded: `SPINE_EXTENSION_PROBE` runs JavaScript in the page in front and logs the answer, and `SPINE_PRESS_EXTENSION` presses an extension's button and logs whether its popup showed.

## What it doesn't do yet

- **It's WebKit's API surface, not Chromium's.** Blocking `webRequest`, `debugger`, `sidePanel`, `identity` and native messaging aren't there. Extensions that lean on them load and then limp. Content blockers built on `declarativeNetRequest` are the ones to bet on.
- **Offscreen documents do nothing.** Proton Pass uses one to clear the clipboard a while after you copy a password. The call succeeds, and the clipboard stays as it is.
- **An extension can't hide its API from other scripts.** The prepared copy undoes the swap that Proton Pass does for that. Other scripts in an extension's own pages never were a risk, and a site's scripts can't reach the API in the first place.
- **No signature check.** We trust HTTPS to Google and throw the CRX signature away. Verifying CRX3 is the first thing to add before this ships.
- **No updates.** An extension stays at the version you added.
- **One yes covers everything.** Install grants what the manifest asks. No per-site control, no later prompts.
- **Switching off isn't instant.** Scripts already in a page stay until it reloads.
- **Clear browsing data skips extension storage.**
- **The popup is the system's sheet.** Nothing here is drawn in Paper yet: the menu, the sheet and the Settings rows borrow existing parts.
- **App Review.** Extensions are code we download. WebKit runs it, which is the carve-out other browsers use, but it needs a read of the guidelines before submission.
