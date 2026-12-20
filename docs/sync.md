# Sync

Spine Pro syncs your Spaces, Essentials, Pinned tabs, Pinned folders and history across every Mac, iPhone and iPad signed in to the same Apple Account. Each install also shows the tabs the others have open. **There's no Spine server and no Spine account.** The data lives in your private iCloud database, and the payloads are end-to-end encrypted.

## What syncs, and how it merges

| Data | Shared how | When two devices disagree |
|---|---|---|
| Spaces (name, emoji, binding, order) | One copy, everywhere | The later edit wins |
| Pinned folders (name, Space, the folder it sits in, its place among the tabs) | One copy, everywhere | The later edit wins. Delete a folder and what it held comes up a level, on every device. If two devices each file a folder in the other, the earlier move gives way and that folder comes out to the top. |
| Essentials and Pinned tabs, with the folder each is filed in and any name you gave it | One copy, everywhere | The later edit wins, for the name too: clear it on one device and it clears on all. Titles are set when a tab is kept; the page's own title stays local, so "Inbox (3)" never pings across devices. |
| History | One copy, everywhere | Merges. Visits from both devices add up, and the count never drops below what either device saw. |
| Today tabs | Each device publishes its own | Nothing to resolve. Other devices see them under **On your other devices** in the command bar. |

A private window syncs nothing: its tabs aren't published and its pages never reach history (spec §4.25).

Window layouts, the Pair on screen, the archive and settings stay on each device. So does which folders you keep open in the Sidebar: that's a habit of the screen you're on, not part of the folder.

Today tabs don't merge on purpose. They archive on a per-device timer and change with every link you follow. Merging them would turn every device into a tug-of-war. Safari's model fits better: your tabs, visible everywhere, opened on demand.

## Turning it on

Settings → **Sync** → **Sync with iCloud**. It's a Pro switch. Without Pro the row wears the Pro mark and opens the paywall.

A device that turns sync on fetches first, before it sends anything. A fresh install seeds its own Personal and Work Spaces under new ids. When iCloud already has a Space with the same name and emoji, the new device's copy folds into it, taking its tabs and history along. You end up with one Personal, not two. Folders fold the same way. Two devices that each made a Travel folder in Personal, or each imported it from Arc, end up with one Travel holding the tabs from both. A folder inside it matches inside its twin.

If Pro lapses, sync stops and everything stays on the device. Turning Spine's sync off does the same.

**Remove from iCloud…** deletes Spine's zone and turns sync off on that device. Devices that still have sync on upload theirs again.

**Clear browsing data** clears history everywhere when sync is on. The confirmation says so.

**Removing history** in the History view travels the same way, with no change to the records. A page with no visits left is a deleted `Visit` record. A page with fewer visits is a changed one. The merge adds visits up and can't drop one, so a device that changed the same page before it heard of the removal sends the removed visits back. The device that removed them remembers what it removed, per page, for 90 days, in `history-removed.json` beside `history.json`. That file never syncs. When the visits come back, that device drops them again as it adopts the merged history, and its next save takes them off iCloud and off the other devices. Clear browsing data gets the same protection.

Two gaps stay open. A removed visit comes back for good when the device that removed it never syncs again, or when the other device first syncs more than 90 days later. And a page the removing device never held, visited elsewhere and not yet synced when you cleared, arrives afterwards as new.

## How it's built

- `Packages/SpineSync` is a local Swift package. It holds the record types, the merge rules and the CloudKit transport. Its tests run without the app or a network: `cd Packages/SpineSync && swift test`.
- `SyncCoordinator` keeps a ledger: the last value of every record, as this device knows it. The app hands it the whole synced state after each save, and it diffs that against the ledger. No mutator in the app has to say what changed.
- `CloudKitTransport` drives `CKSyncEngine` against the private database, zone `Spine`. The engine schedules sends and fetches, retries, and listens for CloudKit's silent pushes.
- Each record type (`Space`, `Folder`, `KeptTab`, `Visit`, `Device`) stores one JSON payload in an encrypted field, plus `modifiedAt` and `version`. The schema never grows with the model.
- A folder's place is its Space, the folder it sits in, the tab it sits just above (none puts it after the tabs) and an order among the folders that share all three. A tab carries the folder it's filed in, and its order among the Pinned tabs of its Space. The Spine reads around a reference that doesn't stand, since its record may come in a later batch: a tab filed in a missing folder lists at the top, a folder above a tab that isn't beside it lists after the tabs. Sync itself settles the cases it can be sure of: a folder delete it received, and folders filed in each other.
- **Builds that don't match.** Each build skips record types it doesn't know, on fetch, on delete and in a ledger a later build wrote, so a `Folder` record never reaches a build from before folders. JSON readers skip keys they don't know, so an older build reads a tab's payload fine. When that older build rewrites a tab (it moves or reorders it), the payload goes up without the tab's folder or name. This build always writes both keys, empty or not, so it can tell such a payload apart. It keeps the folder and name it knew and sends the tab back up with them.
- `Spinebrowser/Model/Sync.swift` maps the app's model to synced records and back. `Library.adoptSynced` applies merged state. The ledger lives in `sync.json` beside `state.json`.

## Shipping it

1. **Deploy the CloudKit schema to Production.** Development builds create the record types on first save. TestFlight and App Store builds talk to Production, which has nothing until you deploy. Open [CloudKit Console](https://icloud.developer.apple.com/dashboard/) → container `iCloud.com.brainivy.spinebrowser` → **Schema** → **Deploy Schema Changes…**. Confirm the five record types (`Space`, `Folder`, `KeptTab`, `Visit`, `Device`) are in the list. `Folder` is new with folder sync: until it's deployed, TestFlight and App Store builds can't save folders, and their saves of it fail. Run sync once in a Debug build first if any are missing.
2. **Release builds need the RevenueCat App Store key** (`ProConfig.apiKey`). Until that's set, Pro is off in Release and so is sync.
3. Archive and upload as usual. Automatic signing switches the push environment to production.

## Testing

- `swift test` in `Packages/SpineSync` covers the merge rules on a fake server that refuses stale saves the way CloudKit does: renames on two devices, deletes, history adding up, other devices' tabs, a second install folding its seed into the first, a deleted zone, relaunch, and sign-out. For folders: a folder and its tabs arriving in order, rename, move and delete, a delete that arrives without its tabs, nested and empty folders, the same folder made on two devices, a folder anchored to a tab that folds, a tab's own name set and cleared, a reorder, two folders filed in each other, a tab rewritten by an older build, and a record kind this build doesn't know. For history removal: a removed page and a removed visit time reaching the other device, a page sent back by a device that hadn't heard, a removal still waiting to send, and a removal that meets a merge.
- `Tools/HistoryCheck/run.sh` checks the app's side of that without the app: grouping by day, search, removing a row, a day and a range, and that visits removed by hand don't come back when merged history is adopted.
- On a Mac, two copies of a Debug build act as two installs. Each gets its own data folder and device id:

  ```sh
  open -n --env SPINE_PROFILE=A --env SPINE_FORCE_PRO=1 --env SPINE_SYNC=1 Spine.app
  open -n --env SPINE_PROFILE=B --env SPINE_FORCE_PRO=1 --env SPINE_SYNC=1 Spine.app
  ```

  On iOS simulators pass the same switches as launch arguments: `-SPINE_FORCE_PRO 1 -SPINE_SYNC 1`. Release builds ignore all of them.

  One catch. CloudKit treats both copies as the same device, and a device's change feed skips its own changes. A copy sees the other's data on its first fetch, but not later edits. Real devices don't share this limit. For a full two-way test, use a Mac and a phone, or a simulator signed in to iCloud.
- Sync logs to the unified log under subsystem `com.brainivy.spinebrowser`, category `sync`.
