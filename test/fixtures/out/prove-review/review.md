PR #93: Place search on create event
Verdict: SMALL FIXES
Findings:
1. [must] libs/models/src/events/epics.ts:42 the place id is dropped when the search returns a cached result. Keep it.
2. [nit] apps/mobile/src/screens/CreateEvent.tsx:88 unused import.
Files touched: libs/models/src/events/epics.ts, apps/mobile/src/screens/CreateEvent.tsx
Conflicts with base: none
Overlap with other open PRs: clean
Not checked: nothing was seen on a device
