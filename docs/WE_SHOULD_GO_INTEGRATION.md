# We Should Go, merged into Travelr

**Status (Dec 3, 2026):** We Should Go's `feature/v1-core` branch (phases 1–3
code-complete, phase 2 sync/sharing code-complete but not device-tested) is
merged into Travelr. Travelr is the one app; We Should Go's trip model
replaces the lighter Plan tab Travelr had briefly.

> Not compiled in the environment that did the merge (no Xcode). Build,
> fix any slips, then run both test suites: the app's (`TravelrTests`) and
> the package's (`Packages/WeShouldGoKit`, 49 tests in We Should Go).

## Where things live

| Path | What |
|---|---|
| `Packages/WeShouldGoKit/` | We Should Go's local package, **unchanged**: Domain (models, repository, rules, timeline), Reference (airports, nonstop routes, packing templates, trusted-traveler rules), Sync (CKSyncEngine), AI (trip description parser), Maps (drive times, finders). Linked to the app target. |
| `Travelr/Trips/` | We Should Go's app layer (App services, Components, Features). Only the changes below. |
| `Travelr/*.swift` | Travelr: Finder, curated picks, ideas, import, trip options. |
| `Travelr/PlanBridge.swift` | Finder / options / ideas → the planner's New Trip editor. |
| `Travelr/PlannerHousehold.swift` | Finder reads home and kids' ages from the planner. |
| `TravelrWidget/` | Travelr's Quick Add widget/control plus the planner widgets. |
| `docs/we-should-go/` | We Should Go's SPEC, PROGRESS, DECISIONS, SHARING_CHECKLIST. |

## What changed in the move

- **Tabs:** Find · Trips (planner) · Ideas (Travelr's list, was "Trips") · Family · Search. One `AppTab` on `AppRouter`; `AppModel.selectedTab` and `isShowingSettings` forward to it, so the planner code is unchanged.
- **Add to Plan** (Finder results, trip options, idea list and editor) opens the planner's New Trip editor, prefilled: title, destination (looked up in Apple Maps when there's no coordinate), dates from the suggested start and trip length, drive vs fly, tags from trip types (+ `international`), adults only for "Adults only"/"Just me", and a **book-by reminder** (`ReminderKind.bookBy`) from a curated pick's lead time. `TripPrefill` gained optional fields; the nonstop explorer still works as before.
- **One home, one family:** Settings → Home (the planner's household) is the only home. The Finder reads it, and kids' ages come from Family. Travelr's old home is copied into the household once.
- **One Settings screen:** the planner's sections (Home, emergency, "This is me", reminders, calendars, Face ID, iCloud sync/sharing, About) sit above Travelr's (Finder defaults, trip planner engine, trip folder).
- **Sync spike dropped.** `CloudSupport.swift` keeps the production parts: container ID, push registration, share acceptance (`wsg.*` zones only), system sharing UI. Run `SHARING_CHECKLIST.md` against Trip ⋯ → Share Trip.
- **Links:** `weshouldgo://trip/<id>` is now `travelr://trip/<id>` (widgets, notifications).
- **Name clashes fixed:** Travelr's `HouseholdSettings` → `FinderSettings`, `TripRow` → `IdeaRow`; the planner's `Coordinate`/`TravelMode` references are module-qualified.
- **Project:** local package reference + 5 products on the app target; `CODE_SIGN_ENTITLEMENTS` set for app and widget (Travelr's entitlements file was not wired before); entitlements add the iCloud container `iCloud.com.kylehamilton.weshouldgo`, WeatherKit, and App Group `group.com.kylehamilton.weshouldgo` (widget too); Info.plist adds `CKSharingSupported`, `NSSupportsLiveActivities`, and calendar / Face ID / microphone / speech usage strings.
- **Idea store stays local** (`cloudKitDatabase: .none`): wiring the entitlements would otherwise have started syncing ideas silently.

## Not brought over

- The sync spike (stack A/B test harness) and We Should Go's `@main`, app icon, App Store kit (`AppStore/`), icon renderer. The logo image came over for Settings → About and onboarding.

## Next

1. Build in Xcode; let automatic signing register the container, App Group and WeatherKit for the Travelr bundle IDs.
2. Run the sharing checklist on two Apple IDs (We Should Go D1 is still pending).
3. Decide whether ideas should sync (and with family): flip the idea store to the same container, or move ideas into the planner's household zone.
4. Widgets still use mirrored snapshot types; link WeShouldGoDomain to the widget target and delete the mirror (We Should Go TODO).
5. We Should Go phase 4–5 items (booking import, Smart Import, EventKit export, PDFs, lounges, Siri) — the Finder, curated picks and trip options already cover part of phase 5's brainstorm.
