# Phase 1 — Auto hand-off: meeting ends → MoM appears (plan, 2026-12-15)

Status: owner decisions in (MoM folder `~/Documents/Meeting Notes/`; Team Recorder may open MeetingTranscriber when nothing records). Step 0 started 2026-12-15. Parent: `automation-spec.md` §6 Phase 1. V1 limits: `DECISIONS.md` 2026-12-15.

## Goal and gate (from the spec)
A meeting ends; with no clicks, a Thai MoM file appears.
Gate: 5 consecutive real meetings, each with the correct title and time and a MoM present; plus one run with MeetingTranscriber closed, where the job waits and completes once the app is open again.

## Facts this plan rests on (their source HEAD 60c0b9e, their API doc, our app)
- With a notes provider set, a `POST /v1/transcribe` job also writes notes (`protocolPath` is absent only when notes are off). An import has **no meeting date or time** in the notes prompt ("Unknown").
- `POST /v1/jobs/notes/generate` takes a date from a `yyyyMMdd_HHmm` file-name prefix, but it has never been run here, and it needs the provider on, which would make every transcribe job write a second, undated MoM.
- The V1 numbers (0 wrong values in 4/4, terms and facts in `DECISIONS.md`) were all measured with `plan/poc-transcription/run-notes.sh`: the app's prompt rebuilt by hand and sent with `claude -p --model sonnet`, no tools, safe mode.
- Their API is up only while their app runs; its token file changes at every launch.
- Our hook: `StatusBarController.scheduleSpeechCheck` waits for `<recording>.meta.json` after mixdown (45 tries × 2 s), then moves the file to Empty/ or keeps it. **If mixdown takes longer than 90 s it gives up silently.** The Python main loop is not touched.

## Design (recommended)
1. **Their app transcribes only.** Notes provider stays None (as in every PoC run). One Claude call per meeting, no undated duplicate.
2. **Trigger (menu-bar app, Swift):** a kept recording of 180 s or more goes on a pending list on disk (`APP_SUPPORT_DIR/handoff.json`), so it survives a quit or crash. When the speech check times out without a meta file, the recording still goes on the list, marked "waiting for mixdown"; the list checks for the meta file again on each retry, and after 30 min it uses the file as it is.
3. **Guard:** nothing is sent while Team Recorder is recording (the `mt-guard.sh` rule). The list retries every few minutes and at app launch.
4. **Transcribe:** `POST /v1/transcribe` with the mono file, `maxWaitSeconds: 0`, then poll `GET /v1/jobs/<id>` until done; copy the transcript next to where the MoM will go.
5. **Notes:** the measured path, `run-notes.sh` generalised into `make-mom.sh <transcript> <title> <start time> <out.md>`. It fills `{MEETING_DATE}`/`{MEETING_TIME}` with the real start time from the recording's file name and puts the meeting title (Calendar or OCR, already in the file name) in the heading instruction. Template = arm c (base + error profile + terms + names), kept outside the repo. The Swift app runs the script; it does not talk to Claude itself.
6. **Their app's settings for V1** (one-time `setup-mt-v1.sh`, every value read back): WhisperKit `large-v3`, Thai, custom model off, notes provider None, API on, their meeting watching off.
7. **Their app not running:** the item waits; the popover shows "Meeting notes waiting: MeetingTranscriber is closed". Whether Team Recorder may open it by itself is decision 2 below.
8. **Off switch:** "Make meeting notes" in Settings → General, default off, so teammates' builds do nothing new.

## Steps, each with its check
0. **PoC by hand (scripts, no Swift):** `setup-mt-v1.sh`, then `handoff-poc.sh <recording.m4a>` runs steps 3–5 through `mt-guard.sh`.
   → Verify, on known answers first: run it on M1 and M2 (old recordings) and score the MoMs with `score_transcript.py` and the v2 keys. Bar: within the V1 range (0 wrong values; terms and facts not below the lowest c3 run). Then on one new real recording: the `.md` heading carries the meeting's date and time, and the file name matches the recording.
1. **Swift: pending list + guard + calls** (`HandoffQueue.swift`, called from `scheduleSpeechCheck` and at launch). Built by the `swift-expert` agent from this plan; the main session reviews the diff by tracing one recording through it.
   → Verify: with a stub server, a planted failing server leaves the item pending and a planted slow mixdown still reaches the list; then one real meeting.
2. **Toggle and status:** the Settings switch; popover lines for "notes waiting" and "notes failed".
   → Verify: toggle off leaves the pending list empty after a recording; toggle on fills it.
3. **Gate run:** 5 real meetings plus the closed-app case, logged in `plan/phase1-gate-log.md`.

## Risks and factors
- **Load during the next meeting:** transcription can overlap a following meeting. T3 and a model download did, with no damage to the recording (`LESSONS.md`, Transcription PoC #1). The guard stops new work from starting during a recording; a job already running continues.
- **Names to Anthropic:** the arm-c template sends the names list in every notes call (accepted: Claude is the notes engine). The template stays outside the repo.
- **Their app updates** can rename the API or settings keys; the setup script's read-back catches a renamed key.
- **Their app and the mic:** their meeting watching stays off; their app probes the mic at launch, so it is never launched during a recording.

## Not checked
- That the Claude CLI is found and signed in when the menu-bar app (a GUI process) runs the script; step 0 settles it, run from the app once.
- Meeting end to MoM time: T4 was 11.5 min for 94 min of audio, plus about 40 s per notes call; not measured end to end.

## Decisions for the owner (answered 2026-12-15: 1 → b, 2 → a)
1. **Where the MoM files land** (Phase 2 later moves them into the KB raw folder).
   - a. `~/Documents/Teams Recording/MoM/`, next to the recordings: easy to find. The runbook rule against their app writing inside `Teams Recording` was about their app's own output folder (its retention and clean-up). Here our script writes the files, so that rule does not apply, but the folder mixes notes into the recordings tree.
   - b. A separate `~/Documents/Meeting Notes/` (recommended): the recordings folder keeps only audio, and Phase 2 has one clean folder to read.
2. **May Team Recorder open MeetingTranscriber by itself** when notes are waiting and nothing is recording?
   - a. Yes (recommended): the gate's closed-app case passes without you, and the guard keeps it out of meetings.
   - b. No: it waits until you open the app; the popover reminds you.

## Step 0 result (2026-12-15)
- `setup-mt-v1.sh`: 7 settings + API/watching read back OK (a renamed key was not planted).
- `make-mom.sh` runs `claude` with an empty environment plus HOME, USER and PATH, like a GUI launch: it works with the owner's own login (answers "OK"). Before this, the session's environment leaked into the child call and wrote SDK log lines at the top of every MoM made in the PoC.
- Regression on known answers (keys v2, Sonnet grader, `notes/grading-mm.md` in the work folder): header title and date correct in 4/4; terms M1 7/8 and 6/8, M2 12/12 twice; facts M1 92 % twice, M2 67 % twice; **wrong values in 3 of 4** (M2 "ทำโฟลล์ละ 2 เดิน" written as "2 รอบ"; M1 a dev-start date reused as another task's deadline, and "early January" for the 18th). Checked in the files by the main session.
- So the c3 result "0 wrong values in 4/4" did not hold: across 8 c3-template MoMs, 3 have a wrong value. The V1 limit line in `DECISIONS.md` is corrected below it.
- End to end on a real recording (52 min, today 10:07): submitted 12:22:59, transcript 12:30:00, MoM 12:31:10 (8 min 11 s after submit). File `2026-12-15 1007 <title>.md` in `~/Documents/Meeting Notes/`, heading with the right title, date and time. Owner read 2026-12-16: "โอเคดีแล้ว" apart from misspellings.
- NotebookLM listen check of that MoM (18 numbered questions, each answered with a heard sentence; answers kept in the work folder): 0 wrong values confirmed (SDK version, due date, button count, idle minutes, meeting cadence all match). 9 items the MoM had hedged with (?) or (ฟังไม่ชัด) were resolved — 4 names, one meeting date, 2 terms, one product word, one acronym — so the hedges were in the right places. 1 unsupported addition ("possibly evenings"). 1 disagreement left to the owner: our transcript has "10 Column", NotebookLM says it was not said. NotebookLM itself is an ASR: on one name it wrote a common Thai word instead (left open). MoM corrected in place 2026-12-16, original kept in the work folder.
- Next (proposed, owner's go needed): a value-check pass after the MoM — one more Claude call that checks every number, date and name against the transcript and rewrites unsupported ones as heard + (ฟังไม่ชัด). Test: on the 3 MoMs with known wrong values, every wrong value fixed and no correct value changed; then 8 write+check runs.

## Value check (2026-12-15)
`check-values.sh`: a second Claude call that lists every value occurrence first (number, date, month, time, duration, money, count, name; 44–58 per MoM), checks each against the transcript and the names list, and rewrites unsupported ones as heard + (ฟังไม่ชัด) or removes them. `handoff-poc.sh` runs it after `make-mom.sh` and keeps the change list as `<stem>.checks.txt`.
- One-pass prompt (check the whole MoM at once): fixed 2 of 4 known wrong values. List-first prompt: fixed 4 of 4, and marked one plainly stated value "(ฟังไม่ชัด)".
- 8 write + check runs, same batch, keys v2 (`notes/grading-wc.md`): wrong values in **1 of 8** MoMs (before the check: 3 of 8) — a dev start date put in a task's due column; the checker kept it because the date itself is true. Facts M1 83/83/83/100 %, M2 67/75/58/67 % (M2's July fact is not in the transcript). Terms M1 7–8/8, M2 11–12/12. Over-caution rose to 1–6 values per MoM (fewer if digits plain but unit unclear are excluded).
- Reading: the check removes most wrong values at the cost of more "(ฟังไม่ชัด)" marks; it does not reach 0, so V1 still relies on the owner reading each MoM.

## Step 1 result (2026-12-15)
`HandoffQueue.swift` in the menu-bar app: a queue in `handoff.json` (App Support), one step per 2-minute tick, skipped while recording; off unless `makeMeetingNotes` is set. Built with `make menu-bar` (0 warnings), signed, not installed.
Stub-server test (test build swapped in while not recording, API pointed at a local stub, notes to a scratch folder; installed app, settings and queue file restored after):
- Submit that always fails (HTTP 500): attempts 1 → 2 → 3, then `failed`, stops retrying (19:32–19:36). The notification was not watched on screen.
- Item older than 30 min with no mixdown meta: moved to pending at launch, then submitted → transcribing → notes → `done` (19:38–19:43). MoM `.md` + `.checks.txt` written with the right title, date and time; draft, prompt and raw files removed; the change list had 2 rewrites.
- Fresh items, meta written after launch: speech 0.5 → pending and submitted on the next tick; speech 0.01 → dropped from the queue.
- Not tested: MeetingTranscriber closed (app launch by the queue), a real transcript job, the network-down path, a recording starting mid-notes. Step 3's gate run covers these.
- Kept as `plan/poc-transcription/handoff-stub-test.sh` (fixtures written at launch, 4 items, 6 checks; each check seen to FAIL on a planted defect). First run 19:48–19:57: 6/6 PASS, installed app restored.

## Step 2 result (2026-12-15)
- Settings → General → "Meeting notes": switch "Make meeting notes" (`makeMeetingNotes`, default off) with a footer saying what it does and what it needs.
- Popover: a "Meeting Notes" section, shown only when the switch is on and something is open: "Notes waiting for N meetings" with the first item's reason (e.g. "MeetingTranscriber is closed"), and "Notes failed: <title>" for 24 h with a **Retry** button (added beyond the plan: without it a failed item has no way forward). The popover refreshes when the queue saves.
- Checked by the owner on the test build with a seeded failed and waiting item: both places show as intended.
- Verify line "toggle off leaves the list empty after a recording; toggle on fills it": not run on a real recording. The off path is the first guard in `enqueue`; the on path is covered by the step 3 gate run.
- Queue regression (`handoff-stub-test.sh`) on the step-2 build: 6/6 PASS (20:07–20:15).
