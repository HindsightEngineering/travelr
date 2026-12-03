# Folding We Should Go into Travelr

Plan for bringing the **We Should Go** app (local WIP, built from
`TRIP_PLANNER_SPEC.md`, Dec 2 2026) into Travelr, so there is one family trip
app instead of three tools (Travelr, the We Should Go HTML planner, the We
Should Go Swift app).

> Written against the spec, not the WIP code — the code wasn't reachable when
> this was drafted. Re-check the model mapping in §3 once the We Should Go
> repo is on GitHub.

## 1. Where things stand

| Capability | HTML planner | WSG spec | Travelr (after this PR) |
|---|---|---|---|
| Ranked picks with who / length / budget / travel / comfort filters | ✅ | §7 brainstorm only | ✅ Finder, incl. 55 curated picks |
| "Wait until the kids are older" | ✅ | §6.17-ish | ✅ |
| Book-by date from lead time | ✅ | §6.2 reminders | ✅ on cards + checklist |
| Describe a trip → several destination options | Prompt hand-off only | §7.1 Brainstorm | ✅ Apple on-device / PCC / Claude + web search |
| Trip plan list: trip date / modified / added; Upcoming · Ideas · Past | ✅ | §5.1 | ✅ Plan tab |
| "Do this next" across trips | ✅ | §6.2 | ✅ (in-app only, no notifications yet) |
| Bookings | flat list | Transport + Lodging, time zones | flat list (`TripBooking`) |
| Day-by-day plan, options ↔ stops | ✅ | Place + ItineraryItem, timeline builder | ✅ (`TripStop`, day + free-text time) |
| Packing templates scaled to trip length | ✅ | §4a, per traveler | ✅ per trip |
| .ics export | ✅ | EventKit | ✅ share sheet |
| Printable summary | PDF | PDFKit | text share (PDF later) |
| Travelers, nap windows | ✅ | Family tab | youngest child's birth date only |
| Travel IDs, Global Entry renewals | ✅ | §6.11 | ❌ |
| Lounges, credits | ✅ | §6.15, Phase 4 | ❌ |
| Events watchlist + recurrence | ✅ | §6.16 | ❌ |
| Smart Import (OCR, photos, lists) | text parser | §6.12 | partial — trip-folder import already does OCR + Foundation Models |
| Family sharing across Apple IDs | — | CKShare per trip | ❌ (private CloudKit only) |
| MapKit drive times, maps, widgets, reminders | — | Phase 3 | ❌ (Quick Add control only) |

## 2. The one decision that gates everything: sync

Travelr today is SwiftData with the CloudKit entitlement — fine for one
person's devices, but SwiftData's automatic sync only uses the **private**
database. The We Should Go spec requires sharing a trip with a second Apple
ID (§4, Phase 0), which needs `CKShare` and the shared database.

**Do WSG Phase 0 before porting anything else.** Run the spike exactly as the
spec describes (stack A: SwiftData + `CKSyncEngine`; stack B: Core Data +
`NSPersistentCloudKitContainer`) and record the result in `DECISIONS.md`.

What this PR did to keep both options open:

- `PlannedTrip` and its children follow the CloudKit-safe rules already used
  by `TripIdea` (defaults everywhere, no unique constraints, optional
  relationships, cascade deletes).
- Every planned trip has a stable string `planID`, and `PlanStatus` uses the
  spec's exact values (`idea | planning | booked | completed | cancelled`), so
  records can be re-keyed into per-trip zones without a data rewrite.
- `modifiedAt` is bumped centrally (`PlannedTrip.touch()` via the helpers),
  matching the spec's §3 rule, which is also what field-level
  last-writer-wins merging needs.

If stack B wins, the SwiftData models become the Core Data model 1:1 and the
views only change at the query layer. If stack A wins, keep SwiftData and add
the `RecordMapper` + `CKSyncEngine` layer from the spec.

## 3. Model mapping (spec → Travelr)

| WSG spec | Travelr now | Change when porting |
|---|---|---|
| `Trip` | `PlannedTrip` | Add `endDate` (derived today from `nights`), `travelerIDs`, `tags`, `coverImage`, `aiBrief` (store the `TripPlan` that spawned it — `sourceID` already points at the idea). |
| `Transport` | `TripBooking` (`flight`, `drive`) | Split out; add depart/arrive place, dates, IANA time zones, airline / flight no. / seats, computed drive duration. Migrate existing bookings as one leg each. |
| `Lodging` | `TripBooking` (`stay`) | Split out; add check-in/out with time zone, address, coordinate, `freeCancellationUntil`. |
| `Place` | `TripStop` (`isPlanned == false` ≈ option) | Add coordinate, address, category, `isMustDo`. Keep the option/scheduled distinction — the spec's "key stops" + HTML's options both map to it. |
| `ItineraryItem` | `TripStop` (`isPlanned`, `day`, `time`) | Replace free-text `time` with real start/end dates; build the spec's timeline builder (merges legs, stays, stops) with its unit tests. |
| `PackingList` / items | `PackingItem` | Add `packedBy` / per-traveler lists. Templates (`PackingTemplates`) move to the Reference Pack. |
| `Traveler` | `HouseholdSettings.youngestBirthKey` | New model (name, birth month, colour, nap windows). The Finder's kid-age check and the HTML's nap overlays read from it. |
| `TravelID`, `LoungeAccess`, `TravelCredit` | — | New, in their own zone (spec's `travel-ids` zone, encrypted fields, Face ID reveal). |
| `Event`, `EventEdition`, `EventWatch` | — | New. Port the HTML's `computeEventDates` rules (Labor Day − 8, second Friday of July, Memorial Day, last Sunday of September…) into `EventRecurrence` with tests. |
| `ComfortProfile` / `ComfortCheck` | `ComfortRating` on destinations | Keep the per-destination rating as a seed; add the profile, hard-stop filters and datasets from §6.17. |
| Destination library | `TripIdea` + `CuratedPicks` | Travelr's idea library is the spec's "Ideas" without dates; keep it as is. |

## 4. Phases

Each phase ends the way the spec's do: tests green, accessibility checks on
new screens, and (from Phase C on) the sharing checklist re-run.

**Phase A — HTML parity for selection & planning (this PR).**
Finder filters and scoring from the curated picks, 55 curated picks bundled,
multi-option natural-language planning, Plan tab with checklist, bookings,
day-by-day, options, packing, notes, .ics and summary share.

**Phase B — Sync spike (WSG Phase 0).** As above. Nothing else ships until
`DECISIONS.md` exists.

**Phase C — Trip depth (WSG Phase 1).** Split bookings into Transport and
Lodging with time zones; timeline builder; Today mode; Traveler model with
nap windows (and the "child without an adult" warning the HTML had);
onboarding. Swipe-to-delete moves to Undo instead of instant delete.

**Phase D — Family sharing (WSG Phase 2).** Share / accept / read-only /
stop sharing / leave, on the stack chosen in Phase B. Travel IDs stay out of
shared zones.

**Phase E — Maps, reminders, widgets (WSG Phase 3).** MapKit drive time
replaces the stored `travelHours` (keep it as the fallback); per-trip and
all-trips maps; `ReminderScheduler` turns checklist due dates and booking
deadlines into notifications (mind the 64-notification limit); countdown
and today widgets next to the existing Quick Add control.

**Phase F — IDs, import, export (WSG Phase 4).** Travel IDs with Global
Entry renewal reminders; Smart Import reuses `TripImportManager` (Vision OCR
+ Foundation Models are already here) for bookings and destination lists;
EventKit export replaces the .ics share; PDF itinerary; credits; lounges;
Siri / Spotlight entities (extend `TravelrShortcuts`).

**Phase G — Plan for me (WSG Phase 5).** Brainstorm already exists from
Phase A — extend it with intent chips, Refine, saved sessions and MapKit
grounding of drive-time claims. Then events (watchlist, recurrence,
discovery) and the comfort check.

## 5. Bringing the WIP code over

1. Push the We Should Go project to GitHub as its own repo first, unchanged.
2. Diff its models against §3. Anything already richer than Travelr's (likely
   Transport / Lodging / timeline) wins; port Travelr's planning helpers onto
   it rather than the other way round.
3. Move its feature code into Travelr as local Swift packages using the
   spec's module names (`WeShouldGoDomain`, `WeShouldGoSync`, `WeShouldGoAI`,
   `WeShouldGoMaps`, `WeShouldGoReference`), one phase at a time.
4. Add a lightweight SwiftData migration for any renamed fields; keep old
   stored properties until a release has shipped with both.
5. Retire the HTML planner once Phases C and F cover what you still use it
   for — until then it remains the fastest way to edit on a laptop.

## 6. Open questions for Kyle

- **Name.** One app: keep "Travelr" for the code and ship as "We Should Go"?
- **Zero-dependency rule.** Travelr already calls the Anthropic API with
  `URLSession`; that matches the spec's "optional Claude provider", but the
  spec puts it last (Phase 5). Keep it on as is?
- **Curated picks.** They're bundled as static data. Should they become an
  editable, synced list (they'd then be ordinary `TripIdea`s with a
  "curated" tag)?
