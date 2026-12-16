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

## Rehearsal (2026-12-15, not a gate run)

One old recording (10 min, today 13:17) seeded as `pending` into the installed queue, MeetingTranscriber quit first. Not counted: the item was seeded by hand, so the recording → mixdown → enqueue path is still unexercised before G1.
- 23:53:17 app reopened; 23:53:30 "MeetingTranscriber is closed" and the app opened it itself (no click).
- 23:55:20 submitted (next tick); 23:57:21 transcript back; 23:58:31 done, 0 attempts. Submit → MoM 3 min 11 s.
- `gate-check.py`: all checks ok (title/date/time match, `.md`/`.checks.txt`/`.txt`, 0 temp files). Its end → MoM value (630 min) is meaningless here: old recording.
- Not checked: whether the "Meeting notes saved" notification appeared on screen.
- Queue cleared afterwards (`handoff.json` = `[]`) so G1 is the first real meeting.

## Findings outside the gate checks (2026-12-16)

- **MeetingTranscriber shows "Permission Problem: Screen Recording / Accessibility denied" each time it is opened** (owner's Notification Center: 12:19 on 15 Dec, and at the rehearsal's launch). Its own meeting watching wants those permissions; V1 turns watching off, so the job still runs, but every launch by the queue adds this notification. Open: grant them, find their setting that silences it, or accept the noise.
- **Team Recorder's own "Meeting notes saved" notification is not confirmed.** The owner's screenshot shows only MeetingTranscriber's group; `log show` for TeamRecorderBar 23:53–00:00 returned no lines (NSLog not kept at that level), so neither seen nor disproved. `notifyOnSave` is unset, so the default (on) applies.
  - Update 2026-12-16 01:30: **delivered.** A live `log stream` (usernoted + TeamRecorderBar, filtered on the bundle id) caught backlog item 8: request added with no error at 01:29:53.618, then usernoted "Delivering … to [ .alert .lockScreen .notificationCenter ]" and "Presenting … as banner". So authorization and the code path work. Earlier probes were wrong, not the app: `log show` keeps no NSLog lines from this app, and `ncprefs.plist` lists neither app on this macOS (MeetingTranscriber, which visibly notifies, was missing too); the usernoted database is TCC-protected. Likely cause of "not seen": the owner looked at MeetingTranscriber's group only, or the banner came while away. Check: Notification Center should show a Team Recorder group with saves from 01:29 on.
- **Backlog run:** 15 recordings of 4, 14 and 15 Dec seeded as `pending` at 00:13 on 16 Dec (not gate runs). The queue must be cleared before G1 again.
  - Result 03:15: 15/15 `done`, 0 retries, MeetingTranscriber left open the whole run. About 948 min of audio in about 3 h 3 min (first done 00:15, last 03:15). Time between completions against length (14 gaps; the first item has none): 6–16 min recordings 3.8–6.7 min, 39–73 min recordings 8.8–14.3 min, 131 min 21.6, 161 min 24.6, 291 min 46.2; a straight-line fit gives about 8.6 min per hour of audio plus 3.3 min fixed. Completion gaps, not measured step times (the queue keeps no per-step timestamps).
  - **1 of 15 skipped its value check: the 291-min item.** `lastError` = "value check failed: unchecked draft kept"; it has no `.checks.txt` and a leftover `.md.raw`. Cause, read from the `.md.raw`: the check model wrote its marker lines as `## =====MOM=====` / `## =====CHANGES=====`, and `check-values.sh` matches `^=====MOM=====$` exactly, so it kept the unchecked draft (designed fallback; the notification says "values not checked"). The check's own output is complete in `.md.raw`. Fix candidate: accept an optional `## ` prefix on the markers in `check-values.sh`. The script is bundled in the app, so it needs a rebuild and reinstall (owner's go). Seen once, on the longest MoM; a long real meeting in G1–G5 could hit it.
  - Fixed 2026-12-16 (owner's go): `check-values.sh` now strips `#`/`*` around the two marker lines before matching. Tested on the real leftover `.md.raw` plus planted variants: `## ` → pass, plain → pass, `**…**` → pass, markers removed → still fails safe (exit 1, draft kept). Rebuilt, `handoff-stub-test.sh` 6/6 PASS, reinstalled with the not-recording guard; read back: app + watcher up, `makeMeetingNotes`=1, queue `[]`, `waiting`, bundled script has the fix. The 291-min item's checked version was applied from its `.md.raw` (1 change); unchecked draft kept outside the repo.
  - Queue backed up to the work folder, then cleared at 03:17 with the not-recording guard (status `waiting`): app quit, `handoff.json` = `[]`, app relaunched; read back: app up, `[]`, `waiting`. The queue reads the file only at launch, so clearing needs the quit/relaunch.
- **MoM template updated 2026-12-16 ~01:03, before G1** (owner's go): names and team terms the owner confirmed on the NotebookLM review page added to the People and Team terms lists (file outside the repo; previous copy in the work folder `notes/`). All of G1–G5 use this template. Backlog items done before 01:03 (the first 5) used the previous one.
