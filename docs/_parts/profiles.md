### Profiles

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
- Design: no Paper board yet. The Profile row uses the editor's own section label, capsule field and footnote.
