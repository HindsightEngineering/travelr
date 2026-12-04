> **Moved into Travelr (Dec 3, 2026).** This is We Should Go's original
> document, kept for history. The code now lives in the Travelr repo:
> `Packages/WeShouldGoKit` (unchanged) and `Travelr/Trips/` (the app layer).
> See `docs/WE_SHOULD_GO_INTEGRATION.md` for what changed in the move.

# Decisions

## D1 — Sync stack (Phase 0) — **PENDING device test**

**Question:** SwiftData + custom `CKSyncEngine` sync (stack A) vs Core Data + `NSPersistentCloudKitContainer` (stack B). See spec §4.

**SDK check (2026-12-02, iOS/macOS 27.2 SDK):** `ModelConfiguration.CloudKitDatabase` still offers only `.automatic`, `.private(_:)` and `.none`. SwiftData can't share with other iCloud accounts, so the spike is still needed.

**Rule from the spec:** pick B if it passes `SHARING_CHECKLIST.md` 3 runs in a row; otherwise A.

### Spike setup
- One app, `WeShouldGo/Spike/`. The user picks one stack per install, so the stacks never read each other's zones in the shared container `iCloud.com.kylehamilton.weshouldgo`.
- Shared editor: a draft copy that writes only on **Save**, and writes only the fields that changed. That makes "edit different fields offline" a controlled test.

**Stack B, `StackB/StackBStore.swift`:**
- A private store and a shared store. The model is defined in code: every attribute optional, every relationship optional with an inverse.
- Sharing uses `container.share(_:to:)`, which moves the trip graph into its own share zone.
- Accepting uses `acceptShareInvitations(from:into:)`; leaving uses `purgeObjectsAndRecordsInZone`.
- Merge policy is `mergeByPropertyObjectTrump`.
- Setup, import and export events show in the on-screen log.

**Stack A, `StackA/StackASync.swift`:**
- One zone per trip (`trip-<uuid>`) and a zone-wide `CKShare(recordZoneID:)`.
- Two engines: private and shared database. Engine state is saved to disk.
- Change tags are archived system fields.
- Conflict merge is field by field, with per-field timestamps (`fieldTimes` JSON on each record). The newer write wins per field.
- Pending deletes stay in the engine's saved state until the server confirms them, which acts as the tombstone.
- Leaving = the participant deletes the share. Stopping = the owner deletes the share. Deleting a trip = deleting its zone.

### Known gaps in the spike (deliberate, for Phase 2)
- No encrypted fields yet. Both stacks support them: `encryptedValues` in A, `allowsCloudEncryption` in B. Phase 2 must mark them from day one, because CloudKit can't convert an existing field to encrypted.
- No household or travel-ids zones yet, and no attachments or assets.
- Account switch and sign-out are only logged; local data isn't wiped.
- Stack B's field-level merge depends on what Core Data exports. Step 9 of the checklist tests exactly this.
- File protection `.complete` is off in the spike. Phase 2 must check it doesn't block background CloudKit pushes while the device is locked (consider `.completeUntilFirstUserAuthentication` for the store).

### Results
| Run | Stack | Devices / iOS | Result | Notes |
|---|---|---|---|---|
| | | | | |

### Decision
_Final call TBD after the device runs._

**Provisional (2026-12-02, user asked to build the app before testing):** the local store is **SwiftData**, matching spec §2/§3 and stack A. Sync sits behind `WeShouldGoSync.SyncService` (`LocalOnlySyncService` until Phase 2).
- If stack A passes the checklist: Phase 2 productionizes the stack A spike.
- If only stack B passes: the local model layer must move to Core Data entities. The domain value types (`TimelineEntry`, `TravelerInfo`, `TripListItem`, rules) don't depend on SwiftData and carry over; the `@Model` classes and `Repository` would be rewritten.

## D5 — Production sync design (Phase 2, stack A)
- **Zones:** `wsg.trip.<uuid>` (a trip and all its children), `wsg.household` (travelers, templates, settings, household reminders), `wsg.travel-ids` (programs, loyalty, passports, redress, ID reminders). The `wsg.` prefix keeps production apart from the spike's `trip-` zones and Core Data's zones in the same container.
- **Record mapping:** one record type per model, record name = model UUID. Children find their trip from the zone; PackingItem carries `listID`. ID numbers use `encryptedValues` from the first schema push.
- **Conflict merge:** a device-local cache keeps the last server copy of every record. A field counts as "changed locally" when it differs from that copy. On a conflict, server values apply except locally changed fields when the local `modifiedAt` ≥ the server's; if any local field won, the record is re-sent. This is field-by-field last-writer-wins with no per-field timestamps stored in the model.
- **Tombstones:** pending deletes live in CKSyncEngine's serialized state until the server confirms them.
- **Account switch:** sync bookkeeping is reset and local data is kept.
- **Not done:** metadata-first attachments with on-demand / 14-day prefetch. Assets sync with their records for now.

## D2 — One local package with five modules
Spec §2 names five local packages. They're one package, `Packages/WeShouldGoKit`, with five library products/modules of the same names. Same modularity and testability, and only one package reference in the Xcode project (which uses the new `project.xcproj` format).

## D3 — Itinerary items and stops use trip-relative days
`ItineraryItem.dayIndex` and `Place.dayIndex`, plus local wall-clock minutes, are used instead of an absolute `day` date. The plan then moves with the trip when its dates change, duplicates keep their skeleton, and undated ideas can still have a day-by-day plan ("Day 1, Day 2…"). Transports and stays stay absolute instants with an IANA time zone.

## D4 — Floating dates for trip start/end and birthdays
These are stored as midnight UTC of the calendar day (`LocalDate.floatingDate`), so "Feb 14" means Feb 14 on every device and in every time zone.
