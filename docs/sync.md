# Sync

Spine Pro syncs your Spaces, Essentials, Pinned tabs and history across every Mac, iPhone and iPad signed in to the same Apple Account. Each install also shows the tabs the others have open. **There's no Spine server and no Spine account.** The data lives in your private iCloud database, and the payloads are end-to-end encrypted.

## What syncs, and how it merges

| Data | Shared how | When two devices disagree |
|---|---|---|
| Spaces (name, emoji, binding, order) | One copy, everywhere | The later edit wins |
| Essentials and Pinned tabs | One copy, everywhere | The later edit wins. Titles are set when a tab is kept; the page's own title stays local, so "Inbox (3)" never pings across devices. |
| History | One copy, everywhere | Merges. Visits from both devices add up, and the count never drops below what either device saw. |
| Today tabs | Each device publishes its own | Nothing to resolve. Other devices see them under **On your other devices** in the command bar. |

Window layouts, the Pair on screen, the archive and settings stay on each device. So do Pinned folders, for now: the tabs filed in them sync as Pinned tabs, and another device lists them flat.

Today tabs don't merge on purpose. They archive on a per-device timer and change with every link you follow. Merging them would turn every device into a tug-of-war. Safari's model fits better: your tabs, visible everywhere, opened on demand.

## Turning it on

Settings → **Sync** → **Sync with iCloud**. It's a Pro switch. Without Pro the row wears the Pro mark and opens the paywall.

A device that turns sync on fetches first, before it sends anything. A fresh install seeds its own Personal and Work Spaces under new ids. When iCloud already has a Space with the same name and emoji, the new device's copy folds into it, taking its tabs and history along. You end up with one Personal, not two.

If Pro lapses, sync stops and everything stays on the device. Turning Spine's sync off does the same.

**Remove from iCloud…** deletes Spine's zone and turns sync off on that device. Devices that still have sync on upload theirs again.

**Clear browsing data** clears history everywhere when sync is on. The confirmation says so.

## How it's built

- `Packages/SpineSync` is a local Swift package. It holds the record types, the merge rules and the CloudKit transport. Its tests run without the app or a network: `cd Packages/SpineSync && swift test`.
- `SyncCoordinator` keeps a ledger: the last value of every record, as this device knows it. The app hands it the whole synced state after each save, and it diffs that against the ledger. No mutator in the app has to say what changed.
- `CloudKitTransport` drives `CKSyncEngine` against the private database, zone `Spine`. The engine schedules sends and fetches, retries, and listens for CloudKit's silent pushes.
- Each record type (`Space`, `KeptTab`, `Visit`, `Device`) stores one JSON payload in an encrypted field, plus `modifiedAt` and `version`. The schema never grows with the model.
- `Spinebrowser/Model/Sync.swift` maps the app's model to synced records and back. `Library.adoptSynced` applies merged state. The ledger lives in `sync.json` beside `state.json`.

## Shipping it

1. **Deploy the CloudKit schema to Production.** Development builds create the record types on first save. TestFlight and App Store builds talk to Production, which has nothing until you deploy. Open [CloudKit Console](https://icloud.developer.apple.com/dashboard/) → container `iCloud.com.brainivy.spinebrowser` → **Schema** → **Deploy Schema Changes…**. Confirm the four record types (`Space`, `KeptTab`, `Visit`, `Device`) are in the list. Run sync once in a Debug build first if any are missing.
2. **Release builds need the RevenueCat App Store key** (`ProConfig.apiKey`). Until that's set, Pro is off in Release and so is sync.
3. Archive and upload as usual. Automatic signing switches the push environment to production.

## Testing

- `swift test` in `Packages/SpineSync` covers the merge rules on a fake server that refuses stale saves the way CloudKit does: renames on two devices, deletes, history adding up, other devices' tabs, a second install folding its seed into the first, a deleted zone, relaunch, and sign-out.
- On a Mac, two copies of a Debug build act as two installs. Each gets its own data folder and device id:

  ```sh
  open -n --env SPINE_PROFILE=A --env SPINE_FORCE_PRO=1 --env SPINE_SYNC=1 Spine.app
  open -n --env SPINE_PROFILE=B --env SPINE_FORCE_PRO=1 --env SPINE_SYNC=1 Spine.app
  ```

  On iOS simulators pass the same switches as launch arguments: `-SPINE_FORCE_PRO 1 -SPINE_SYNC 1`. Release builds ignore all of them.

  One catch. CloudKit treats both copies as the same device, and a device's change feed skips its own changes. A copy sees the other's data on its first fetch, but not later edits. Real devices don't share this limit. For a full two-way test, use a Mac and a phone, or a simulator signed in to iCloud.
- Sync logs to the unified log under subsystem `com.brainivy.spinebrowser`, category `sync`.
