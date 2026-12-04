> **Moved into Travelr (Dec 3, 2026).** This is We Should Go's original
> document, kept for history. The code now lives in the Travelr repo:
> `Packages/WeShouldGoKit` (unchanged) and `Travelr/Trips/` (the app layer).
> See `docs/WE_SHOULD_GO_INTEGRATION.md` for what changed in the move.

# We Should Go — Family Trip Planner (App Spec)

> Working name: **We Should Go**. Rename freely.
> This document is the build brief for Claude Code. Read it fully before writing code, then build in the phases in §10, stopping at the end of each phase for review.

---

## 0. Read first — scope, principles, release plan

**Guiding principles**
1. **Lean on the system before building.** Apple Wallet already does flight Live Activities, airport maps and Find My luggage tracking for supported airlines; Apple Maps does place cards, hours and ratings; Passwords stores credentials; Calendar, Siri and Spotlight are the distribution surfaces. We Should Go links into these (§6.18) instead of rebuilding them.
2. **Build what nobody else offers.** No single app does private-iCloud family sharing, toddler-aware itineraries, Global Entry renewal workflows, options-not-stops along routes, event date projection, or comfort filtering together. Spend effort there.
3. **Sync is the riskiest part.** Prove it first (Phase 0) before building features on top.
4. **Rules and reference data live in data, not code** (§4a), so they can change without a code change.
5. **Every AI output is reviewable, sourced or labeled, and never auto-committed.**

**Release plan** (phases in §10)
| Release | Contents | Why |
|---|---|---|
| **Phase 0 — spike** (days, not weeks) | Two-Apple-ID sharing prototype; pick the sync stack (§4) | De-risk the hardest part |
| **v1.0 — "replace my notes app"** | Phases 1–3: trips, timeline, sharing, who's doing what, personal calendar overlay, maps, reminders, widgets, kid & food finders, travel stats, Travel IDs + Global Entry renewals | Core value + the family features no competitor has |
| **v1.1 — "capture everything"** | Phase 4: email booking search, booking import, Smart Import, calendar export, full + 1–2 page summary PDFs, credits, lounges, Apple Watch app, Siri/Spotlight | Input speed and travel-day convenience; lounges can be covered by an existing app until then (see the market review) |
| **v2.0 — "plan for me"** | Phase 5: brainstorm, events & watchlist, comfort & inclusion check, Claude tiers | Highest AI/data complexity; build once the core is solid |

Each release must be fully usable on its own. Don't stub UI for later releases.

---

## 1. What this app is

A native Apple app for planning family trips. It keeps a list of future trips (and loose trip ideas), each of which expands into full details: how we get there (flights, drives), where we stay, key stops, a day-by-day itinerary, packing lists, documents, and reminders. It also holds each family member's **travel IDs** — Global Entry / Known Traveler Numbers, frequent flyer accounts, passport details — with **renewal reminders** (Global Entry, passports). Data lives in the user's **private iCloud** and individual trips can be **shared with other iCloud accounts** (spouse, grandparents) for collaborative planning. An **AI brainstorming** feature turns a plain-language description ("drive somewhere to play in the snow") into destination ideas with best time of year and when to book. AI runs on **Apple's on-device model by default**, with Apple's Private Cloud Compute model for deeper results — neither needs a login or API key. **Smart Import** starts trips automatically from a photo of a place, handwritten notes, a pasted list, or a shared link. **Family tools** find toddler-friendly parks and activities near airports, stays and stops, and restaurants along drive routes — saved as options, not forced into the itinerary. **Lounge finder** shows which airport lounges the travelers on each flight qualify for (Priority Pass, Chase Sapphire Reserve). **Event trips** anchor a trip to an event ("Burning Man 2028") or discover events by type ("a beach art festival like Burning Man in Europe in the next three years"). They track announced vs. projected dates and ticket sales, and remind you of deadlines. A **Comfort & inclusion check** applies the user's own criteria (e.g., LGBTQ+-welcoming; accepting of men in femme or revealing clothing; accepting of women in revealing clothing and bikinis; relaxed beachwear norms) to every destination, event and suggestion. It uses sourced legal data, local dress norms and the family's own trip ratings. **Email booking search** finds current and upcoming reservations in the user's mailbox. **Who's doing what** assigns people to each part of the plan. A **trip calendar view** overlays the user's own calendar. **Travel stats** total flight and drive time per trip and per year. An **Apple Watch app** covers travel days. Any trip prints as a full itinerary or a **1–2 page summary PDF**.

### Primary user
A family in North County San Diego (home airport SAN) planning a mix of drive trips (snow, desert, camping) and flight trips (beach, international trekking). Home base is a user setting, not hard-coded.

---

## 2. Platforms & hard constraints

- **SwiftUI multiplatform**: iPhone first, iPad and Mac (native SwiftUI, not Catalyst) second.
- **Deployment target:** iOS/iPadOS/macOS 26; build with the latest Xcode / iOS 27 SDK. Gate anything newer (e.g., Private Cloud Compute model, iOS 27 widget sizes, App Schemas) behind `#available`. All AI features must degrade gracefully on devices without Apple Intelligence — the rest of the app works fully without AI.
- **Project structure — local Swift packages (first-party modules, not dependencies):** `WeShouldGoDomain` (models, rules engines, recurrence, timeline builder — no UI, fully unit-tested), `WeShouldGoSync`, `WeShouldGoAI` (router, prompts, tools), `WeShouldGoMaps` (finders, ETA cache), `WeShouldGoReference` (reference pack, §4a), and the app/extension targets on top. This keeps build times down, lets widgets/extensions import only what they need, and lets the domain logic be tested without a simulator.
- **State & data flow:** `@Observable` view models, SwiftData `@Query` with predicates and sort descriptors for lists (never load full trip graphs for the list screen), and all writes through a repository layer (the single place that bumps `modifiedAt`, schedules notifications and refreshes widgets).
- **Zero third-party dependencies.** No Swift packages, no CocoaPods. Apple frameworks only:
  SwiftData, CloudKit (CKSyncEngine, CKShare), MapKit, WeatherKit, EventKit/EventKitUI, WidgetKit, UserNotifications, FoundationModels, PDFKit, QuickLook, PassKit, Security (Keychain), LocalAuthentication, AuthenticationServices, WatchConnectivity, Swift Charts.
  The optional Claude API provider (§7) and the Gmail connection (§6.19) use plain `URLSession` — no SDKs.
- **watchOS companion** (watchOS 26+), §6.21.
- **Offline-first.** Every screen must work with no network. Sync and AI are enhancements.
- **Ask before** adding any capability/entitlement not listed in §9, or any dependency.
- Testing: Swift Testing for model, mapping and parsing logic. UI previews for every screen with sample data.

---

## 3. Data model (SwiftData)

All models get `id: UUID`, `createdAt: Date`, `modifiedAt: Date`.

**Rule:** any change to a trip's child record must also bump `Trip.modifiedAt`, or "sort by date modified" won't reflect edits to hotels, stops, etc. Implement this centrally (e.g., a save hook in the repository layer), not in every view.

### Trip
- `title`, `destinationName`, `destinationCoordinate` (optional), `coverImage` (optional, asset)
- `startDate`, `endDate` (both optional — Ideas often have no dates), `datesAreTentative: Bool`, `targetWindow` (free text, e.g., "Presidents Day weekend 2027")
- `source`: `manual | smartImport | brainstorm | eventDiscovery | duplicate` (+ link to the source Attachment for Smart Import)
- `eventID` + `eventYear` (optional — event-anchored trip, §6.16), `arriveDaysBefore` / `leaveDaysAfter` (buffers around the event dates; trip dates follow the event dates automatically while tentative)
- `status`: `idea | planning | booked | completed | cancelled`
- `travelerIDs` (who's going)
- `participantTravelerMap`: CloudKit share participant (user record ID) → `Traveler` ID, so "Me" resolves correctly on every participant's device (§6.22)
- `tags` (e.g., snow, beach, hiking, international)
- `aiBrief` (optional — the saved brainstorm result that spawned this trip, see §7)
- relationships: transports, lodgings, places, itineraryItems, packingLists, attachments, notes, reminders

### Transport (one per leg)
- `kind`: `flight | drive | train | ferry | other`
- `order` (leg sequence)
- Common: `departPlace`, `arrivePlace` (name + optional coordinate), `departAt`, `arriveAt`
- **Time zones:** store `departTimeZoneID` and `arriveTimeZoneID` (IANA strings) alongside each `Date`. Always display in the local time of that place.
- Flight: `airline`, `flightNumber`, `confirmationCode`, `seat(s)`, `departAirport`, `arriveAirport` (IATA), `departTerminal`, `arriveTerminal`, `connections` (IATA + terminal + layover), `lapInfantTravelerIDs`, `carSeatOnboardTravelerIDs`, `strollerGateCheck: Bool`
- Drive: `computedDuration`, `computedDistance`, `computedAt`, `routeNotes`, plus optional manual override. See §6.3.
- `cost`, `notes`

### Lodging
- `kind`: `hotel | airbnb | campsite | hut | family | other`
- `name`, `address`, `coordinate`, `checkIn`, `checkOut` (with time zone), `confirmationCode`, `url`, `hostContact`, `cost`
- `freeCancellationUntil` (optional — drives a reminder)
- Family amenities checklist: crib / pack-and-play provided, high chair, separate bedroom (for naps), kitchen, washer, bathtub, pool fence/gated pool, stairs/gates, blackout curtains — each `yes | no | unknown | requested`
- `notes`

### Place (key stops and saved options)
- `name`, `coordinate`, `address`, `category` (food, playground/park, kid activity, hike, beach, sight, restroom, gas/charging, other), `url`, `phone`, `notes`
- `mapItemIdentifier` (MapKit Place ID, so "Open in Maps" shows the live place card with hours/ratings)
- `status`: `option | planned | visited | skipped` — **options are saved ideas, not stops**. Only `planned` places appear in the itinerary and affect drive times.
- `foundVia`: `manual | kidFinder | foodFinder | smartImport | brainstorm`
- `anchor` (optional): what it was found near — a Transport leg (with `routeMile`, `etaAtPlace`, `detourMinutes`), a Lodging, an airport, or another Place — plus `distanceFromAnchor`
- `isKidFriendly` (user-set: yes / no / unknown), `ageRange` (optional, e.g., "1–5")
- `dayIndex` (optional — which trip day), `isMustDo`

### ItineraryItem
- `day` (date), `startTime`/`endTime` (optional), `title`, `notes`, optional link to a `Place`, `Transport`, or `Lodging`
- The itinerary view merges these with transports and lodging check-ins/outs automatically, so users don't enter the same thing twice.
- **Who's doing what (all timeline entries):** `Transport`, `Lodging`, planned `Place`s and `ItineraryItem`s each carry `assigneeIDs: [TravelerID]` (empty = everyone on the trip) and an optional `responsibleID` (who drives, who books, who brings it). Lodging also has optional `rooms: [{name, occupantIDs}]`. See §6.22.
- **Booking provenance:** `Transport` and `Lodging` carry `sourceEmailID` (opaque message ID, no content) and `reservationNumber` for dedupe with email search (§6.19).
- **Timeline builder:** `Transport`, `Lodging` (check-in and check-out), planned `Place`s and `ItineraryItem`s all conform to a `TimelineEntry` protocol (`start`, `end?`, `timeZoneID`, `kind`, `title`, `assigneeIDs`). One pure function in `WeShouldGoDomain` builds the day-by-day timeline, and nap/bedtime blocks are overlaid. Widgets, PDF export, Siri answers and the itinerary view all use this same function, so it's tested once.

### PackingList / PackingItem
- List: `name`, `travelerID` (optional; nil = shared/family list), `sourceTemplateID`
- Item: `name`, `category`, `quantity`, `isPacked`

### Attachment
- `kind`: `pdf | image | pkpass | other`, file stored as a CloudKit asset, `title`, optional link to a Transport/Lodging.
- `.pkpass` files: offer "Add to Wallet" via `PKAddPassesViewController`.

### Note
- `body` (markdown-lite), `author` (participant name)

### Reminder (one model for every reminder)
- `kind`: `checkIn | cancellationDeadline | bookBy | bookingChecklist | trustedTravelerRenewal | passportRenewal | loyaltyExpiry | creditExpiry | eventTickets | custom`
- `fireAt`, `message`, `isDone`, `isTimeSensitive`, optional `tripID`, optional `travelerID`, link to the related record
- Stored in the trip's zone when `tripID` is set; otherwise in `household` (or in `travel-ids` for ID-related kinds).
- Notification text never includes ID numbers.
- **Scheduler:** iOS keeps at most 64 pending local notifications per app. With renewals, tickets, credits and trips all producing reminders, don't schedule everything. One `ReminderScheduler` keeps the soonest ~50 scheduled, leaving headroom, and re-plans on launch, on every save, after sync, and from the daily background refresh. Only check-in windows, ticket-sale openings and the final Global Entry warning use the Time Sensitive interruption level; everything else is passive.

### Household-level models (not per trip)
- **Traveler:** `name`, `color`, `birthDate` (one field; year optional for adults — used for kids' ages at trip dates and for Global Entry birthday-based expiry hints), `isChild` (derived from age), `defaultHomeAirport`, `seatPreference`, `mealPreference`, `notes`
  - Kids: `napWindows` (e.g., 12:30–2:30), `bedtime`, `isCarNapper`, `needs` (stroller, car seat type, crib, high chair, carrier), `driveBreakEveryMinutes` (default 90)
- **LoungeAccess** (in the `travel-ids` zone; per traveler, 0..n):
  - `network`: `priorityPass | chaseSapphireLounge | other`
  - `viaCard` (e.g., "Chase Sapphire Reserve") — eligibility is decided by the card, not just the network (see §6.15)
  - `holderRole`: `primary | authorizedUser`
  - `membershipNumber` (**encrypted**), `expiresOn`
  - `freeGuests` (default 2), `extraGuestFee` (default $27 for Priority Pass via Sapphire Reserve), `notes`
- **Event** (`household` zone; one record per recurring event):
  - `name`, `aliases`, `kind` (`festival | artGathering | music | sports | race | cultural/holiday | conference | other`), `tags` (beach, desert, art, camping, family, music…)
  - `location` (venue/region name + coordinate), `nearestAirports` (IATA), `organizerURL`
  - `recurrence` (structured rule, §6.16), e.g., `{ kind: relativeToHoliday, holiday: usLaborDay, startOffsetDays: -8, endOffsetDays: 0 }`
  - `kidPolicy` (`allAges | familyArea | minAge(n) | adultsOnly | unknown`) + source
  - `typicalCostNotes`, `lodgingModel` (`camping | rvOnly | hotels | mixed`), `notes`, `sources`, `lastVerified`
- **EventEdition** (per event per year):
  - `year`, `startDate`, `endDate`, `dateStatus` (`announced | projected | cancelled | unknown`), `theme`, `sources`, `lastVerified`
  - `ticketPhases`: [{ `name` (e.g., registration, main sale, resale), `opensAt`, `closesAt`, `url`, `status` (`announced | estimatedFromPriorYear | unknown`), `notes` }]
  - `otherDeadlines` (vehicle pass, camp placement, volunteer sign-up, early arrival)
- **EventWatch**: `eventID`, `yearsOfInterest` (e.g., 2027–2029), `notify` (dates announced, tickets announced, sale opening) — follows an event before committing to a trip.
- **ComfortProfile** (`travel-ids` zone — private; one per household, optionally per traveler):
  - `criteria`: list of user-written, editable criteria with weights, e.g. "LGBTQ+-welcoming" (must), "Accepting of men in femme or revealing clothing" (must), "Accepting of women in revealing clothing and bikinis, incl. thong bikinis" (must), "Relaxed beachwear norms for everyone (thong/Speedo/bikini OK)" (strong), "Visible queer scene / Pride" (nice), "Clothing-optional beach nearby" (nice)
  - `hardStops`: toggles — exclude places where same-sex relations are criminalized; exclude places that criminalize gender expression ("cross-dressing"/"imitating the opposite sex" laws); exclude places with legally enforced modest-dress rules for women in public; warn when the LGBTQ+ legal index or the women's safety/inclusion index is below a threshold
  - `shareOnTrips: Bool` (default **false**) — whether comfort notes are visible to participants of shared trips
- **ComfortCheck** (`household` zone; cached per country / state / city / place / event. Legal/index layers come from the Reference Pack (§4a); dress norms, scene signals and refreshes are stored here):
  - `regionLevel`, `regionCode`, `legal` (Equaldex Equality Index + Legal Index + Public Opinion Index, relevant issue statuses; ILGA-Europe Rainbow Map % for Europe; HRC Municipal Equality Index for U.S. cities; Georgetown/PRIO Women, Peace and Security Index for women's safety and inclusion), `criminalizationFlags`, `enforcedDressCodeFlags`
  - `dressNorms` — recorded **separately for men and women**: beachwear (bikini/thong bikini, Speedo/thong, topless where relevant), revealing or gender-nonconforming streetwear and nightlife wear, swimwear-off-beach rules, conservative-dress sites, harassment reports, notes — `sceneSignals` (queer neighborhoods, Pride/events, LGBTQ+-welcoming venues/beaches), `eventCulture` (for events: self-expression/dress norms)
  - `rating`: `welcoming | mixed | caution | avoid | unknown` **per criterion**, plus an overall badge
  - `sources` (URLs + publisher + year), `lastVerified`, `origin` (`bundledDataset | equaldexAPI | claudeWeb | claudeApp | user`)
- **ComfortRating** (`household` zone; post-trip, per Place/destination): 1–5 "How comfortable did you feel dressing how you like?", notes, `travelerID`, date — the family's own ground truth for future suggestions.
- **Lounge** (reference data from the Reference Pack (§4a), plus user-added or AI-found records in the `household` zone, which override pack records with the same ID):
  - `airport` (IATA), `name`, `terminal`, `airside: Bool`, `nearGate`, `hours`, `networksAccepted` ([priorityPass, chaseSapphireLounge, …]), `amenitiesNotes` (family room, nursing room, showers), `sourceURL`, `lastVerified`, `origin`: `referencePack | user | claudeWeb | claudeApp`
- **TrustedTravelerProgram** (per traveler, 0..n):
  - `program`: `globalEntry | tsaPreCheck | nexus | sentri | clear | other`
  - `memberNumber` — the PASSID / Known Traveler Number (**encrypted**, see §4)
  - `issuedOn`, `expiresOn`
  - `renewalStatus`: `active | renewalWindowOpen | renewalSubmitted | conditionallyApproved | interviewScheduled | approved | expired`
  - `renewalSubmittedOn`, `interviewAt` (date/time + time zone), `interviewLocation`, `notes`
- **LoyaltyAccount** (per traveler, 0..n):
  - `kind`: `airline | hotel | carRental | other`
  - `provider` (e.g., Southwest, Alaska, United), `programName` (e.g., Rapid Rewards), `iataCode` (airlines, for matching to flights)
  - `memberNumber` (**encrypted**), `statusTier`, `statusExpiresOn`, `pointsBalance` + `balanceUpdatedAt` (manual entry), `companionPassExpiresOn` (optional), `notes`
  - **No passwords.** Show an "Open in Passwords" button / website link instead; credentials stay in iCloud Keychain.
- **PassportInfo** (per traveler, 0..1): `issuingCountry`, `number` (**encrypted**, optional), `issuedOn`, `expiresOn`
- **RedressNumber** (optional, per traveler, **encrypted**)
- **TravelCredit:** `provider` (e.g., Southwest), `amount`, `currency`, `expiresOn`, `reference`, `linkedTripID` (optional), `isUsed`
- **PackingTemplate:** `name` (Beach, Snow, Hut trek, Road trip, International), items
- **Settings:** home address, home airport(s), default calendar for export, AI provider config (§7)
- **Device-local settings (never synced):** "This is me" traveler (a fallback when the share-participant mapping isn't set), calendars to overlay (§6.23), email connections and their tokens (Keychain, §6.19), Watch preferences (§6.21).
- **Airports** come from the Reference Pack (§4a): IATA → name, city, country, coordinate, IANA time zone. They're used for time zones, flight distances (§6.20) and airport pickers.

---

## 4. Sync & sharing architecture

### Key constraint
SwiftData's built-in CloudKit sync only supports the **private** database (`ModelConfiguration.CloudKitDatabase` has only `.private`). It cannot share data with other iCloud accounts. Re-check this against the current SDK's release notes at the start of Phase 0. If SwiftData has gained sharing, use it and skip the rest of this decision.

### Phase 0 decision: pick one of two stacks (prototype both briefly)
| | **A. SwiftData + `CKSyncEngine`** | **B. Core Data + `NSPersistentCloudKitContainer`** |
|---|---|---|
| Sharing | Custom: zone-per-trip + zone-wide `CKShare` (below) | Built in: `share(_:to:)` puts an object graph in its own shared zone; the container mirrors private + shared stores |
| Code to write | Record mapper, conflict merge, tombstones, share accept routing | Mostly configuration; less custom sync code |
| Encrypted fields | `CKRecord.encryptedValues` | Attribute option `allowsCloudEncryption` |
| Model layer | SwiftData `@Model` (matches Coriander) | Core Data entities (still usable from SwiftUI with `@FetchRequest`) |
| Risk | More code you own and must debug | Less control; mirroring quirks are harder to diagnose |

**Spike task (both stacks, same test):** two Apple IDs, two devices. Owner creates a trip with 3 child records → shares it → participant accepts → both edit different fields offline → reconnect → both converge. Then stop sharing and check the participant loses access. **Pick B if it passes reliably** (far less code for a solo developer); otherwise pick A. Record the decision and the reasons in `DECISIONS.md`. Everything below describes stack A; under B, keep the same zone/privacy boundaries (one shared object graph per trip, separate stores/zones for household and Travel IDs).

### Stack A details
- **SwiftData is the local source of truth** (no automatic CloudKit mirroring — `cloudKitDatabase: .none`).
- **A custom sync layer built on `CKSyncEngine`** moves records to and from CloudKit, behind a `SyncService` protocol so the rest of the app doesn't depend on the choice.
- **Bandwidth:** attachments sync metadata first; the full `CKAsset` downloads on demand or when a trip starts within 14 days (prefetch for offline use). Cover images store a small thumbnail asset for list rows plus the full image.

### Zone layout
- **One custom record zone per Trip** in the owner's private database (`trip-<uuid>`). The Trip and all its child records live in that zone.
- **One `household` zone** for Travelers, TravelCredits, PackingTemplates and shared settings.
- **One `travel-ids` zone** for TrustedTravelerProgram, LoyaltyAccount, LoungeAccess, PassportInfo, RedressNumber and ComfortProfile. Kept separate so it can be shared with household adults only (typically the spouse), never with extended family. **Trip zones never contain ID numbers** — trips reference travelers by UUID only, so sharing a trip with grandparents exposes no KTNs, member numbers or passport data.
- **Sharing** = a **zone-wide `CKShare`** on the trip's zone (`CKShare(recordZoneID:)`). This lets the user share every trip with a spouse but only selected trips with grandparents. The household zone can be shared separately (typically with a spouse only).
- Participants see shared zones in their **shared database**. The sync layer tracks per zone whether this device is owner (private DB) or participant (shared DB) and routes reads/writes to match.

### Record mapping
- Write one `CKRecord` type per model (`Trip`, `Transport`, `Lodging`, …). Record name = model UUID.
- Child → parent references use `CKRecord.Reference` with `.deleteSelf` where appropriate.
- Attachments and cover images are `CKAsset`s (CloudKit encrypts assets by default).
- **Sensitive fields** (all fields marked **encrypted** in §3) are written with `CKRecord.encryptedValues`. The keys are available only to the record owner and the share's participants. Mark these fields encrypted in the CloudKit schema from the start — CloudKit can't convert an existing unencrypted field to encrypted.
- Locally, store sensitive fields in SwiftData with file protection `.complete`, and require Face ID / passcode (LocalAuthentication) to reveal or copy them. Copy to clipboard with a 60-second expiration (`UIPasteboard` `expirationDate`) and `localOnly`.
- Keep the mapping in one place (`RecordMapper`) with unit tests for round-tripping every model.

### Conflicts
- Use the server record's change tag. On conflict, merge **field-by-field, last-writer-wins on `modifiedAt`**. Never silently drop a whole record.
- Deletions are tombstoned locally until the server confirms.

### Sharing UX
- "Share Trip" button on the trip header → system sharing UI (`UICloudSharingController` on iOS/iPadOS; `NSSharingService` / SwiftUI `ShareLink` with CKShare transfer representation where supported).
- Accept flow: handle `userDidAcceptCloudKitShareWith` (scene delegate / `NSApplicationDelegate`) → `CKAcceptSharesOperation` → kick the sync engine to fetch the new shared zone.
- Show participant avatars/initials on the trip header and in the list row.
- Respect permissions: read-only participants get a read-only UI (no edit affordances).
- "Leave trip" for participants; "Stop sharing" for owners.

### Known risk
Developers reported CloudKit sharing bugs in early iOS 26 builds (invitation acceptance failing). The Phase 0 spike covers this. Keep the spike as an automated/manual regression checklist and re-run it on every new iOS release.

---

## 4a. Reference Pack (rules and datasets as data)
Many features depend on facts that change yearly: Global Entry rules, lounge rules and lists, the Chase Sapphire Lounge list, comfort datasets (Equaldex snapshot, Rainbow Map, MEI, WPS Index), known event recurrence rules, default packing templates, and meal-window defaults.
- Store them as **versioned JSON files** (`reference/<name>.json`, each with `version`, `lastVerified`, `sources[]`) in the `WeShouldGoReference` package, bundled with the app.
- **Optional updates without a new build:** publish newer pack files as `CKAsset`s in the app container's **CloudKit public database** (read-only for users, written by the developer from the CloudKit Console). The app checks weekly, validates the schema, and keeps the newest valid version. If the check fails, it falls back to the bundled pack.
- Code never hard-codes these values. Rule engines (`TrustedTravelerRules`, `LoungeRules`, `EventRecurrence`, comfort scoring) read from the pack.
- Respect each source's terms. Equaldex data is cached for the app's own use and always shown with attribution; it's never re-published as a dataset.
- The UI shows `lastVerified` wherever pack data appears, and anything older than 12 months gets a "verify" badge.

---

## 5. Screens

### 5.0 Information architecture
**Tab bar** (navigation only, never actions; SF Symbols; on iPad/Mac use `.tabViewStyle(.sidebarAdaptable)` so the tabs become a sidebar):
1. **Trips** (`suitcase`) — the trip list (§5.1) → trip detail (§5.2).
2. **Explore** (`sparkles`) — Brainstorm (§7), the Smart Import inbox (§6.12), the Events watchlist (§6.16). In v1.0, before AI ships, this tab is hidden rather than shown empty.
3. **Family** (`person.2`) — Travelers, Travel IDs & renewals (§5.4), Lounge access, Travel credits, Comfort profile, Packing templates.
4. **Search** (`Tab(role: .search)`) — searches trips, places, bookings, notes and travelers. It sits on its own at the trailing edge of the tab bar.

**Settings** opens from a toolbar button on the Trips tab (a sheet), not from a tab. The **"+" (create) menu** is a toolbar button on Trips and Explore, not a tab.

### 5.1 Trip list (home)
- **Sort picker:** Trip date (default) · Date added · Date modified. Ascending/descending toggle. Persist the choice.
- **Sections** (when sorted by trip date): Upcoming · Ideas (no dates) · Past (collapsed). When sorted by added/modified, show one flat list with a status chip.
- **Row:** cover thumbnail, title, destination, date range (or "Idea"), countdown ("in 23 days"), status chip, participant initials, transport icon (plane/car).
- Search (title, destination, tags), filter by status and tag.
- Swipe actions: mark completed, duplicate (great for repeat trips), delete. Delete is owner only and shows an Undo toast rather than a confirmation dialog. The exception is a shared trip, which needs a confirmation because deleting removes it for everyone.
- Context menu (long-press / right-click) mirrors the swipe actions plus Share, Export PDF and Open in New Window (iPad/Mac).
- "+" menu: New trip · **Capture ideas** (camera / photo / scan notes / paste — §6.12) · Brainstorm with AI (§7) · Import booking (§6.1).
- Pasting text anywhere on the list screen (⌘V on Mac, paste menu on iOS) opens Smart Import with that text.

### 5.2 Trip detail
Header: cover image (hero, extends under the navigation bar and sidebar with `backgroundExtensionEffect()`), title, dates, countdown, status, travelers, participants, Share button.

**Structure — don't show 11 sections in one long scroll.** Below the header, an **Overview** strip shows the 3–4 most important facts right now: next leg, where we sleep tonight, open checklist items, and warnings (unticked KTN, cancellation deadline soon, lounge badge). Below that, a segmented `Picker` in the toolbar switches between four views:
- **Plan** — the day-by-day timeline (items 1–5 below, merged by the timeline builder). A layout toggle switches between **List** (timeline) and **Calendar** (day / 3-day / week grid by hour, §6.23), which can overlay the user's own calendar. A people filter (Everyone · Me · each traveler) applies to both layouts (§6.22).
- **Map** — every planned stop + options (hollow pins), filterable by day, with the finder sheets (§8.4).
- **Bookings** — flights, stays, documents, booking checklists, credits (items 1, 2, 7).
- **Lists** — packing, reminders, notes, AI brief, comfort (items 6, 8, 9, 10).

**Today mode:** while a trip is in progress, the detail opens on today's slice of Plan with a "Next up" card on top, and the Trips tab shows an "Up next" bottom accessory (§8.2).

Content of those views (cards, each collapsible, with remembered state):
1. **Getting there & around** — transport legs in order. Flights show airline/flight #, local times, confirmation code (tap to copy), **lounge badge** ("2 lounges you qualify for at SAN T2", §6.15) and booking checklist. Drives show computed drive time/distance with a mini route map, "Open in Maps", and a **Food along the way** button (§6.14) plus suggested kid break points (§6.13).
2. **Stays** — lodging cards with dates, address (tap → Maps), confirmation code, free-cancellation deadline badge, family amenities checklist, and a **Kid stuff nearby** button.
3. **Key stops** — map with pins plus a list grouped by day; "must-do" badge.
3a. **Options nearby** — every saved option (kid activities, restaurants, restrooms) grouped by anchor (this airport / this hotel / this drive leg). Shown as hollow pins on the map. Swipe to "Make it a stop" (→ `planned`, added to itinerary, drive times recompute) or "Not for us" (→ `skipped`, hidden).
4. **Itinerary** — day-by-day timeline merging items, legs, check-ins/outs. Drag to reorder within a day.
5. **Weather** — WeatherKit forecast for the destination, shown once the trip is within the forecast window (~10 days); before that, show "Forecast available from <date>".
6. **Packing** — per-traveler and shared lists; "Start from template".
7. **Documents** — attachments; Quick Look preview; Add to Wallet for passes.
8. **Reminders** — upcoming reminders for this trip.
9. **Notes**.
10. **AI brief** — if this trip came from a brainstorm, show the saved suggestion (best months, booking guidance, sources).

### 5.3 Family tab
Travelers, Travel IDs & renewals (§5.4), lounge access, travel credits (sorted by expiry, with warnings), comfort profile (§6.17), packing templates. The Events watchlist (§6.16) lives in the Explore tab.

### 5.4 Travel IDs
- One card per traveler: Global Entry/KTN (masked, e.g., `•••••4821`), loyalty accounts, passport, with expiry badges (green > 12 months, amber ≤ 12 months, red ≤ 3 months or expired).
- Face ID to reveal; tap to copy (see §4).
- "Renewals" summary at top: every program/passport expiring in the next 18 months, sorted by date, with its current renewal status.
- Global Entry card shows a renewal timeline (§6.11) and a "Start renewal" button linking to the official Trusted Traveler Programs site (`https://ttp.dhs.gov`).

### 5.5 Settings
Home address & airport(s), calendar export target, AI model choice (§7), **Comfort profile** (criteria, weights, hard stops, share-on-trips default — §6.17), notification defaults, Face ID lock for Travel IDs (on by default), iCloud/sync status (last sync, errors, "Sync now").

---

## 6. Feature details

### 6.1 Booking import (on-device AI)
- Share Extension accepting text, PDF, and images (screenshots of confirmations). Also a "Paste/Import" button in-app.
- Extract text (PDFKit for PDFs, Vision text recognition for images), then use **Foundation Models (on-device)** with a `@Generable` struct to pull out structured fields: kind (flight/lodging/car rental/activity), names, dates/times + time zones, airports, confirmation codes, addresses, cost, cancellation deadline.
- The on-device model has a **4,096-token context window** per session — trim input to the relevant portion (strip email footers/legal boilerplate; chunk long PDFs) before prompting.
- Always show a **review form** pre-filled with extracted values; the user confirms before saving. Let the user pick which trip it belongs to (suggest one by date overlap).
- If Apple Intelligence is unavailable on the device, fall back to the manual form with extracted raw text shown for copy/paste.
- **Booking insights** (on-device, from the attached confirmation): pull out baggage allowance, breakfast included, parking, check-in/out times, cancellation policy and deadline, and fees into a short "Good to know" list on the booking card. The cancellation deadline feeds `freeCancellationUntil` (§3) after the user confirms it.

### 6.2 Reminders (local notifications)
Auto-create (user can disable per type):
- Flight check-in opens (default 24 h before departure, adjustable per airline)
- Free-cancellation deadline for lodging (default 2 days before)
- "Book by" dates from AI briefs (§7)
- Passport expiry: warn if any traveler's passport expires within 6 months of an international trip's end date; general passport renewal reminder 9 months before expiry
- Travel credit expiry (30 and 7 days before)
- Global Entry / trusted traveler renewals (§6.11)
- Loyalty status or companion pass expiring (60 days before)
Reschedule notifications whenever the underlying record changes (including changes from sync).

### 6.3 Drive time (MapKit)
- For drive legs, compute ETA/distance with `MKDirections` (`calculateETA` / `calculate`) from the previous leg's end point (or home address for the first leg).
- Store computed values with `computedAt`; recompute when endpoints change or on demand. Show the manual override if set.
- Respect rate limits: debounce and never recompute in a loop during sync.

### 6.4 Map views
- Per-trip map: lodging, key stops, transport endpoints; filter by day.
- Optional all-trips map from the list screen (pins for each upcoming trip's destination).

### 6.5 Packing templates
Ship defaults: Beach, Snow, Hut trek, Road trip, International. Users can edit templates and create new ones. "Start from template" copies items into the trip's list (does not link live).

### 6.6 Calendar export (EventKit)
- Export a trip to a user-chosen calendar: one all-day event spanning the trip, plus timed events for flights and lodging check-in/out.
- Store `eventIdentifier`s so re-export updates instead of duplicating; "Remove from calendar" deletes them.
- Any calendar account on the device works (iCloud, Google, Exchange), so a Google calendar added to iOS will pick these up.

### 6.7 Printable PDFs — full itinerary and 1–2 page summary
"Print / Export PDF" (trip toolbar "…" menu, context menu, ⌘P on Mac) offers two formats:

**A. Full itinerary** (any length): cover (title, dates, travelers), getting-there summary, stays, day-by-day itinerary, key contacts/confirmation codes, map snapshot (`MKMapSnapshotter`).

**B. Trip summary — hard limit of 2 pages** (the one to stick on the fridge or hand to grandparents):
- **Page 1 — At a glance:** title, dates, nights, travelers (initials + names); a small map snapshot with numbered pins; **Getting there** (each flight: date, airline + flight number, local departure → arrival times, confirmation code; each drive: date, from → to, drive time); **Stays** (name, address, check-in/out dates and times, confirmation code, phone); **Key contacts** (host/hotel phone, emergency contact from Settings); trip stats line (§6.20: "✈︎ 11h 20m · 🚗 6h 40m").
- **Page 2 — Day by day:** one compact block per day with up to ~6 one-line entries (time · icon · title · assignee initials when not everyone, §6.22). Nap windows show as a single "Nap 12:30–2:30" line per day when the toddler toggle is on.
- **Fitting rule — cut content, never shrink type below 9 pt or margins below 0.5 in.** Render, measure, and if it overflows 2 pages, drop content in this order until it fits:
  1. notes and descriptions;
  2. the map snapshot;
  3. options and minor entries (meals, short stops), keeping flights, drives, check-ins/outs, must-do stops and timed bookings;
  4. combine consecutive same-place days ("Days 3–5 · Maui — beach days, see app").
  
  Never drop flights, stays, confirmation codes or dates. If a trip still can't fit, the last day block says "+ N more items in the app". Short trips naturally produce a single page.
- **Options sheet before rendering:** Include confirmation codes (on by default; turn off before handing to someone outside the family), Include phone numbers, Who it's for (Everyone or one traveler's plan, §6.22), Paper size (Letter / A4 from locale), Color or black-and-white.
- **Never included:** Travel ID numbers, comfort data, personal calendar events (§6.23) and email content.

**Both formats:** rendered from the shared timeline builder (§3) with SwiftUI `ImageRenderer` into a paginated PDF context. The output is a real PDF with selectable text (not an image), with a footer showing "Generated <date> · We Should Go". Share via the share sheet, print with the system print dialog (`UIPrintInteractionController` / `NSPrintOperation`), or save to Files. An App Intent "Print trip summary" (§6.18) works from Siri/Shortcuts.
- **Tests:** snapshot-test the summary layout; a 7-day trip with 3 flights, 2 stays and 25 activities renders in ≤ 2 pages with all flights, stays and codes present; a 2-day drive trip renders on 1 page; no Travel ID string ever appears in either PDF's text.

### 6.8 Travel credits
Household-level list with provider, amount, expiry, and optional linked trip. Trip detail shows "Credits available" if any unused credit's provider matches a transport leg's airline.

### 6.9 Widgets, Live Activities & controls
- **Countdown widget** (small/medium, plus Lock Screen circular/rectangular and StandBy): next trip, days to go, cover image.
- **Today's plan widget** (medium/large, plus the **iOS 27 extra-large iPhone size** for a full-day timeline): during a trip, today's timeline and next transport leg.
- **Interactive packing widget:** checks off packing items via an App Intent button without opening the app.
- **Drive-day Live Activity** (drive legs only — flights use Wallet's Live Activity, §6.18): next stop, ETA, next saved food/kid option ahead on the route. Start it manually or automatically at a drive leg's departure time.
- **Control:** "Capture trip idea" (§6.18).
- App Group shared container for widget data; widgets read a small precomputed snapshot written by the repository on every save/sync (never the full store). Call `WidgetCenter.reloadTimelines` only for affected kinds.

### 6.10 Duplicate trip
Copies structure (places, packing lists, itinerary skeleton) without dates or confirmation codes — useful for annual trips.

### 6.11 Travel IDs, Global Entry renewals & booking checklist

**Global Entry rules to model** (put these in one `TrustedTravelerRules` file with a "last verified" date and a link to `https://ttp.dhs.gov`, because CBP has changed them before):
- Membership lasts 5 years; the expiration date falls on the member's birthday.
- Renewal can be submitted up to 12 months before expiration.
- If the renewal is submitted **before** expiration, benefits continue for up to 24 months past expiration while CBP processes it (the grace period has been 6 and 18 months in the past — keep it a constant, not hard-coded logic).

**Reminder schedule** (per traveler, per program; each one can be turned off):
1. Renewal window opens — 12 months before `expiresOn` ("You can renew <name>'s Global Entry now").
2. Nudges at 9, 6, 3 and 1 month(s) before expiry, only while status is still `active`/`renewalWindowOpen`.
3. Final warning 2 weeks before expiry: "Submit before <date> to keep the grace period."
4. When the user marks `renewalSubmitted`: stop the nudges; if expiry passes while pending, show "Grace period — benefits valid until <submitted/expiry + grace>" and, before any international trip during the grace period, remind them to carry proof of pending renewal.
5. `conditionallyApproved`: reminder to schedule the interview / Enrollment on Arrival; `interviewScheduled`: reminders 1 week and 1 day before `interviewAt`, with location.
6. `approved`: prompt to enter the new expiry date and reset the cycle.
7. Passport renewed (passport `expiresOn` changes): checklist item "Update passport in your Trusted Traveler account."
Same engine handles TSA PreCheck, NEXUS, SENTRI, CLEAR with per-program rule sets (renewal window and term configurable per program).

**Booking checklist** (on every flight `Transport`):
- For each traveler on the trip: ☐ Known Traveler Number added to reservation ☐ Frequent flyer number added ☐ Seats.
- Auto-match the flight's airline (`iataCode`) to that traveler's `LoyaltyAccount`; one tap (Face ID) copies the right number.
- Booking import (§6.1) should detect whether a KTN / frequent-flyer number appears on the confirmation and pre-tick the box.
- Flight cards show a warning badge until the checklist is complete; optional reminder 72 h before departure if anything is unticked.

### 6.12 Smart Import — start trips from photos, handwritten notes, lists and links
Goal: turn loose inspiration into Idea trips in a couple of taps. Booking import (§6.1) handles *confirmations*; Smart Import handles *ideas*.

**Inputs** (in-app "Capture ideas" sheet, Share Extension, paste, and drag-and-drop on iPad/Mac):
- **Photo of a destination** — camera, Photos picker, or shared from Photos/Instagram/etc. (landscape, landmark, trail sign, a guidebook or magazine page, a screenshot of a social post).
- **Handwritten notes** — scanned with VisionKit's document camera (`VNDocumentCameraViewController`, multi-page), or a single photo.
- **Digital lists** — pasted text, a shared Notes note, a Reminders list, a CSV/text file, or a list of URLs.
- **Links** — a web page, a shared Apple Maps place, or a social post URL.
- Mixed batches are fine (e.g., 5 screenshots + a pasted list in one go).

**Pipeline** (on-device by default; every step is independent so failures degrade gracefully):
1. **Gather signals per item**
   - Photo location metadata (`PHAsset.location` / EXIF GPS) → reverse geocode with `CLGeocoder`/MapKit. Strongest signal when present (photos taken on-site); screenshots usually have none.
   - Text in images via Vision text recognition (`RecognizeTextRequest`, accurate mode, language correction on; handwriting supported). Keep line order and bullets — list structure matters.
   - Image understanding via Foundation Models **image input** (on-device first) for photos without readable text: "What place or type of place is this? Name it only if identifiable; otherwise describe it (e.g., 'alpine lake with granite peaks')."
   - Shared Maps places arrive as `MKMapItem` — use directly, no AI needed.
   - URLs: fetch title/description with LinkPresentation (`LPMetadataProvider`), then treat as text.
2. **Extract candidates** with a `@Generable` struct:
   `CandidateDestination { name, region?, country?, kind (city | park | beach | ski area | trail | region | venue | event | vague), confidence (high | medium | low), evidence (what text/feature it came from), dateHint? ("Presidents Day weekend", "spring 2027"), tripTypeHint? (snow, beach, hiking…), notes? }`
   Rules in the prompt: never invent a destination; "vague" is allowed ("somewhere with hot springs") and becomes a brainstorm seed instead of a trip.
3. **Verify** each named candidate with MapKit (`MKLocalSearch`) → coordinates + canonical name. No match → keep as low confidence and flag it.
4. **Group**: suggest combining candidates into one trip when they're near each other or clearly one itinerary (e.g., a handwritten "Kyoto → Osaka → Nara" becomes one trip with 3 stops; "Big Bear, Mammoth, Tahoe" stays 3 separate ideas). The user can merge/split on the review screen.
5. **Dedupe** against existing trips and ideas (same place within ~25 km or matching name) → offer "Add to existing trip" instead of a new one.
6. **Resolve date hints** into a tentative date window (holiday weekends, seasons) relative to today; never set firm dates — store as `targetWindow` text + optional start/end marked tentative.

**Review screen** (always shown — nothing is created silently):
- One card per proposed trip: title, map pin(s), confidence badge, evidence snippet, source thumbnail, date hint.
- Checkbox to include, edit name, merge/split, "Add to existing trip", change type tags.
- "Create N trips" button → creates Trips with `status = idea`, tags, key stops as `Place`s, tentative window, and the **original photo/scan/text attached** as the source (Attachment) so nothing is lost.
- Optional checkbox "Get best time & booking tips" → queues a brainstorm (§7) for each created idea, using the user's default AI model; results fill each trip's `aiBrief`.
- "Vague" items appear in a separate "Brainstorm these" section that opens §7 pre-filled.

**Model routing:** on-device for single photos and short lists. Long lists or multi-page scans: chunk into batches (~15 lines each) to stay within the 4,096-token on-device window, or offer "Think deeper" (Private Cloud Compute, larger context) for one pass. Photos never leave the device unless the user chooses Think deeper or the optional Claude tier.
**No-AI fallback** (devices without Apple Intelligence): split text into lines/bullets, strip list markers and dates, run each line through `MKLocalSearch`, and use photo GPS + Maps shares directly. Same review screen, lower confidence badges.

**Shortcuts & Siri:** expose App Intents — "Save trip idea" (accepts image, text or URL) and "Capture trip ideas" (opens camera). This enables the Action button, Control Center, Back Tap and share-sheet Shortcuts.

**Tests (Smart Import):** a fixture set of real-world samples (a neat handwritten list, a messy one, a phone photo with GPS, a screenshot without GPS, a pasted list with bullets and dates, a Maps share, a URL) with expected candidates; assert no invented destinations and correct grouping.

### 6.13 Family & toddler planning
**"Kid stuff nearby" button** — available on every airport (depart, connection, arrive), lodging, Place, and drive-leg break point:
- Searches with MapKit (`MKLocalPointsOfInterestRequest` / `MKLocalSearch` + `MKPointOfInterestFilter`) for: playgrounds, parks, zoos, aquariums, beaches, amusement parks, museums (plus a "children's museum" query), libraries (story time), swimming, mini golf, and **public restrooms**. Use the `.playground` POI category if the SDK has it; otherwise search `.park` plus a "playground" text query. Add text queries for "splash pad", "indoor playground", "petting zoo".
- Radius presets: 5 / 15 / 30 min drive from the anchor. Rank by drive time from the anchor (`MKDirections` ETA, top ~15 only to respect rate limits) rather than straight-line distance.
- Results open in a sheet: list + map, category chips, drive time, "Open in Maps" (for live hours, photos, ratings — MapKit doesn't return ratings). Tap ☆ to **save as an option** (`status = option`, `foundVia = kidFinder`, `anchor` set). Nothing is added to the itinerary unless the user says "Make it a stop".
- **Airport-specific:** near-airport parks are for long layovers or arrival day. Kid play areas *inside* terminals aren't reliably in MapKit — store them as user notes on the airport, and let the Claude tiers (§7.2 Tier 3) look them up with sources when available.
- Optional AI pass (on-device): given the saved options, kids' ages and nap windows, suggest which 1–2 fit each day ("Morning: Balboa Park carousel; after nap: beach 8 min from hotel"). Suggestions only — the user confirms.

**Toddler-aware planning:**
- Kids' ages are computed at the trip dates; show "Lap infant until <date>" when a child turns 2 before or during the trip (affects ticketing).
- Itinerary shows **nap windows and bedtime** as shaded blocks for each child (toggle per trip). Warn when a planned stop or a drive leg overlaps a nap ("Leg 2 departs 12:45 — during nap; good time to drive" is a positive hint for car nappers; let the user mark the child as a car napper).
- Drive legs: suggest **break points every `driveBreakEveryMinutes`** along the route (find the nearest exit/town to each interval point), each with a one-tap "Kid stuff + food near here" search.
- **Toddler packing template** (diapers/wipes scaled by trip days, snacks, car seat, stroller, white noise, travel crib, meds/first aid, comfort items). Packing items can scale by `days` or `nights`.
- Flight checklist additions per child: car seat on board (FAA-approved label), stroller gate check, bassinet request (long-haul), and seat assignments together.
- Lodging family amenities checklist (§3) with a "Request from host" quick-copy message.

### 6.14 Food along the way (identify without committing)
**On any drive leg:** "Food along the way" button.
1. Get the route polyline from `MKDirections`.
2. Sample points along the route (every ~15 min of driving), plus extra points inside **meal windows** computed from the leg's departure time (defaults: breakfast 7–9, lunch 11:30–1:30, dinner 5–7; editable). Show each point's ETA.
3. Search each point (≈2 mi radius) for restaurant, cafe, bakery and food market categories, plus an optional text filter ("tacos", "pizza", "healthy", "kid-friendly") using a natural-language `MKLocalSearch` query.
4. Drop duplicates. For the top candidates per point, compute the **detour** (route via the restaurant minus the direct route) with `MKDirections`, capped at ~10 lookups per search.
5. Results list in route order: "Mile 84 · ~12:10 PM · +4 min detour · Cafe Name · near a park ✓" (the park flag comes from a combined kid search, so food + a playground stop can share one exit).
- ☆ saves as an **option** anchored to the leg (`routeMile`, `etaAtPlace`, `detourMinutes`). Options show as hollow pins on the leg's mini-map and in "Options nearby". They **never change the itinerary or drive time** unless promoted with "Make it a stop".
- **On the road:** saved options are cached locally so they work with poor signal; a "Next food options" view during travel day shows saved options still ahead on the route.
- **Near airports and lodging:** the same finder runs around a point (pre-flight meal near the departure airport, arrival-night dinner near the hotel), with ETA filtering ("within 10 min of hotel").
- Hours: show open/closed at ETA only if the SDK exposes hours for the map item; otherwise show phone + "Open in Maps". Don't guess hours.

### 6.15 Airport lounges you qualify for
**Memberships** (Travel IDs → Lounge access, per traveler): Priority Pass Select via Chase Sapphire Reserve (primary cardmember and authorized users each get their own), Chase Sapphire Lounge access via Sapphire Reserve, plus "other" for future cards/programs.

**Rules engine** (one `LoungeRules` file with a `lastVerified` date and source links; cards change these often):
- Sapphire Reserve → **Priority Pass Select** lounges: needs a departing boarding pass, entry within 3 hours of scheduled departure, up to **2 free guests per member**, extra guests charged (default $27 each, configurable). Lounges only — Sapphire Reserve's Priority Pass doesn't cover Priority Pass restaurants.
- Sapphire Reserve → **Chase Sapphire Lounge by The Club**: access with up to 2 guests. Chase lounges left the Priority Pass network on Aug 15, 2026, so eligibility comes from **the card, not the Priority Pass membership**. Model access per card, not just per network.
- Entry needs the **physical card or the Priority Pass digital membership** — a card in Apple Wallet isn't accepted. Show this as a travel-day reminder.
- All access is subject to capacity. Show "Capacity-controlled; arrive early or check the app" rather than promising entry.

**Per-flight lounge check** (runs for the departure airport and each connection; arrival lounges only if the lounge explicitly allows arrivals):
- Match lounges at that airport whose `networksAccepted` intersect the travelers' memberships on that flight.
- **Terminal/airside check:** flag "Different terminal — may require re-clearing security" when the lounge's terminal ≠ the flight's terminal.
- **Party math:** "Party of 4: Kyle (Sapphire Reserve) covers himself + 2 guests; 1 extra guest ≈ $27" — computed from who is on the flight, each member's free guests, and fees. Children count as guests unless the lounge's notes say otherwise.
- **Time window:** with the flight time, show "Enter after <departure − 3h>"; for connections, show layover length versus lounge hours.
- Shows on the flight card as a badge; tap for the lounge list, hours, family amenities (family room, nursing room), and "Open in Priority Pass app" / Chase lounge page links.

**Lounge data sources** (no free official Priority Pass API is available; lists change often):
1. **Chase Sapphire Lounge list in the Reference Pack** (§4a; small, U.S.-only, nine locations as of late 2026, including SAN) with `lastVerified`; it can be overridden in-app.
2. **User-added lounges** per airport (quick-add form; also via Smart Import from a screenshot of the Priority Pass app's airport page).
3. **Claude tiers** (§7.2): Tier 3a looks up current lounges at an airport/terminal with web search and sources, writing `origin = claudeWeb`. Tier 3b hands a ready prompt to the Claude app; paste the reply back to import.
4. Always offer **"Check in Priority Pass app"** (deep link / website for that airport) as the source of truth.
- Apple's on-device/PCC models must **not** generate lounge lists (stale knowledge); they may only summarize stored lounge records.
- Lounge records older than 6 months show a "verify" badge.

### 6.16 Event trips — plan around an event, or find events by type
Three entry points, all reachable from Brainstorm (§7), Smart Import (§6.12) and the "+" menu ("Plan around an event"):

**A. A specific event** — "Plan me a trip to Burning Man in 2028"
1. **Classify the intent** (§7.1a) → `specificEvent(name: "Burning Man", year: 2028)`.
2. **Resolve the event**: match against saved `Event`s by name/alias; otherwise create one. Confirm location with MapKit (Black Rock City, NV → nearest airports e.g., RNO).
3. **Get dates for the requested year**, in this priority order:
   - **Announced** dates from a source (Claude Tier 3a web search with citations, the user pasting the official page into Smart Import, or manual entry) → `dateStatus = announced`.
   - Otherwise **projected** from the event's recurrence rule, computed **in code, not by the model** (§ Recurrence below) → `dateStatus = projected`, shown as "Projected: Sun Aug 27 – Mon Sep 4, 2028 (not yet announced)".
   - Otherwise `unknown` with a typical-month window.
   - The models may *propose* a recurrence rule; the user confirms it, and code computes the dates. Apple models never assert specific future dates on their own.
4. **Create the trip**: an Idea/Planning trip with `eventID`/`eventYear`, dates = event dates ± buffers (default arrive 1 day before, leave 1 day after; editable), marked tentative while `projected`.
5. **Ticket & deadline reminders** (`Reminder.kind = eventTickets` / `bookBy`):
   - Announced phases → reminders 7 days and 1 day before each `opensAt`, plus at open time.
   - Unannounced → an estimate from the prior year's pattern if known ("Last year registration opened in <month>"), labeled estimate, plus a monthly "Check for <event> <year> ticket news" reminder until announced.
   - Other deadlines (vehicle pass, camp placement, early arrival) the same way.
6. **Logistics kick-off**: the brainstorm engine (§7) adds event-specific booking guidance (flights into the nearest airport, RV/rental timing, lodging that sells out). An event-type packing template is offered (e.g., "Desert camping festival", "Beach festival", "City festival").
7. **Family check**: compare `kidPolicy` with travelers' ages at the event dates. Warn clearly if the event is adults-only or has a minimum age. Show family-area info and a source when known; show "Kid policy unknown — verify" otherwise.

**B. Discover events by type** — "A beach art festival like Burning Man in Europe in the next three years"
1. Intent → `eventDiscovery(type: ["art festival", "beach"], similarTo: "Burning Man", region: "Europe", window: 2027–2029, constraints: [...])`. Family constraints are added automatically from travelers (e.g., "must allow toddlers") — shown as an editable chip, not silently applied.
2. Candidate events, 3–8 each with: name, location (MapKit-verified), why it matches, typical month/dates + recurrence pattern, how similar it is to the reference event (participatory art, camping, scale, gifting culture vs commercial), kid policy, ticketing model (lottery, registration, open sale) and typical sale timing, nearest airports and flight time from home, rough cost tier, and **sources**.
3. **Data quality by tier** — events change every year, so:
   - Claude Tier 3a (web search) is the preferred engine for discovery. Results carry sources and announced dates.
   - Tier 3b hands a ready prompt to the Claude app; paste the reply back and Smart Import parses it into Events.
   - Apple Tiers 1–2 (no login) can still produce candidates from general knowledge, but every one is labeled "From general knowledge — verify it still runs and its dates". They never show specific future dates except ones projected in code from a confirmed rule.
4. Actions per candidate: **Start planning** (pick a year → creates an event trip via flow A), **Watch** (creates an `EventWatch` across the chosen years), or **Compare** (side-by-side table of the shortlisted events).
5. Multi-year windows: "next three years" creates no trips by default. It produces a shortlist + watchlist, and the user picks the year to plan. Optionally "Create an idea for each year" makes tentative trips for 2027, 2028 and 2029 under one event.

**C. From Smart Import** — a photo of a festival poster, a lineup screenshot, an event web link, or a handwritten "Burning Man 2028":
- `CandidateDestination.kind` gains `event`. An event candidate goes through flow A instead of becoming a plain destination trip.

**Recurrence rules** (deterministic, unit-tested; in `EventRecurrence.swift`):
- Supported kinds: fixed calendar dates; nth weekday of a month (e.g., 2nd Saturday of June); last weekday of a month; relative to a holiday (US Labor Day, Memorial Day, Thanksgiving, Easter/Western & Orthodox, Carnival/Mardi Gras), with start/end offsets in days; "week containing" a date; manual (no rule).
- Every projection shows its rule in plain words ("Ends on Labor Day Monday; starts 8 days earlier").
- When announced dates arrive and don't match the projection, update the trip dates (if still tentative) and notify: "Burning Man 2028 dates announced — trip dates updated".
- **Test:** the Burning Man rule (start = Labor Day − 8 days, end = Labor Day) must reproduce the official 2027 dates (Aug 29 – Sep 6, 2027) and project 2028 as Aug 27 – Sep 4, 2028. Also add tests for Easter-relative events and nth-weekday events.

**Event watchlist** (Explore tab → Events):
- Every watched event shows the next edition, date status badge (Announced / Projected / Unknown), next ticket milestone, and linked trips.
- Refresh: manual "Check for updates" (Claude Tier 3a if a key is set; otherwise opens the organizer URL and offers paste-to-import). With a key, an optional weekly background refresh (`BGAppRefreshTask`) checks watched events for changed dates and ticket phases. Always cite the source and update `lastVerified`.
- Reminders for watched events are stored in the household zone (no `tripID`) until a trip is created, then get the trip's `tripID` and move to its zone.

### 6.17 Comfort & inclusion check
Goal: every destination, event, lodging area and beach shows how well it fits the user's comfort criteria (§3 ComfortProfile), with sources. Unacceptable places are filtered out of suggestions before the user ever sees them.

**Signal layers** (shown separately, never collapsed into one opaque score):
1. **Legal & safety baseline** (country, plus state/province where laws differ):
   - **Equaldex**: Equality Index (average of a Legal Index and a Public Opinion Index) and issue statuses. Free non-commercial JSON API; **attribution with a link to the Equaldex region page is required**, it's rate-limited, and the API may not be used to recreate an Equaldex-like service. Cache responses; show the link on every Equaldex value. This is a personal, non-commercial app; revisit the terms if that changes.
   - Offline/no-key fallback: bundle a yearly snapshot of the Equaldex legal index from Our World in Data's CSV, with attribution and year.
   - **Europe:** ILGA-Europe Rainbow Map (annual, 49 countries, % score). There's no API, so bundle the yearly table with a source link. Display ILGA's own caveat: it measures laws and policies, not daily life.
   - **U.S. cities:** HRC Municipal Equality Index. The 2025 edition is the latest; the next is due in 2027. Bundle scores for the cities the user travels to or imports.
   - **Women's safety & inclusion:** Georgetown Institute for Women, Peace and Security + PRIO **WPS Index** (biennial; 2025/26 edition ranks 181 countries). It includes security indicators such as perceived community safety. No API: bundle the country table with edition year and source link. Check the license (earlier editions are CC BY-NC — fine for this non-commercial app).
   - **Criminalization / enforced-dress flags** (same-sex relations; gender-expression laws; legally enforced modest dress for women, e.g., religious-police or public-decency laws targeting women's clothing) → `avoid` when the matching hard stop is on.
   - Note in code comments and in the UI help: the U.S. State Department's traveler page now covers only "LGB travelers" and no longer addresses transgender or gender-nonconforming travelers. Don't rely on it for gender-expression questions; prefer the sources above.
2. **Dress norms** (the part legal indexes don't capture), assessed **for men and for women separately** so the badge row can show, e.g., "✅ bikinis/thong bikinis common · ⚠️ Speedos uncommon": beachwear culture (bikini and thong bikini acceptance, Speedo/thong acceptance, topless norms), revealing or gender-nonconforming streetwear and nightlife wear, street harassment of women in revealing clothes, local rules against swimwear or shirtlessness away from the beach, dress codes at religious/heritage sites, clothing-optional beaches. Source: Claude Tier 3a web search with citations, Tier 3b paste-back, or user notes. Apple Tiers 1–2 may summarize stored data but **must not assert laws or norms from general knowledge** without a "verify" label.
3. **Scene signals**: queer neighborhoods, Pride dates (these feed §6.16 as events), LGBTQ+-welcoming beaches, venues and lodging areas. Same sourcing rules as layer 2.
4. **Event culture** (§6.16): self-expression and dress norms at the event itself (e.g., participatory art gatherings that explicitly encourage radical self-expression vs. family-oriented festivals with dress codes).
5. **Personal ground truth**: the family's own `ComfortRating`s from past trips outrank everything else in display order ("You rated this 5/5 in 2026").

**Where it shows up:**
- **Brainstorm & event discovery (§7, §6.16):** the profile's criteria appear as pre-filled constraint chips on every request (removable per request). `avoid` destinations are filtered before ranking. Candidates show a per-criterion badge row (e.g., ✅ LGBTQ+-welcoming · ✅ femme/revealing menswear OK · ✅ bikinis & thong bikinis common · ⚠️ conservative dress at old town churches).
- **Smart Import review (§6.12):** each proposed trip shows its badge row.
- **Trip detail:** a "Comfort" section with the layers above, sources, last-verified dates, and "Refresh with Claude" when a key is set.
- **Kid stuff / food / places finders:** optional filter "Only places tagged welcoming". Beaches can be tagged by the user (e.g., "relaxed beachwear", "gay beach", "clothing-optional").
- **Packing nudges:** if any stop on the trip has conservative dress norms, suggest a cover-up for that day only.
- **Post-trip prompt:** a few days after a trip ends, ask each adult traveler for a quick ComfortRating per destination (skippable). Each adult rates separately, so experiences that differ by gender are captured instead of averaged away.

**Privacy:**
- The ComfortProfile lives in the private `travel-ids` zone.
- On shared trips, comfort badges and notes are hidden from participants unless `shareOnTrips` is on (per-trip override available). Grandparents see the itinerary, not the comfort notes.
- AI requests send the criteria as plain constraints ("must be LGBTQ+-welcoming; accepting of men in femme or revealing clothing; accepting of women in revealing clothing and bikinis"). Nothing about who in the family the criteria apply to is sent.

**Grounding tool (§7.2):** `comfortCheck(regionOrPlace)` returns cached ComfortCheck data (and triggers a refresh if older than 12 months), so models cite stored, sourced data instead of guessing.

**Tests:** a country with criminalization laws, or with legally enforced modest dress for women, is excluded from brainstorm results when the matching hard stop is on, and shows `avoid` with its source when viewed directly; dress-norm badges render separately for men and women; WPS Index values show edition year and source; every Equaldex value renders with its attribution link; with no network, the bundled snapshot is used and labeled with its year; on a trip shared to a second Apple ID with `shareOnTrips = false`, no comfort data is visible.

### 6.18 System integrations (link in; don't rebuild)
- **Apple Wallet boarding passes:** on iOS 26+, supported airlines' Wallet passes provide the flight Live Activity, airport maps and Find My luggage tracking. We Should Go stores the `.pkpass` (or detects the pass already in Wallet via PassKit) and shows **"Open boarding pass"** on the flight card on travel day. It does **not** build its own flight-status Live Activity (still out of scope, §11).
- **Apple Maps lists & guides:** accept shared Apple Maps guides/lists and place links in Smart Import (§6.12), and import them as Places (options by default).
- **Passwords app:** loyalty accounts link to the Passwords app/website; no credentials are stored (§3).
- **Calendar:** §6.6.
- **Siri AI, Shortcuts & Spotlight (iOS 27):** App Intents are how the new Siri reaches third-party apps. Expose:
  - **App Entities:** `TripEntity`, `TimelineEntryEntity` (flight, stay, stop, activity), `PlaceEntity`, `PackingItemEntity`, `TravelerEntity` (name only, never ID numbers). Index trips, entries and places in the **Spotlight semantic index** (`IndexedEntity`) so Siri can answer "When do we leave for Big Bear?" or "Where are we staying in Maui?" from personal context.
  - **App Intents:** Add place to trip (accepts a Maps place, URL, or text), Save trip idea (image/text/URL, §6.12), Import booking (text/file/email, §6.19), What's next on my trip, Open trip, Check packing item, Print trip summary (§6.7), Show my travel stats (§6.20), Start brainstorm, Show lounge options for my next flight. Adopt the matching **App Schemas** where Apple provides one.
  - **Controls:** a Control Center / Lock Screen control "Capture trip idea" (opens the camera capture sheet) and Action button support through the same intent.
  - Never expose Travel ID numbers or comfort data through intents, entities or the Spotlight index.
- **Weather:** WeatherKit (§5.2), attribution displayed as Apple requires.

### 6.19 Email booking search — find current and upcoming reservations
Goal: "Find my bookings" scans the user's mailbox for flights, hotels, rentals, car rentals, restaurant and activity reservations dated today or later, and proposes them for the right trips. Everything runs on the device; email content is never sent to any server except the mail provider's own API.

**Ways in** (build in this order):
1. **Siri AI (iOS 27, no setup).** Siri's personal context can already search Mail. Expose an App Intent `ImportBookingIntent` (accepts text, a file or an email) and the `TripEntity`, so "Find my upcoming trip bookings in Mail and add them to We Should Go" can hand matches to the app. Siri's behavior may vary, so test it as a convenience, not the main path.
2. **Gmail connection (opt-in, main path for Gmail users):**
   - Sign-in: OAuth 2.0 with PKCE via `ASWebAuthenticationSession`, scope `https://www.googleapis.com/auth/gmail.readonly`, using the developer's own Google Cloud project. Tokens live in the Keychain, device-local.
   - **Known limitation:** a personal Google Cloud project left in "Testing" publishing status gets refresh tokens that expire after 7 days. Publishing it requires Google's verification for the restricted Gmail scope, which isn't worth it for a family app. So: add the family's Google accounts as test users, and when the token expires, show a one-tap "Reconnect Gmail" banner. Note this in Settings and the README.
   - Query: Gmail search operators from the Reference Pack (§4a), e.g. `newer_than:18m (subject:(confirmation OR itinerary OR reservation OR booking OR "e-ticket") OR from:(<airline/hotel/OTA domains>)) -category:promotions`. Fetch only matching message IDs, then the full message for each.
3. **Any mailbox, manual:** Share an email from Mail (or Gmail/Outlook apps) to the Share Extension (§6.1). This always works and is the fallback for iCloud Mail and Outlook.
4. **Later (out of scope for v1.1):** IMAP with an app-specific password for iCloud Mail/Outlook (§11).

**Extraction pipeline** (per message):
1. **Structured markup first:** many airline, hotel and booking-site emails embed schema.org reservation markup (`FlightReservation`, `LodgingReservation`, `RentalCarReservation`, `FoodEstablishmentReservation`, `EventReservation`) as JSON-LD or microdata, the same markup Gmail uses for its booking cards. Parse it deterministically: reservation number, names, times with offsets, airports, addresses.
2. **Otherwise** run the on-device booking extractor from §6.1 (`@Generable`), trimming boilerplate to fit the context window. PDFs attached to the email go through PDFKit text extraction first.
3. **Filter:** keep reservations whose end date ≥ today; mark cancellations ("Your reservation has been cancelled", `reservationStatus = Cancelled`) and changes (same reservation number, newer email wins).
4. **Dedupe** against existing bookings by `reservationNumber` + provider, then by date/time/place similarity. Show updates as "Changed" rather than as new items.
5. **Match to trips** by date overlap and destination. Otherwise propose "New trip: <city>, <dates>" (status `booked`).

**Review inbox** ("Found bookings", in Explore → Inbox and as a banner on Trips): cards grouped by proposed trip, each showing the source email subject, sender and date, the extracted fields, and a confidence level. Actions per card: Add to trip, Pick a different trip, Ignore (remembered by message ID so it doesn't come back), and Attach the email as a PDF (optional; off by default). Nothing is added without the user tapping Add.

**Schedule:** on demand ("Find my bookings") plus an optional daily background check (`BGAppRefreshTask`) while the Gmail token is valid. New finds create a quiet notification ("2 new bookings found for Maui").

**Privacy:** read-only scope; message bodies are processed in memory and discarded. Only the opaque message ID, the extracted fields and (if the user chose) the attached PDF are stored. Disconnect in Settings revokes the token and deletes all stored message IDs.

**Tests:** fixture emails (with and without schema.org markup, multi-segment flights, hotel changes, cancellations, a promotional "deals" email that must be ignored). Assert correct extraction, dedupe on a re-run, cancellation handling, and no duplicate trip creation.

### 6.20 Travel stats — per trip and running totals for the year
**Per trip** (shown on the trip Overview strip and in the summary PDF):
- **Flight time:** the sum of each segment's `arriveAt − departAt`, using real instants so time zones are handled; connections are counted per segment. Layover time is shown separately.
- **Drive time:** the sum of drive legs' computed (or manually overridden) durations; planned stops are excluded.
- **Distance:** great-circle miles between airports (from the Reference Pack airports table) plus routed drive miles.
- **Also:** number of flights, nights away, stays, and new states/countries.
- Shows "Planned" for future trips and "Actual" for completed ones (trips marked completed, using the final itinerary).

**Year view** ("Travel stats", from the Trips tab toolbar; year picker; Swift Charts):
- Running totals for the selected year: flight time, drive time, miles flown and driven, trips, nights away, and countries/states visited (map).
- Completed vs. still planned shown as stacked values ("38 h flown so far + 12 h planned").
- Monthly bar chart (flight vs. drive hours); a per-traveler breakdown that uses who's-doing-what assignments (§6.22), so a traveler who skipped a leg isn't credited with it; and a comparison with the previous year.
- Cancelled trips are excluded. Ideas never count.
- Widget (small/medium): "2027 so far: 38 h flying · 52 h driving".
- All values are computed by one pure function in `WeShouldGoDomain` (unit-tested with time-zone-crossing flights, overnight flights, manual drive overrides and per-traveler splits).

### 6.21 Apple Watch app
Purpose: travel-day glanceability, not planning. Read-mostly, with a few quick actions.
- **Screens:**
  - **Up next** (default): the next entry for "me" (§6.22), with time, place and countdown, and "Directions" (opens Maps on the Watch).
  - **Today:** today's timeline for me, with a toggle for everyone.
  - **Trips:** upcoming trips with countdowns.
  - **Packing:** checklist that can be checked off.
  - **Codes:** confirmation codes for today's flights and stays, shown large for a front desk or check-in counter. This screen is off by default and can be turned on in Watch preferences.
- **Complications & Smart Stack widgets** (WidgetKit for watchOS): days to the next trip; next entry time; drive ETA during a drive leg. The iPhone's drive-day Live Activity (§6.9) appears in the Watch Smart Stack automatically.
- **Data:** the iPhone pushes a compact snapshot (the next 14 days of entries for active and upcoming trips, plus packing lists) via WatchConnectivity (`updateApplicationContext`; `transferUserInfo` for check-offs sent back). The Watch works offline from the last snapshot. It never receives Travel ID numbers, comfort data, email content or personal calendar events.
- **Notifications:** iPhone reminders mirror to the Watch automatically. Check-in and ticket-sale reminders include an action button ("Open boarding pass" on iPhone).
- **Siri on Watch:** the same App Intents (§6.18) — "What's next on my trip?"
- **Tests:** snapshot encode/decode round-trip; check-offs on the Watch reach the iPhone and sync to other participants.

### 6.22 Who's doing what
- **Assignments:** every timeline entry can be assigned to specific travelers (`assigneeIDs`; empty = everyone). Optional **responsible** person per entry: driver for a drive leg, the person booking a reservation, or who brings something. Lodging can list rooms with occupants.
- **Quick assignment UI:** avatar chips on each entry; tap to toggle people; long-press an entry → "Only me", "Split group…". **Split group** duplicates an entry slot into parallel entries with different assignees (e.g., 10:00–12:00: Kyle + kid → playground; partner → spa).
- **Views:** people filter (Everyone · Me · each traveler) on Plan (list and calendar), the Map, widgets, Watch and the summary PDF. When the group splits, the calendar layout shows parallel columns for the overlapping entries.
- **Checks:** a warning when a traveler is in two overlapping entries; when a **child is in an entry with no adult**; when a child's nap window overlaps an entry they're assigned to (§6.13); and when a drive leg has no driver. Warnings show as badges, not blockers.
- **"Me" on each device:** each share participant is mapped to a traveler (`participantTravelerMap`, set when they accept the share, with a one-time "Which traveler are you?" prompt). Kids without devices are travelers with no participant.
- **Notifications by assignee:** each device schedules reminders only for entries assigned to its "me" (or to everyone). Example: only the driver gets "Leave in 30 min".
- **Responsibility list:** Lists view → "To do by person" groups open bookings, checklist items and packing by responsible person.
- **Stats** (§6.20) and packing (per-traveler lists) use the same assignments.

### 6.23 My calendar inside the trip calendar view
- **Calendar layout** of the Plan view: day, 3-day and week grids by hour, in the trip's local time zone. Trip entries appear as solid blocks (colored by kind, with assignee initials).
- **Personal calendar overlay:** with permission (EventKit full access, requested the first time the user turns on the overlay), show events from the user's chosen calendars (iCloud, Google, Exchange — anything in the iOS Calendar app) that fall within the trip dates. They appear as **muted, read-only blocks** labeled with the calendar's color and name. Tapping one opens the system event view (`EKEventViewController`).
- **Choose calendars** in Settings (device-local) with a per-trip "Show my calendar" toggle. Skip events the app itself exported (§6.6, matched by stored `eventIdentifier`s) so nothing appears twice.
- **Conflict hints:**
  - A personal event during the trip that requires presence at home ("Dentist Tue 2:00 PM — you'll be in Maui").
  - A personal event overlapping a trip entry.
  - When creating or editing trip dates, the date picker shows a busy-day strip from the overlay calendars, which helps pick dates.
  
  Hints are informational; the user can dismiss each one.
- **Privacy:** personal calendar events are **never** stored in SwiftData, synced to CloudKit, shared with participants, sent to any AI model, or included in PDFs, widgets or the Watch snapshot. Each participant sees only their own calendars on their own device.
- **Mac/iPad:** the week grid is the default layout on wide screens.

---

## 7. AI Trip Brainstorm

### 7.1 What it does
The user describes a trip in plain language, e.g.:
- "Drive to play in the snow, 2–3 nights, kids, max 3 hours each way"
- "Plane ride to a warm beach destination with ample car-free public transit, 5–7 nights, spring break"

The app returns **3–6 destination suggestions**, each with:
- **Why it fits** (2–3 sentences tied to the stated criteria)
- **Getting there**: drive time from home, or typical flight routing/duration from the home airport (nonstop vs connecting)
- **Best time of year** (months), **months to avoid** and why (weather, crowds, closures, hurricane/monsoon season, chain-control season for snow drives)
- **When to book**: suggested booking window for flights and lodging (e.g., "book flights 2–3 months out; lodging for holiday weekends fills 4–6 months out") and any hard deadlines (permit lotteries, hut reservations opening dates)
- **Car-free score / local transport notes** when relevant
- **Rough cost tier** ($–$$$$) and what drives it
- **Key stops** (3–5 named places)
- **Watch-outs** (e.g., chains required, altitude, rental car needed after all)
- **Sources** (URLs) for anything time-sensitive — only when the active model has live web access (Claude provider). Apple models show a "General guidance — verify before booking" label instead.

Actions on each suggestion:
- **Save as Idea** → creates a Trip with `status = idea`, tags, key stops as `Place`s (geocoded via `CLGeocoder`/MapKit search), and the full suggestion stored in `aiBrief`.
- **Create booking reminders** → turns the "when to book" guidance into `bookBy` reminders relative to the user's target travel dates (asks for approximate dates first).
- **Refine** → follow-up chat ("cheaper", "fewer connections", "somewhere we haven't been") that keeps the conversation context.

Brainstorm sessions are saved (household zone) so they can be revisited and shared.

### 7.1a Intent classification (first step of every brainstorm)
Before generating anything, classify the request with a small `@Generable` enum (on-device is fine):
- `destinationDiscovery` — "warm beach with car-free transit" → §7.1 flow
- `specificDestination` — "plan Maui in April" → creates/opens a trip, then booking guidance
- `specificEvent(name, year?)` — "Burning Man in 2028" → §6.16 flow A
- `eventDiscovery(types, similarTo?, region?, yearWindow?)` — "a beach art festival like Burning Man in Europe in the next three years" → §6.16 flow B
- `mixed` — e.g., "snow trip that lines up with a winter festival": run event discovery, then destination guidance around the chosen event

Show the parsed intent as editable chips (type, region, years, constraints) above the results so a misread is fixed in one tap rather than by retyping.

### 7.2 Model tiers (all through the Foundation Models framework)
Use the **Foundation Models framework as the single AI API** for brainstorming, refining and booking import. From iOS/macOS 27 the framework works with multiple models behind one Swift API (on-device, Apple's Private Cloud Compute model, and third-party providers that conform to its language-model protocol). Wrap model selection in one small `AIModelRouter` so views never care which model ran.

| Tier | Model | Login / key | When used |
|---|---|---|---|
| **1. Default** | Apple on-device model (`LanguageModelSession()`) | None | Everything by default: booking import, first-pass brainstorm, refine. Offline-capable. |
| **2. "Think deeper"** | Apple Foundation Model on **Private Cloud Compute** (`PrivateCloudComputeLanguageModel`, iOS/macOS 27+) | None — uses the device's iCloud account; no API key, no token cost | User taps **Think deeper** on a brainstorm, or sets it as the brainstorm default in Settings. Also auto-offered when an on-device request hits the context limit. |
| 3. Optional, off by default | Claude via a custom provider conforming to the Foundation Models language-model protocol (plain `URLSession`, no SDK) | Anthropic API key | Only if the user adds a key. The only tier with live web search + cited sources. |

**Tier 1 — on-device (default)**
- 4,096-token context per session: keep the system prompt short, ask for 3 suggestions, keep each suggestion compact, start a fresh session for each Refine round (carry forward only a short summary).
- Use `@Generable` structs for `BrainstormResult` so output is always valid Swift data (no JSON parsing).
- Latency: call `prewarm()` on the session when the brainstorm or import sheet opens, and use streaming (`streamResponse`) so partial results render as they arrive (§8.4). Cache results by request hash for 24 h so re-opening a sheet doesn't re-run the model.

**Tier 2 — Private Cloud Compute ("Think deeper")**
- Same `@Generable` types and prompts; ask for up to 6 suggestions and richer reasoning. Use the higher reasoning level for brainstorms if the API exposes one.
- Check `model.isAvailable` before showing the button; hide it otherwise (older OS, no Apple Intelligence, region).
- **Usage limits:** Apple applies a daily per-user limit (higher with iCloud+). Catch the limit error and fall back to Tier 1 with a short notice ("Daily deep-think limit reached — using on-device model").
- **Eligibility:** Apple says no-cost PCC access is for apps in the App Store Small Business Program with under 2M downloads. **Verify early (Phase 5, first task)** that it works for a personal build installed via Xcode/TestFlight on the user's developer account; if not, hide Tier 2 and note it in the README.
- Privacy: requests go to Apple's Private Cloud Compute (not stored, used only for the request).

**Tier 3 — Claude (optional)**
- **No "Sign in with Claude."** There is no supported way for a third-party iOS app to use the user's Claude app login or subscription. Use one of the two paths below.
- **3a. Claude API key** (in-app, fully automatic):
  - Implement as a provider conforming to the Foundation Models `LanguageModel` protocol, so it plugs into the same `LanguageModelSession` as Tiers 1–2.
  - Anthropic publishes an official Swift package for this, but using it would break the zero-dependency rule. **Default: hand-roll the conformance with `URLSession`.** Ask the user before switching to the package.
  - POST `https://api.anthropic.com/v1/messages` with headers `x-api-key` and `anthropic-version: 2023-06-01`. Model is configurable (default `claude-sonnet-5-5`).
  - Enable the web search server tool (check https://platform.claude.com/docs for the current version), map citations into `sources`, and handle `pause_turn`.
  - Store the key in the Keychain only. Add a `// TODO(distribution)` marker: a public release would need a server proxy.
  - In Settings, add a help line: "Max, Ultra and Team plans include monthly API credits; create the key in a Console organization linked to your plan."
- **3b. "Send to Claude app" hand-off** (uses the Claude app already signed in on the phone; no key; manual round trip):
  - On a brainstorm or Smart Import result, offer **Ask Claude app**. It builds a self-contained prompt with the description, home base, constraints, and the instruction "reply with a plain list: destination — best months — when to book — key stops — sources".
  - Hand the prompt to the Claude app via the share sheet / copy to clipboard (`UIActivityViewController` with the text; plus "Copy prompt").
  - The user runs it in the Claude app, then shares or pastes Claude's reply back into We Should Go. **Smart Import (§6.12) parses it** into Idea trips, keeping the sources and booking advice in each trip's `aiBrief`.
  - Nothing beyond the prompt text is sent. No Travel IDs, confirmations or documents are ever included.

**Grounding tools (all tiers, no login needed)** — give the session Foundation Models `Tool`s backed by Apple frameworks so suggestions use real data:
- `searchPlaces(query, near)` → MapKit `MKLocalSearch` (verifies destinations and key stops exist, returns coordinates).
- `driveTime(from: home, to: place)` → `MKDirections` ETA (enforces "max 3 hours each way" with real numbers).
- `pastTrips()` → titles/destinations from the user's own trips (only if the "avoid repeats" toggle is on).
- `kidActivitiesNear(place, radiusMinutes)` and `foodAlongRoute(legID, mealWindow)` → the §6.13 / §6.14 finders, so brainstorms can say "3 playgrounds within 10 min of the lodging" from real data.
- `travelers()` → kids' ages at the trip dates and nap windows (no ID data), so suggestions respect toddler constraints.
- `comfortCheck(regionOrPlace)` → sourced ComfortCheck data (§6.17), so destination and event suggestions are filtered and badged from stored data.
Results from tools are facts; seasonality and booking-window advice from Tiers 1–2 is model knowledge and must carry the "verify before booking" label.

**Request context:** `BrainstormRequest` = user description + home location, home airport(s), traveler count (and kids yes/no if set), date window if given, "avoid repeats" toggle. Never send trip confirmation codes, documents, or any Travel ID data to any model.

Settings → AI: brainstorm default (On-device / Think deeper), "Offer Think deeper automatically" toggle, optional Claude API key, "Show 'Ask Claude app' button" toggle (on by default), "avoid repeats" toggle.

### 7.3 Prompting notes
- System prompt tells the model it's a family trip-planning assistant, to respect hard constraints (max drive time, car-free, budget) strictly and say when nothing fits, to give month ranges rather than single dates, and to state uncertainty rather than invent specifics (prices, schedules).
- Include the current date so "when to book" is relative to now.
- Keep a small prompt test suite with the two example descriptions above, run against Tier 1 and Tier 2, asserting every suggestion has best-months and booking guidance and that drive-time constraints match the `driveTime` tool. Use Apple's Evaluations framework (iOS/macOS 27) if available, otherwise Swift Testing (opt-in, device-only).

---

## 8. Design & UX (current Apple design language — Liquid Glass, iOS 26/27)

### 8.1 Foundations
- **Use system components first.** Standard `TabView`, `NavigationStack`/`NavigationSplitView`, toolbars, sheets, menus, `List`/`Form` and `.searchable` pick up Liquid Glass and its iOS 27 refinements automatically, including the user's Liquid Glass clear-to-tinted setting. Custom chrome doesn't.
- **Glass is for the navigation/control layer only** (tab bar, toolbars, floating map controls, the "Up next" accessory). Content cards use standard grouped backgrounds, not `.glassEffect`. Use `.glassEffect` and `GlassEffectContainer` only for custom floating controls over the map; never stack glass on glass.
- **Let content run edge to edge:** trip cover images and maps sit under the bars; use `backgroundExtensionEffect()` for hero images next to the iPad/Mac sidebar.
- **Typography & icons:** system text styles only (no fixed sizes), large navigation titles on top-level screens, SF Symbols with hierarchical rendering. One symbol per entry kind: `airplane`, `car.fill`, `bed.double.fill`, `mappin`, `fork.knife`, `figure.and.child.holdinghands`, `checklist`, `doc.text`, `person.badge.key` (Travel IDs), `sofa` (lounges), `ticket` (events).
- **Color:** one accent color plus semantic system colors. Each traveler's `color` appears only as small dots/initials, never as large fills. Full dark mode support.

### 8.2 Navigation & chrome (iPhone)
- Tab bar per §5.0; `.tabBarMinimizeBehavior(.onScrollDown)` on scroll-heavy screens (trip list, timeline) so content gets the space.
- **Bottom accessory** (`tabViewBottomAccessory`) while a trip is in progress: a compact "Up next — Drive to Big Bear · leave 9:30" bar, like the Music mini-player. Tapping opens Today mode. It's hidden when no trip is active.
- Toolbar: primary actions grouped (`ToolbarItemGroup` / `ToolbarSpacer`); one obvious primary action per screen ("+" on Trips, "Add" on Plan); everything else lives in a "…" menu.
- **Transitions:** trip row → detail uses the zoom navigation transition (`matchedTransitionSource` + `.navigationTransition(.zoom)`) from the cover thumbnail.
- **Sheets** use detents: `.medium` for quick add/edit, `.large` for review screens. Finders over the map use a resizable sheet with `.fraction(0.25) / .medium / .large` (the Apple Maps pattern) and `presentationBackgroundInteraction(.enabled(upThrough: .medium))` so the map stays usable.

### 8.3 iPad & Mac
- `.sidebarAdaptable` tabs become a sidebar; the trip list becomes a column; trip detail fills the content area; an **inspector** (`.inspector`) edits the selected timeline entry without leaving the timeline.
- Multiple windows: "Open trip in new window" (scene per trip). Mac: menu bar commands with keyboard shortcuts (⌘N new trip, ⌘⇧I capture idea, ⌘F search, ⌘E export PDF), toolbar customization, drag-and-drop of files/images/Maps links onto a trip, and ⌘V paste into Smart Import.
- Pointer hover effects and right-click context menus everywhere a long-press menu exists on iPhone.

### 8.4 Key interaction patterns
- **Timeline (Plan):** grouped by day with sticky day headers; each entry shows local time (home time in secondary text when it differs), an icon, a title, and one status line. Nap/bedtime blocks are subtle shaded bands. Drag to reorder within a day; swipe to edit/delete; long-press for move-to-day.
- **Options vs. stops:** options are hollow pins and dashed-outline rows labeled "Option"; planned stops are solid. Promoting an option uses a clear verb button ("Make it a stop"), with an undo toast.
- **Finders (kid stuff, food along the way, lounges):** map + resizable sheet; category chips as filters; results show time/detour first, name second; ☆ saves without leaving the sheet; a small "Saved 3 options" counter confirms progress.
- **AI results (brainstorm, Smart Import, events):** stream results progressively (snapshot streaming) so the first card appears quickly. Show parsed intent/constraints as editable chips on top. Each result card carries its provenance (on-device · Private Cloud Compute · Claude with sources) and a "Verify before booking" label where §7 requires one. Nothing is saved without an explicit action; the review screen is the commit point.
- **Forms:** smart defaults (home airport, travelers on trip, time zone from airport/place), the right keyboards and `textContentType` for flight numbers, confirmation codes and addresses, and inline validation. Never block saving on optional fields.
- **Destructive actions:** undo over confirmation dialogs, except where the effect reaches other people (deleting a shared trip, stopping sharing) or is irreversible.
- **Empty states:** `ContentUnavailableView` with one clear action ("Plan your first trip", "Capture an idea", "Add a Global Entry number").
- **Badges** (comfort, renewals, lounges, checklists) always pair an icon with text and an accessibility label. Color is never the only signal.

### 8.5 Onboarding & permissions
- First launch: at most 3 steps — home airport/address, travelers (names + kids' birth dates), and an optional sample trip to explore. Everything else is discoverable later.
- **Ask for permissions in context, never up front:** camera when first scanning, location when first using "near me", calendar on first export, notifications when the first reminder is created (with a one-line pre-prompt explaining which reminders), Face ID when Travel IDs are first opened.

### 8.6 Privacy in the UI
- Travel IDs and the comfort profile are masked by default. The app switcher snapshot is blurred while those screens are visible (overlay on `scenePhase` = `.inactive`). Copy uses a 60-second, local-only pasteboard.
- Shared-trip participants never see Travel IDs or comfort data (§4, §6.17). The UI says so in the share sheet footer.

### 8.7 Accessibility (release gate, not polish)
- Dynamic Type up to the largest accessibility sizes, with layouts that stack instead of truncating. VoiceOver labels and custom rotor actions on timeline entries ("Make it a stop", "Open in Maps"). Reduce Motion replaces the zoom transition with a fade; Reduce Transparency and Increased Contrast are respected (automatic with system components). Minimum 44×44 pt hit targets. Full keyboard navigation on iPad/Mac.
- Fill in the App Store Accessibility Nutrition Labels honestly once the app supports the features.

### 8.8 Feedback & polish
- `sensoryFeedback` on check-off (packing, checklist), save-as-option and successful import; none on routine navigation.
- Times always shown in the event's local time zone, with the user's home time in secondary text when they differ.
- Units and date formats follow the device locale (miles in the U.S.).
- Performance budgets: trip list scrolls at 120 fps with 200 trips; trip detail opens in < 300 ms with 100 entries (lazy stacks, thumbnails for covers, map annotation clustering); finder results show the first page in < 2 s on a good network.

---

## 9. Capabilities / entitlements
- iCloud (CloudKit) with a custom container (e.g., `iCloud.<bundle-id>`)
- Background Modes: remote notifications (CloudKit pushes), background fetch / `BGAppRefreshTask` (optional event watchlist refresh)
- Push Notifications
- WeatherKit
- App Groups (widgets + share extension)
- Calendars (full access, for export/update and for reading the personal overlay, §6.23) — usage string explains both
- watchOS app target + WatchConnectivity; watchOS widget extension (complications/Smart Stack)
- OAuth redirect for Gmail (`ASWebAuthenticationSession` callback URL scheme); Keychain access group for tokens (§6.19)
- Location When In Use (optional, for "near me" on the map)
- Share Extension target
- Widget Extension target
- Face ID usage string (`NSFaceIDUsageDescription`) for revealing Travel IDs
- Camera (`NSCameraUsageDescription`) for capturing destinations and scanning notes
- Photo library: use `PhotosPicker` (no permission needed) for picking; request limited read access (`NSPhotoLibraryUsageDescription`) only to read a picked photo's location metadata
- App Intents / App Entities / Spotlight indexing (§6.18) — no special entitlement, but include in the build plan
- Controls (Control Center / Lock Screen) and Live Activities (`NSSupportsLiveActivities`) for the drive-day activity
- Privacy manifest (`PrivacyInfo.xcprivacy`) declaring required-reason APIs (e.g., UserDefaults, file timestamps) and data use — needed for TestFlight/App Store
- Data Protection: complete protection for the app's data files
- Outgoing network (macOS sandbox; needed for the optional Claude provider)

---

## 10. Build phases & acceptance criteria

Release mapping (§0): **v1.0 = Phases 0–3**, **v1.1 = Phase 4**, **v2.0 = Phase 5**. Stop at the end of each phase for review. Each phase ends with: all tests green, the accessibility checks in §8.7 passing on the new screens, and the Phase 0 sharing checklist re-run.

### Phase 0 — Sync spike (decide the stack)
- Re-check whether SwiftData supports CloudKit sharing in the current SDK.
- Prototype stack A (SwiftData + CKSyncEngine) and stack B (Core Data + NSPersistentCloudKitContainer) on the two-Apple-ID scenario in §4.
- Write `DECISIONS.md` (choice, reasons, known quirks) and the manual sharing regression checklist.
- **Done when:** one stack passes share → accept → offline edits on both sides → converge → stop sharing, three times in a row on real devices.

### Phase 1 — Local core
- Local Swift packages (§2), models (§3), repository layer (central `modifiedAt` bumping, reminder planning, widget snapshot), timeline builder with tests.
- Tab structure and navigation (§5.0, §8.2–8.3), trip list with three sorts, sections, search, filters, swipe/context actions with undo.
- Trip detail: header, Overview strip, Plan / Map / Bookings / Lists views (manual entry), time-zone-aware times, Today mode.
- Family tab: travelers (incl. kids' birth dates, nap windows), packing templates from the Reference Pack (§4a).
- **Who's doing what (§6.22):** assignees/responsible on all entries, avatar chips, split group, people filter, overlap/child-without-adult/no-driver checks, "This is me" (device-local until Phase 2 adds the participant mapping).
- Onboarding (§8.5).
- **Done when:** a trip can be created, fully filled in by hand, sorted correctly by all three sorts, and survives relaunch; the timeline merges legs, stays, stops and activities correctly across time zones (unit-tested); splitting a 10:00–12:00 slot into two groups shows both in the Everyone view and only the right one in each person's view; a child assigned without an adult shows a warning; Dynamic Type at the largest accessibility size doesn't truncate the list or the timeline.

### Phase 2 — Sync & sharing
- Production version of the Phase 0 stack: zone-per-trip + household + travel-ids zones (or the stack-B equivalents), record mapping with round-trip tests (stack A), attachment prefetch.
- Share trip / accept share / read-only participants / stop sharing / leave; share sheet footer explaining what participants can't see.
- `participantTravelerMap` with the "Which traveler are you?" prompt on accept (§6.22); per-device reminder filtering by assignee.
- Sync status in Settings.
- **Done when:** with two Apple IDs on two devices: owner shares a trip, participant accepts, both edit different fields of the same record offline, reconnect, and both see merged results. Deleting on one side removes on the other. Airplane-mode edits sync later.

### Phase 3 — Maps, reminders, widgets, family tools, Travel IDs → **ships as v1.0**
- MapKit drive time with an ETA cache, per-trip map, all-trips map.
- `ReminderScheduler` (§3, 64-notification limit) and all v1 reminder kinds (§6.2), including rescheduling after sync.
- Widgets: countdown, today's plan (incl. iOS 27 extra-large), interactive packing; drive-day Live Activity; "Up next" bottom accessory (§6.9, §8.2).
- WeatherKit section.
- **Kid stuff nearby** (§6.13) for airports, lodging, places and drive break points; nap/bedtime blocks; toddler packing template.
- **Food along the way** (§6.14) with meal windows, detour times, and option-vs-stop handling.
- **Travel IDs** (§3, §5.4, §6.11): `travel-ids` zone with encrypted fields, Face ID reveal/copy, app-switcher blur, Global Entry renewal engine and reminders (rules from the Reference Pack), booking checklist on flights.
- Wallet hand-off: "Open boarding pass" on travel day (§6.18).
- **Trip calendar view + personal calendar overlay (§6.23)** with conflict hints and the busy-day strip in the date picker.
- **Travel stats (§6.20):** per-trip Overview line, Year view with charts, stats widget; airports table in the Reference Pack.
- **Done when:** a drive leg shows computed time; turning on the calendar overlay shows a personal event during the trip as a muted block with a conflict hint, and that event never appears on a second participant's device or in any PDF/widget; travel stats for a trip with a SAN→JFK→LHR itinerary and an overnight return compute flight time correctly across time zones, and the year view's totals equal the sum of its trips (unit-tested); reminders fire at the right local time; with 120 future reminders, only the soonest ~50 are scheduled and the rest get scheduled as time passes; widgets update after an edit on another device; "Kid stuff nearby" at a hotel returns playgrounds/parks ranked by drive time; a 3-hour drive leaving at 10:30 shows lunch options around the 11:30–1:30 window with detour minutes; saving a restaurant as an option does **not** change the itinerary or drive time; "Make it a stop" does; saved options remain visible in airplane mode; a Global Entry with expiry 11 months out shows "Renewal window open" and schedules the correct remaining reminders; marking it `renewalSubmitted` cancels the nudges; encrypted fields show as encrypted in the CloudKit Console schema; sharing a trip with a second Apple ID exposes no ID numbers; the `travel-ids` zone shared with the spouse shows all IDs on their device after Face ID.

### Phase 4 — Capture, export, lounges, Siri → **ships as v1.1**
- `AIModelRouter` with the on-device tier (§7.2 Tier 1) and the Smart Import / booking-import uses of it.
- Share Extension + on-device booking import with review form (including KTN/FF# detection).
- **Smart Import (§6.12)**: capture sheet, Share Extension inputs, Vision OCR, photo location metadata, image input, candidate extraction, MapKit verification, grouping, dedupe, review screen; Apple Maps lists/guides import (§6.18).
- EventKit export/update/remove.
- **PDFs (§6.7):** full itinerary and the 2-page-max trip summary with the fitting rules, options sheet, print/share/save, and the Print trip summary intent.
- **Email booking search (§6.19):** Gmail OAuth (PKCE) connection, schema.org parsing then on-device extraction, dedupe/change/cancellation handling, Found bookings inbox, optional daily check, reconnect banner; Siri `ImportBookingIntent`.
- **Apple Watch app (§6.21):** Up next, Today, Trips, Packing, optional Codes; complications/Smart Stack; WatchConnectivity snapshot.
- Travel credits with expiry reminders; duplicate trip.
- **Lounges** (§6.15): LoungeAccess memberships, Chase lounge list and lounge rules from the Reference Pack, user-added lounges, per-flight badge with terminal check, party/guest math and entry window.
- **Siri/Spotlight/Shortcuts** (§6.18): App Entities, Spotlight semantic indexing, App Intents, "Capture trip idea" control.
- Reference Pack public-database updates (§4a).
- **Done when:** a forwarded airline confirmation PDF and a hotel email screenshot both import into a reviewable, correct form; calendar re-export doesn't duplicate events; Smart Import passes its fixture set (§6.12): a handwritten list of 5 places becomes 5 correct, MapKit-verified ideas; a GPS-tagged photo becomes the right destination; a GPS-less landscape screenshot with no identifiable place lands in "Brainstorm these" instead of inventing a destination; without Apple Intelligence, Smart Import still works for GPS photos, Maps shares and plain-text lists (OCR + MapKit only). (Lounges) a SAN departure for a Sapphire Reserve holder plus 3 family members shows the eligible lounges, the guest math (2 free, 1 extra), and the "physical card or Priority Pass digital card" reminder; a lounge in another terminal is flagged. (Siri) "When do we leave for <trip>?" answers from the indexed trip; "Add this to my <trip> trip" from a Maps place creates an option. (PDF) the summary tests in §6.7 pass. (Email) with a connected Gmail test account, "Find my bookings" proposes the upcoming flight and hotel from fixture emails under the right trip, ignores a promo email, shows a re-sent confirmation as one item, and marks a cancelled booking; after a token expiry the reconnect banner appears and nothing crashes. (Watch) Up next and complications update within a minute of an iPhone edit; checking a packing item on the Watch syncs to the spouse's iPhone; the Watch never shows Travel IDs.

### Phase 5 — Plan for me: brainstorm, events, comfort, Claude → **ships as v2.0**
- First task: confirm Private Cloud Compute works for this personal build (§7.2 eligibility) and report back.
- Tier 2 "Think deeper" on PCC with usage-limit fallback; MapKit grounding tools; streaming result UI (§8.4).
- Brainstorm UI with intent chips (§7.1a), Save as Idea, booking reminders, Refine, saved sessions.
- **Event trips (§6.16)**: Event/EventEdition/EventWatch models, `EventRecurrence` engine with tests, specific-event flow, event discovery, watchlist, ticket/deadline reminders, kid-policy check.
- **Comfort & inclusion check (§6.17)**: ComfortProfile/ComfortCheck/ComfortRating models, Reference Pack datasets (Equaldex snapshot, Rainbow Map, MEI, WPS Index) with attribution, gender-separated dress norms, Equaldex API client with caching, hard-stop filtering in brainstorm/event discovery, badge rows, privacy on shared trips, post-trip rating prompt.
- "Ask Claude app" hand-off (3b), then the optional Claude API provider (3a), only after Tiers 1–2 work.
- **Done when:** both example prompts in §7.1 return valid `@Generable` suggestions on-device with best months and booking guidance; "Think deeper" returns more/better suggestions on PCC; drive-time claims match `MKDirections`; saving creates an Idea trip with geocoded key stops; with no network, on-device brainstorm still works; with no Apple Intelligence, the brainstorm entry point is hidden and the rest of the app is unaffected. A Claude-app reply pasted back in creates Idea trips with its sources attached. "Plan me a trip to Burning Man in 2028" creates an event trip near RNO with **projected** dates Aug 27 – Sep 4, 2028 (labeled not yet announced, arrival/departure buffers applied), a monthly "check for ticket news" reminder, and a kid-policy check against the travelers. "A beach art festival like Burning Man in Europe in the next three years" returns a shortlist with parsed-intent chips, a similarity note per event, kid policy, comfort badges, and either sources (Claude tier) or a "verify" label (Apple tiers). It creates no trips until the user picks Start planning or Watch.

---

## 11. Out of scope (decided)
- Live flight status tracking (would require a paid third-party API). Wallet's enhanced boarding passes cover flight Live Activities for supported airlines (§6.18).
- Shared expense splitting / settle-up ledger.
- Public web sharing of trips (sharing is iCloud-account-to-account only).
- Paid lounge-data APIs and Priority Pass account linking (no official public API). Revisit if manual + Claude lookups prove too tedious.
- Restaurant ratings/reviews in-app (MapKit doesn't provide them). Use "Open in Maps".
- A forwarding email address (would need a server reading mail). Instead: Gmail connection, Siri, or the share sheet (§6.19).
- IMAP connections (iCloud Mail/Outlook with app-specific passwords) — candidate for v2; share-sheet import covers these mailboxes until then.
- Google OAuth app verification / publishing for the Gmail scope. Stay in Testing mode with test users and accept the 7-day reconnect.
- Expense tracking and budgets (not requested; revisit later).
