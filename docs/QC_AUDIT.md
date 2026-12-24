# QC pass and feature audit — Dec 24, 2026

## Would not build before

- Two files named `SettingsView.swift` in one target; the planner's is now `TripPlannerSettings.swift`.
- `Coordinate` was ambiguous in `BookingsView` and `TripEditorSheet`; `RootView` didn't import SwiftData.
- `TravelrTests` had ambiguous names and expectations from before the merge.

## Data

- **Ideas could vanish.** The idea store had no fixed location, so adding the App Group moved it. It now has one, and ideas saved in the App Group store are copied back once.
- Two devices each created their own household record, packing templates and reminders before first sync. They now share stable IDs, and existing duplicates are merged.
- Signing in to iCloud after making trips never uploaded them. Children that synced before their trip were dropped.
- Deleting a packing list left its items in iCloud; a trip deleted within the undo window came back if the app closed.
- Finishing setup blanked a home carried over from the old Travelr settings.
- File protection was never applied (percent-encoded path). It is now "until first unlock", not "while locked": the stricter class would crash background sync.

## Behavior

- iPhone: widgets, reminders, "Up next", new trips and Duplicate now open the trip. Reminders show while the app is open, and tapping one opens its trip.
- Reminder switches in Settings didn't stick. Catch-up and duplicate reminders are gone.
- Typing in connections, naps and packing templates closed the keyboard after each letter; airport fields wouldn't take a comma.
- Changing the home address or destination kept the old map pin.
- View-only shared trips could be edited in Bookings, Lists and Map.
- The Finder's place search ran on every keystroke and could hit MapKit's limit.
- Drive Live Activities never ended; widgets kept showing "in progress" from old data.
- Trip descriptions: "car-free" meant drive, "in March" was ignored, holiday weekends weren't understood.
- Portrait photos were read sideways when importing.
- Turning off Face ID for Travel IDs now needs Face ID. Removing a family member asks first and removes their documents.

## Added

- Trip ⋯ → Export: printable PDF, calendar file (.ics), text summary. (Documents and codes: the PDF includes confirmation codes, the text summary doesn't. Neither includes passport or Known Traveler numbers.)
- Ideas → +: import from photos, Files, or a pasted list, with duplicates skipped.
- "Booked so far" total on the trip header.
- Moving a trip's start keeps its length and offers to move its bookings.
- Search covers activities.
- Claude planning uses Claude Opus 5.6.

## Not added, and why

- Lounge finder, event watchlist: need a data source that stays correct.
- Booking import from email, Watch app, ideas shared with family: larger projects.

## Still to check on devices

- Sharing between two Apple IDs (`we-should-go/SHARING_CHECKLIST.md`).
- Privacy and support links in `AppLinks` are placeholders.
