> **Moved into Travelr (Dec 3, 2026).** This is We Should Go's original
> document, kept for history. The code now lives in the Travelr repo:
> `Packages/WeShouldGoKit` (unchanged) and `Travelr/Trips/` (the app layer).
> See `docs/WE_SHOULD_GO_INTEGRATION.md` for what changed in the move.

# Sharing regression checklist (Phase 0 spike, re-run on every new iOS release)

Spec §4 / §10 Phase 0. **Pass = all steps green, 3 runs in a row, on real devices.**

## Two ways to run this
1. **Spike (Phase 0):** Settings → Developer → Sync spike → pick Stack A or B on both devices.
2. **Production app (Phase 2, stack A):** create a real trip, then trip ⋯ → **Share Trip**. Steps 1–16 below map directly. Use "Sync Now" in Settings instead of the spike's sync button. Extra production checks:
   - A participant with **View only** sees no Add button and can't edit (step 12).
   - The participant gets "Which traveler are you?" on first open.
   - The participant never sees Travel IDs (Family → Travel IDs is empty for them unless you also share Travel IDs from Settings).
   - Settings → Share Travel IDs with a Partner → the partner sees all IDs after Face ID.

## Setup
- Two physical devices (simulators can't receive CloudKit pushes reliably and can't accept shares well).
  - **Owner** — Apple ID #1. **Participant** — Apple ID #2. Both signed in to iCloud with iCloud Drive on.
- Install the spike from Xcode on both, development CloudKit environment.
- Pick the **same stack** on both devices (Stack B first). To switch stacks: delete the app on both devices, reinstall, pick the other stack.
- Keep each trip's on-screen **Sync log** in view; screenshot it when something fails.

## Run (repeat 3×; make a new trip each run)
| # | Device | Step | Expected | Run 1 | Run 2 | Run 3 |
|---|---|---|---|---|---|---|
| 1 | Owner | Tap **+** → a trip with 3 child records appears | Trip shows "Mine · 3 items" | | | |
| 2 | Owner | Open the trip → **Share trip…** → send the invite (Messages/Mail) with **Can make changes** | Share sheet appears; log shows share created | | | |
| 3 | Participant | Tap the invite link | App opens; log shows "Accepted share"; trip appears as "Shared with me · 3 items" within ~1 min | | | |
| 4 | Participant | Open the trip | Role = Participant, Permission = Read & write | | | |
| 5 | Both | Turn on **Airplane Mode** | — | | | |
| 6 | Owner | Change **Title** → Save | Saved locally | | | |
| 7 | Participant | Change **Notes** and rename the first item → Save | Saved locally | | | |
| 8 | Both | Turn Airplane Mode off; wait ~1 min (Stack A: tap **Sync now** if needed) | — | | | |
| 9 | Both | Compare the trip | **Both** show the owner's new title **and** the participant's notes + item name (field-level merge, nothing lost) | | | |
| 10 | Participant | Delete one item → Save | Owner sees 2 items within ~1 min | | | |
| 11 | Owner | Add an item | Participant sees it | | | |
| 12 | Owner | **Manage sharing…** → change participant to **View only** | Participant: reopen trip → Permission = Read only, fields disabled | | | |
| 13 | Owner | **Stop sharing** (Stack A button, or Manage sharing → Stop Sharing) | Participant loses the trip within ~1 min (may need app relaunch) | | | |
| 14 | Owner | Trip still exists on owner device with all edits | ✅ | | | |
| 15 | (Re-share a new trip) Participant | **Leave trip** | Trip disappears for participant; owner still has it | | | |
| 16 | Owner | Swipe-delete a shared trip | Participant loses it | | | |

## Record per run
- Stack, iOS build on each device, date.
- Which steps failed and the sync log lines around the failure.
- Time to converge for step 9 (rough).

## Known risk to watch
Early iOS 26 builds had CloudKit invitation-acceptance bugs (spec §4). If step 3 fails, try tapping the link with the app **closed** and with it **open**; note which.
