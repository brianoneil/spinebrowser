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

Its address stays put too. WebKit gives an extension a new `webkit-extension://` host every launch unless the app sets `baseURL`, and everything the extension keeps in website storage (IndexedDB, local storage, its worker's registration) sits under that host. Spine makes the host a UUID from the Chrome id, so it's the same every launch.

A test profile (`SPINE_PROFILE`) gets an `Extensions-<profile>` folder and its own storage identity. A test copy never touches the extensions, or the sign-ins, of the app in use.

## What the browser has to tell WebKit

WebKit only knows the windows and tabs we announce. It reads the list once when an extension loads, and Spine's first window usually doesn't exist yet. Every window after that is announced with `didOpenWindow`; a window that isn't gets no tabs, and a page in it can't be matched to a tab. The page's content scripts then get "Tab not found" for every message they send, and none of them reach the extension. Dark Reader, Rakuten and the sample all hit it.

Tabs restored at launch can slip past the same way. Their window is announced before they're back in it, and a restored tab isn't a new one, so nothing says it opened. So a tab is announced again each time it starts loading. WebKit ignores that for a tab it already has.

## The prepared copy

WebKit runs Chrome extensions, but not all of Chrome. So Spine doesn't run the download as it came. It unpacks it to `<id>.spine` and adds one script, `spine-compat.js`, first in the background worker, in every page the extension owns (popup, options, a frame it puts in a site) and in its content scripts. The original zip stays as downloaded. The copy is made on the first load and again whenever `ExtensionCompat.version` changes.

The script does a few jobs.

**It keeps `chrome` and `browser` where WebKit looks.** WebKit hands a script its events by reading those two globals, and only if they are WebKit's own objects. Proton Pass swaps both for a `Proxy` a moment after it starts, to keep other scripts away from its API. Chrome doesn't care. WebKit then can't find the extension's API, and delivers nothing to that script, ever: not a message, not a port, not an event. The popup says it is "having difficulties activating" and the worker never hears a word. The script ignores the swap. The extension keeps the real objects it saved, so it works.

**It fills in what WebKit lacks, so a missing API doesn't stop the rest.** `runtime.onUpdateAvailable`, `requestUpdateCheck`, `getContexts`, `ContextType`, `action.getUserSettings`, and an `offscreen` namespace whose calls succeed and do nothing. It also drops the empty `cookies.onChanged` events WebKit sometimes fires, which make an extension that reads `({ cookie }) =>` throw on every change.

**`tabs.getCurrent()` answers as Chrome does.** In a popup, Chrome answers `undefined`, because a popup isn't a tab. WebKit answers with the tab the popup belongs to. Proton Pass reads that as "I'm open in a full tab", sizes itself to 100%, and the popover shrinks to its header. The script only counts a tab as current when it shows the page asking.

**A reload isn't an install.** WebKit reports every reload of an extension as a fresh install. In Chrome a worker that starts again hears nothing, and extensions act on the difference. A fresh install is when they open a welcome page. Proton Pass also adds its content scripts to every open tab on install or update, on top of the ones WebKit adds as the extension loads. Each page then ran two copies, and a fill went to the copy that didn't know the field. The worker notes the version it ran in its own storage. A reload of that version is kept from the extension; a different version reaches it as `reason: "update"`.

**It gives Spine a heartbeat.** In a service worker, the script opens a port to Spine with `runtime.connectNative` and answers its pings (see below). The prepared manifest asks for `nativeMessaging` so the port is allowed. It's moved out of `optional_permissions` if the extension had it there.

Every script that calls `requestIdleCallback` also gets a one-line stand-in at its top, after any `"use strict"`. WebKit doesn't have it. Proton's in-page script calls it as it starts, so it stopped there and never marked a field. The stand-in goes into the file itself because some of those scripts run in the page's own world, where `spine-compat.js` doesn't go.

`Tools/ExtensionCompatCheck/run.sh` checks the ZIP reader (including archives that try to write outside their folder), what the preparation changes, and runs the script in JavaScriptCore to check `getCurrent`, the reload handling and the heartbeat.

## Workers that tracking prevention stops

WebKit's tracking prevention clears the website data of sites you haven't used lately. It sweeps a few seconds after launch and about hourly after. An extension's origin counts as a site nobody has used, and a service worker's registration counts as its data. The registration goes, the worker stops, and WebKit still thinks it's running. It sends the worker every message and event and gets nothing back. A page's `runtime.sendMessage` resolves `undefined`. Proton's content scripts asked to load, heard nothing, and never ran. Its popup notices and reloads itself, which is why opening it made things work for a while.

The sweep can't be switched off through public API: the only exemptions are app-bound domains, managed domains and a few internal lists. So Spine checks instead. When a page loads, and once 15 seconds after launch, it pings each worker on its heartbeat port. A worker that doesn't answer within two seconds gets `loadBackgroundContent()`. That's all one WebKit put away on its own needs (it does that when the worker has been idle a while, and an idle port doesn't stop it). It starts, opens a new port and answers. If six seconds pass with no answer, WebKit lost it, and Spine reloads that extension.

The registration in website data looked like the obvious thing to check, and it's wrong. After a sweep it stays missing while the worker runs. Spine checked it at first, took every page load for a lost worker, and switched Proton off for 12 seconds each time.

The reload waits 12 seconds between unloading and loading. Loaded again straight away, WebKit starts the new worker in the process the old one ran in, which by then has no extension in it, so the worker finds no `chrome` and fails. After 12 seconds WebKit has retired that process and the worker starts in a new one. So an extension that WebKit lost is out for about 20 seconds. At most one reload a minute per extension.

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

Signed in with a real account, on the Mac (December 20):

- The popup opens at its full 600 × 430.
- On the American Express sign-in page, with the popup never opened, Proton's in-page script loads and its autofill query returns the saved American Express login.

- Its icon shows in the sign-in field without the popup ever opening. Picked by hand from the dropdown, a saved login fills Amazon's email field. That's one page script per page, with no reload of the extension.

Not checked: the clipboard clear; iPad and the Duo since these fixes.

To install without the UI, launch a debug build with `-SPINE_INSTALL_EXTENSION <id or path to a zip>`. Ids and paths can be comma-separated. On the Mac it's an environment variable of the same name, and the sandbox only reads paths inside the app's container. More, Mac-minded: `SPINE_EXTENSION_PROBE` runs JavaScript in the page in front and logs the answer, and `SPINE_PRESS_EXTENSION` presses an extension's button and logs whether its popup showed. The probe only runs after `SPINE_INSTALL_EXTENSION`, so a path that doesn't exist is the way to probe without installing. `SPINE_PROBE_URL` opens a page for it, `SPINE_PROBE_DELAY` sets how long to wait for that page, and `SPINE_POPUP_PROBE` runs JavaScript in the popup.

## What it doesn't do yet

- **It's WebKit's API surface, not Chromium's.** Blocking `webRequest`, `debugger`, `sidePanel` and `identity` aren't there. Native messaging only reaches Spine's own heartbeat: an extension's own app, such as Proton's desktop app, is turned away. Extensions that lean on them load and then limp. Content blockers built on `declarativeNetRequest` are the ones to bet on.
- **A worker WebKit lost is out for a while.** About 20 seconds (see above), with nothing to show for it.
- **Item icons don't load in Proton Pass.** It fetches them through its worker (`api-proxy/…`), and WebKit doesn't route an extension page's requests through the extension's worker. WebKit logs each one as an invalid path.
- **Offscreen documents do nothing.** Proton Pass uses one to clear the clipboard a while after you copy a password. The call succeeds, and the clipboard stays as it is.
- **An extension can't hide its API from other scripts.** The prepared copy undoes the swap that Proton Pass does for that. Other scripts in an extension's own pages never were a risk, and a site's scripts can't reach the API in the first place.
- **No signature check.** We trust HTTPS to Google and throw the CRX signature away. Verifying CRX3 is the first thing to add before this ships.
- **No updates.** An extension stays at the version you added.
- **One yes covers everything.** Install grants what the manifest asks. No per-site control, no later prompts.
- **Switching off isn't instant.** Scripts already in a page stay until it reloads.
- **Clear browsing data skips extension storage.**
- **The popup is the system's sheet.** Nothing here is drawn in Paper yet: the menu, the sheet and the Settings rows borrow existing parts.
- **App Review.** Extensions are code we download. WebKit runs it, which is the carve-out other browsers use, but it needs a read of the guidelines before submission.
