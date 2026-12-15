# Phase 1 gate log — auto hand-off (started 2026-12-15)

Gate (plan `phase1-handoff-plan.md`): 5 consecutive real meetings, each with the correct title and time and a MoM present, no clicks; plus one run with MeetingTranscriber closed, where the job waits and completes once the app is open again.

Setup: step-2 build installed in `/Applications` with "Make meeting notes" on; MeetingTranscriber on the V1 settings (`setup-mt-v1.sh`, read back 2026-12-15: large-v3, Thai, custom model off, provider none, watching off, API on). MoMs land in `~/Documents/Meeting Notes/`.

This repo is public: meetings are logged as G1…G5 with no titles or content. Titles are compared against the recording's file name on this Mac only.

Per meeting, checked from files and `handoff.json`, not from notifications:
- **Title/time:** the MoM heading title, date and time equal the recording's file name.
- **Files:** `<stem>.md`, `<stem>.checks.txt` and `<stem>.txt` present; no `.draft.md`, `.prompt.txt` or `.raw` left.
- **No clicks:** the queue item went to `done` without Retry or a manual step.
- **Guard:** MeetingTranscriber was not launched while a recording ran (launch time from `log show` vs. the recording's start and stop).
- **Time:** meeting end → MoM written.
- **Owner read:** V1 requires the owner to read each MoM before it goes on (Phase 2); noted here, not part of this gate.

| # | Date | Length | Title/time | Files | No clicks | Guard | End → MoM | Notes |
|---|------|--------|-----------|-------|-----------|-------|-----------|-------|
| G1 | | | | | | | | |
| G2 | | | | | | | | |
| G3 | | | | | | | | |
| G4 | | | | | | | | |
| G5 | | | | | | | | |
| Closed app | | | | | | | | |
