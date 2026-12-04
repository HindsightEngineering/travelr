> **Moved into Travelr (Dec 3, 2026).** This is We Should Go's original
> document, kept for history. The code now lives in the Travelr repo:
> `Packages/WeShouldGoKit` (unchanged) and `Travelr/Trips/` (the app layer).
> See `docs/WE_SHOULD_GO_INTEGRATION.md` for what changed in the move.

# We Should Go — Build Progress

Source of truth for continuing work across context resets. Spec: `SPEC.md` (repo root). Update this file at the end of every step.
Repo: `/Users/kylehamilton/Documents/WeShouldGo` (git). Xcode project `WeShouldGo.xcodeproj`, app target `WeShouldGo`.

## Current phase: 0 — Sync spike

### Phase 0 steps
- [x] 0.1 SwiftData sharing re-check (iOS/macOS 27.2 SDK, 2026-12-02): still `.automatic` / `.private` / `.none` only. No sharing.
- [x] 0.2 Kickoff answers: bundle ID `com.kylehamilton.weshouldgo`, container `iCloud.com.kylehamilton.weshouldgo`, team U3WR73DB4R. Test devices not ready yet; build now, user tests later.
- [x] 0.3 Project settings: bundle ID set; iOS and macOS deployment 26.0; platforms iphoneos, iphonesimulator, macosx (visionOS removed); device family 1,2; Swift 6. `SPEC.md` moved to the repo root (out of the synced app folder).
- [x] 0.4 Stack B spike: `WeShouldGo/Spike/StackB/`
- [x] 0.5 Stack A spike: `WeShouldGo/Spike/StackA/`. Shared plumbing in `Spike/SpikeSupport.swift`, chooser in `Spike/SpikeRootView.swift`
      Builds clean on macOS and iOS Simulator (no warnings).
- [x] 0.6 `DECISIONS.md` (D1 pending) + `SHARING_CHECKLIST.md`
- [x] 0.6b Capabilities, approved by the user. Entitlements in `WeShouldGo/WeShouldGo.entitlements`: CloudKit container, `aps-environment` and `com.apple.developer.aps-environment` (development). `WeShouldGo/Info.plist`: `UIBackgroundModes = [remote-notification]`, `CKSharingSupported = YES`. Rebuilt clean on macOS and iOS Simulator. The container gets registered on the first device build with automatic signing.
- [ ] 0.7 User runs the checklist 3× on two real devices with two Apple IDs (Stack B first) → record in DECISIONS.md → pick the stack
- [ ] 0.8 Commit Phase 0; stop for review

## User direction (2026-12-02)
"Build out the rest of the app; I'll test sharing later." → keep going through Phases 1–5 without stopping for review. The spike stays reachable from Settings → Developer so the user can run SHARING_CHECKLIST.md later.
Local storage = **SwiftData** (DECISIONS.md D1, provisional). Sync stack A fits it; if A fails the device test, the persistence layer would need rework.

## Phase 1 — Local core ✅ (2026-12-02)
- [x] 1.1 Package `Packages/WeShouldGoKit` (products: WeShouldGoDomain, Reference, Sync, AI, Maps). `swift test` passes, 24 tests.
      Domain: LocalDate (floating dates), models (§3 Phase 1 set), TimelineEntry/Builder, AssignmentChecker, TripListOrganizer/Countdown, Repository (central modifiedAt bump, duplicate, split, packing from template), Schema.
      Reference: ReferencePack loader + packing-templates.json (incl. Toddler).
- [x] 1.2 Package linked; the user did it in Xcode. The project uses the **new `project.xcproj` format** (JSON-like): top-level `"packages": [{ "kind": "local", "path": "Packages/WeShouldGoKit" }]`; the target has `"package-product-members": [{ "product-name": …, "build-phase": { "build-phase": "frameworks" } }]`. Edit it by hand only for small, certain changes.
- [x] 1.3 App shell: `App/` (AppModel, DeviceSettings, Formatting, Symbols, SampleData), `Features/RootView` (Trips/Family/Search tabs, Explore hidden), Settings sheet (includes Developer → Sync spike), Onboarding (3 steps)
- [x] 1.4 Trip list: 3 sorts + direction (@AppStorage), Upcoming/Ideas/Past (Past collapsible), search, status/tag filter, swipe + context menu, 5-second undo delete, Open in New Window, zoom transition (iPhone; fades with Reduce Motion), split view on iPad/Mac
- [x] 1.5 Trip detail: header (cover + backgroundExtensionEffect), Overview strip, segmented Plan/Map/Bookings/Lists in a safeAreaBar, inspector editors (Transport/Lodging/Place/ItineraryItem), assignee chips, Split Group sheet, people filter, warnings, nap overlays, Today mode (Next up + scroll to today), documents with Quick Look
- [x] 1.6 Family: travelers (kids, nap windows, bedtime, car napper, needs, "This is me"), packing templates seeded from the Reference Pack
- [x] 1.7 Search tab, ⌘N / ⌘F commands, previews with sample data, Dynamic Type AX5 check on the list and timeline
      Verified: macOS and iOS builds have no warnings; `swift test` passes (24 tests); previews rendered for the list, detail and AX5.
- Not yet verified on device: the Phase 1 done-when items that need interaction (manual entry round-trip, relaunch persistence in the app UI). Relaunch persistence is unit-tested.

## Build order after Phase 1
Phase 2 (production sync) depends on the device test. Do the Phase 3 local features first, then Phase 2 on stack A behind `SyncService`, then 4 and 5.

## Phase 3 — Maps, reminders, widgets, family tools, Travel IDs ✅ (code complete 2026-12-02)
- [x] 3.1 Drive time: `WeShouldGoMaps/DriveTimeService` (ETA through waypoints, ETA cache, route polyline) + `App/Services/DriveTimeCoordinator` (debounced repository observer, local edits only, recomputes only when `Transport.computedRouteKey` changes; planned stops anchored to the leg become waypoints; first leg starts from home; Recalculate button)
- [x] 3.2 Reminders: Domain `ReminderRules` (TripReminderRules: check-in 24 h Time Sensitive, cancellation −2 days, booking checklist −72 h; `ReminderSelection` soonest 50 for "me"; `Repository.reconcileAutomaticReminders` by ruleKey) + `App/Services/ReminderCoordinator` (replan on launch and after every save, schedules UNNotifications, in-context pre-prompt alert in RootView). Lists → Reminders (done/delete, custom reminders). Settings → per-kind toggles (device-local). Booking checklist UI on flights + card badge.
      `HouseholdReminderPlanner.reconcile` is a stub for Travel IDs (3.3) and credits (Phase 4).
      ⚠️ The Time Sensitive interruption level needs the `com.apple.developer.usernotifications.time-sensitive` entitlement, which is NOT in spec §9. Ask the user before adding it. Without it, iOS delivers these as normal notifications.
      TODO later: daily BGAppRefreshTask replan (needs the background fetch mode, listed in §9).
- [x] 3.3 Travel IDs: Domain `Models/TravelIDs.swift` (TTP, Loyalty, Passport, Redress) in a **separate store `TravelIDs.store`** (second ModelConfiguration "travel-ids"; complete file protection on iOS). `Rules/TrustedTravelerRules.swift` (engine + DocumentReminderRules for passports and loyalty); rules JSON `reference/trusted-traveler-rules.json` (Reference now depends on Domain). App: `Features/TravelIDs/` (masked values, Face ID reveal/copy, 60-second local-only copy, scenePhase blur, Renewals summary, renewal timeline, Start renewal link, editors with SecureFields; a passport change creates an "update TTP" reminder), `App/Services/Biometrics.swift`, Settings Face ID toggle, `HouseholdReminderPlanner` (ttp/passport/loyalty), checklist copy buttons (KTN; FF# matched by airline code from the flight-number prefix). Tests: 7 renewal tests (34 total).
      "International" trip = tag `international` (simple rule; revisit with the airports table in 3.5).
- [x] 3.4 Finders: `WeShouldGoMaps/Finders.swift` (POI + text queries, ETA ranking for the top 15, food along the route sampled every 15 min / 7.5 min in meal windows, ≤16 samples, ≤10 detour lookups, near-park flag, break points; RoutePath interpolation) + `Tests/WeShouldGoMapsTests` (3). App `Features/Finders/FinderSheet.swift` (map + list, chips, 5/15/30 min, ☆ saves as an **option** with anchor, routeMile, ETA and detour; nested "kid stuff + food near here" from break points). Entry points: stay cards (kid / food), flight cards (kid stuff near each airport), drive cards (food along the way, and on travel day "Ahead on the route"). `Repository.makeStop` puts route options on the drive's day at their ETA; DriveTimeCoordinator adds planned anchored stops as waypoints → drive time changes only on "Make it a stop".
      Already done in Phase 1: toddler checks (lap infant until, nap overlap warnings, car-napper hint, gate-check stroller, car seat on board, amenities + host request), toddler packing template.
      Not done: optional on-device AI suggestion pass ("which 1–2 fit each day"). It belongs with the AI work in Phase 4/5.
- [x] 3.5 Travel stats: `reference/airports.json` (~110 curated airports with IATA, coordinates and tz) + `ReferencePack.airports()`; Domain `Rules/TravelStats.swift` (per trip, per traveler, year totals = sum of trips, monthly, isInternational). App: `App/ReferenceData.swift`, `Features/Stats/TravelStatsView.swift` (year picker, traveler filter, Charts, vs last year), header stats line, IATA entry auto-fills place and time zone. Tests: 3 stats tests + a reference decode test (38 total). Stats widget is pending (3.8).
- [x] 3.6 Calendar: Domain `Timeline/CalendarLayout.swift` (parallel columns, 2 tests, 43 total). App `Features/TripDetail/PlanCalendarView.swift` (Day / 3-day / week hour grid in the trip time zone, pinned day headers, assignee initials, tap to edit, personal events muted and dashed, EKEventViewController on iOS, conflict hints you can dismiss), `App/Services/CalendarOverlay.swift` (full access requested on first toggle, per-trip and per-calendar device-local settings, busyDays, exported-ID exclusion hook for Phase 4), Plan List/Calendar toggle (calendar is the default on regular width), Settings → My calendars on trips, busy-day strip in the trip editor. Personal events are never persisted.
- [x] 3.7 WeatherKit: entitlement `com.apple.developer.weatherkit` (§9), `Features/TripDetail/WeatherSection.swift` (daily forecast inside the 10-day window; otherwise "Forecast available from <date>"; Apple Weather mark + legal link). Needs WeatherKit enabled on the App ID; automatic signing should do it.
- [x] 3.8 Widgets: new target **WeShouldGoWidgetsExtension** (folder `WeShouldGoWidgets/`, multiplatform, embedded in the app, deployment 26.0, iOS+macOS). App Group `group.com.kylehamilton.weshouldgo` on both targets. Domain `Timeline/WidgetSnapshot.swift` (builder + changedKinds, test) → app `App/Services/WidgetSnapshotWriter.swift` (repository observer; writes `widget-snapshot.json`; reloads only the kinds that changed; applies `widget-checkoffs.json` on foreground). Widgets: Countdown (small, medium, lock-screen circular/rectangular/inline), TodayPlan (medium, large, iOS 27 `systemExtraLargePortrait`, macOS extra large), Packing (interactive `TogglePackingItemIntent`), TravelStats. Drive Live Activity (`App/Services/DriveLiveActivity.swift` + `DriveLiveActivityWidget`; `NSSupportsLiveActivities`; auto-starts within 30 min of departure while the app is open; manual button on travel day). "Up next" `tabViewBottomAccessory` (26.1+ isEnabled, fallback on 26.0). Wallet "Open boarding pass" (`Components/WalletPass.swift`). URL scheme `weshouldgo://trip/<id>` + onOpenURL.
      ⚠️ The widget target uses MIRRORED types (`WeShouldGoWidgets/SharedSnapshot.swift`) because the new target wasn't saved to `project.xcproj` when this was written, so the package couldn't be linked. Later: link WeShouldGoDomain to the widget target and delete the mirror.
      ⚠️ The new target only exists in Xcode's in-memory project until Xcode saves (⌘S). `xcodebuild` from the CLI won't see it until then. Use the BuildProject tool to verify.
- Phase 3 done-when items that need devices (not verified here): reminders firing at local time, widgets updating after an edit on another device (needs Phase 2), kid stuff results, food-along-the-way lunch window, encrypted fields in the CloudKit console (Phase 2), the spouse seeing Travel IDs (Phase 2).
- Phase 3 pending: daily BGAppRefreshTask replan (background fetch mode is listed in §9); the time-sensitive entitlement needs the user's OK.

## Phase 2 — Production sync & sharing ✅ (code complete 2026-12-02, NOT device-tested)
- [x] 2.1 `WeShouldGoSync/SyncField.swift` (key-path field builders; plain / encrypted / CKAsset), `SyncSchema.swift` (all 17 models: fields + parent linking; ID numbers use `encryptedValues`), `RecordMapper.swift` (registry with explicit per-type fetch, model⇄record, changedKeys, **field-level merge**: server values win except fields this device changed since the cached server copy, when local modifiedAt ≥ server's). `Tests/WeShouldGoSyncTests` (5): round trip of every model, encryption, no ID numbers in trip zones, merge of different fields, newer wins on the same field, zone names. **49 package tests passing.**
- [x] 2.2 `CloudSyncService.swift` (+ `SyncMetaStore.swift`, a JSON sidecar in AppSupport/Sync: last server record archive per record, pending types, zone info). Zones `wsg.trip.<uuid>`, `wsg.household`, `wsg.travel-ids` (Domain `SyncZone`); spike `trip-` zones and Core Data zones are ignored. Two engines (private + shared); conflicts → merge + resend if a local field won; zoneNotFound / unknownItem recovery; account switch resets bookkeeping (local data kept).
- [x] 2.3 Domain `Repository/SyncIdentity.swift` (SyncIdentifiable + zone per model; Reminder zone by kind), `SaveSummary.recordChanges`. App `SyncObserver` forwards saves; remote applies use `save(isLocalEdit: false)` and are never echoed back.
- [x] 2.4 Sharing: `Features/Sharing/TripSharing.swift` (Share Trip with a privacy explainer → zone-wide CKShare → system sharing UI; participant initials; WhichTravelerSheet → `participantTravelerMap`; `isTripReadOnly` environment). Trip detail: Share / Leave / "Which Traveler Am I?", confirmation for shared deletes, read-only hides Add/swipe/move and disables editors. Trip list: shared-delete confirmation; participants can't delete (they open the trip and Leave). Share accept routing: `wsg.` → production, `trip-` → spike Stack A, else spike Stack B. `AppModel.me(in:)` uses the participant mapping.
- [x] 2.5 Settings → `SyncSettingsSection` (status, last sync, Sync Now, share household zone, share Travel IDs zone).
- Deviations / gaps (in DECISIONS.md D5): attachments sync as full CKAssets (no metadata-first / 14-day prefetch); ReminderCoordinator still filters by the device "me", not the per-trip mapping; `participantTravelerMap` is one field, so two participants mapping at the same moment could drop one entry (last writer wins).
- Device test needed: run SHARING_CHECKLIST.md against the **production** flow (trip ⋯ → Share Trip), not just the spike.

## Notes for continuing
- `@Model` classes are nonisolated even with MainActor default isolation, so helpers they call must be `nonisolated`.
- NSManagedObject subclasses are declared `nonisolated`. `FetchedResults` rows need `id: \.objectID`.
- Phase 1 starts with the local Swift packages (spec §2). Delete `Spike/` once the Phase 2 sync layer exists.

## Later phases
Phase 1–5 not started. See spec §10.

## Phase 4 — Capture, export, lounges, Siri (next, not started)
Order: AIModelRouter (on-device tier) → booking import (Share Extension target + review form + KTN/FF detection) → Smart Import (capture sheet, Vision OCR, photo GPS, @Generable candidates, MapKit verify, group/dedupe, review; no-AI fallback; fixture tests) → EventKit export/update/remove (store eventIdentifiers; CalendarOverlay exclusion hook) → PDFs (full + 2-page summary with fitting rules + tests) → travel credits + reminders (HouseholdReminderPlanner) → lounges (LoungeAccess model in travel-ids, lounge rules + Chase list in the pack, per-flight badge) → App Intents / Spotlight / Control → Gmail (OAuth PKCE, schema.org parse) → Watch app → Reference Pack public-DB updates.
New targets need the user (or Xcode) to save project.xcproj before linking packages to them.

## Phase 5 — Brainstorm, events, comfort, Claude (not started)
See spec §10 Phase 5. First task: verify PCC eligibility for a personal build.

## User requests (2026-12-02, later)
- [x] Committed on branch `feature/v1-core` (87eb72a). ⚠️ `project.xcproj` on disk is still the 12:03 version: it has no widget target, display name, category, encryption or Swift settings, and Xcode hasn't saved them (⌘S in a source file doesn't save the project). Once Xcode writes it, commit it **and** add `"ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon"` and `"ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor"` to the WeShouldGo target's build-settings (the tool rejects these names). Without them the icon isn't compiled.
- [x] App icon: `WeShouldGo/Assets.xcassets/AppIcon.appiconset` (light / dark / tinted + macOS sizes), drawn by `Tools/AppIcon/render.swift`.
- [x] App Store kit: `AppStore/` (README checklist incl. CloudKit production schema deploy, metadata, privacy policy, support), `PrivacyInfo.xcprivacy` for the app and the widget, plist keys (display name, category, non-exempt encryption NO, copyright), `App/AppLinks.swift` (placeholder URLs), Developer section gated by `#if DEBUG`, Settings → About.
- [x] Natural-language trip bar: `WeShouldGoAI/TripDescriptionParser.swift` (on-device Foundation Models + rules fallback; 5 tests). TripEditorSheet: "Describe your trip" bar, `DraftField` suggestion marks + `SuggestedBadge` (cleared when the user edits), suggestions for title, dates, travelers, mode (drive if < 500 km from home), departure airports, tags, and time zone via MapKit.
- [x] Drive auto-complete: new drive trips get a Home → destination leg (and optionally the return) with a live MapKit estimate; DriveTimeCoordinator refines it after saving.
- [x] Nonstop filter: `reference/nonstop-routes.json` (SAN, LAX, SNA, LGB, ONT, BUR, PSP; year-round + seasonal months; verify label), Domain `Rules/NonstopRoutes.swift` (3 tests), `Features/Nonstop/NonstopExplorerView.swift` (multi-airport chips, date window, map, results → prefilled new trip), trip list New menu → "Where Can We Fly Nonstop?" and Filter → "Nonstop From" (trips reachable in their own dates).
- Voice: uses keyboard dictation (no new permissions). A dedicated mic button would need the Speech framework plus microphone and speech-recognition usage strings, which aren't in spec §9, so ask first.
- [x] Mic button: `App/Services/SpeechDictation.swift` (SFSpeechRecognizer + AVAudioEngine, on-device when supported, partial results stream into the field, stopping auto-fills the trip). Info.plist `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` (the user asked for the mic, so that counts as approval); macOS `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT = YES`. Needs a real device; speech doesn't run in the Simulator.
- [x] Logo: `Assets.xcassets/Logo.imageset` + `Components/AppLogo.swift` (suitcase + rounded wordmark) on onboarding step 1 and Settings → About. The **home-screen icon** still needs `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` (see above).
