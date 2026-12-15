# Transcription PoC — runbook

Plan: `~/Documents/MeetingTranscriber PoC/plan/transcription-poc-plan.md` (outside the repo: meeting content) (v5). The terms table and glossary drafts live beside it in that `plan/` folder. Installed 2026-12-14: MeetingTranscriber 0.9.0, Developer ID notarized (Roman Passler, 6TT96JB58N), cask trusted alone (`brew trust --cask`, not the whole tap). Never launched yet.

## Order of work
1. Match M2 (a June KB note ↔ a two-track recording). M1 is a 4 Dec meeting (mono).
2. Build `terms.tsv` (work folder `plan/`) and `people.tsv` (work folder `reference/`), from the KB (route: `/kb:archivist` — index → hub → pages), leaving out the notes of M1 and M2. The owner confirms `people.tsv`.
3. Build `M1-key.tsv` / `M2-key.tsv` from each meeting's KB note; the owner spot-checks 5 items each.
4. Write `score_transcript.py` and pass its self-test (planted defects, see the plan).
5. Preset their app, launch, run T1; show the owner T1's raw output; then T2–T5.
6. Notes stage: a, a′, c.

## Files here (in the repo; no people names, no meeting content)
- `score_transcript.py` — scores a transcript or MoM against a key. Run: `python3 score_transcript.py <transcript.txt> <key.tsv> <work>/plan/terms.tsv <work>/reference/people.tsv [--all-people] [--show-people]`; `--self-test` checks it.
- `mt-guard.sh` — runs a command only while Team Recorder is not recording.
- `run-notes.sh` — one notes-only call built like their app's (template, diarization note, transcript; Sonnet, no tools).
- `error-profile.md` — the transcriber's typical errors, measured on T1–T4; goes into arm c.
- `notes-template-th.md` (arms a, a′) and arm c template (built outside the repo by `bash build-glossary-template.sh <terms.tsv> <people.tsv> <out.md>`; to be changed to read `terms.tsv` + `people.tsv` and write the result outside the repo, since it will contain names).
- `prepare-input.sh` — `bash prepare-input.sh "<two-track recording>.m4a" <out-dir>` → `two-track/<stem>_app.wav` + `_mic.wav` and `mono/<stem>.m4a`. Tested on a synthetic file (track 1 → `_app`, track 2 → `_mic`; mono input FAILs).

## Work folder (outside the repo, the recordings folder and the vault)
`~/Documents/MeetingTranscriber PoC/`
- `reference/people.tsv` — names. Never committed, never pasted into chat (counts only).
- `keys/` — per-meeting keys. `runs/T1` … `T5/` — inputs (copies) and outputs. `output/` — their app's output folder.
- `stage1/` — leftover from v4 (copy of recording #2); unused.

## Their app
- Preset before first launch (`defaults write app.meetingtranscriber …`): `transcriptionEngine` = WhisperKit, `whisperLanguage` = `th` (default is `de`), `protocolProvider` = None, local API on (`debugRPCEnabled`). Confirm each raw value in `S/AppSettings.swift` before writing it.
- Do not launch it during a meeting or while Team Recorder is recording (it probes the mic at launch).
  Run every launch and every job submit through `bash mt-guard.sh <command>`: it stops (exit 1) while Team Recorder is recording (`bash mt-guard.sh --self-test`: 3 checks; both planted defects FAIL). Why: 2026-12-15, T3 ran and the app was relaunched for T4 during a live meeting because the check was read but not used as a gate; the recording stayed healthy. A long job is not re-checked while it runs.
- Transcript-only run: `POST /v1/transcribe` with `path` (mono) — auto-skips speaker naming. Two-track: `POST /v1/jobs` with both WAV paths, then `POST /v1/jobs/<id>/naming/skip`. Token: read `~/Library/Application Support/MeetingTranscriber/.rpc-token` on every call.
- Output folder: `~/Documents/MeetingTranscriber PoC/output`. Never `~/Documents/Teams Recording` or a folder inside it.
- Notes stage: switch the provider to Claude CLI and set the default template before queueing (the template is fixed when a job is queued); notes-only from a transcript = menu → "Generate Meeting Notes from Transcript…", on a copy named without a leading `yyyyMMdd_HHmm` and with no `.md` of the same name beside it.

## Our side
`SKIP_MIXDOWN=1` (added 2026-12-14 to `~/Library/Application Support/Team Recorder/.env`) is no longer needed: remove it before the first run.

## Hand-off queue test (Phase 1)
`make menu-bar`, then `bash plan/poc-transcription/handoff-stub-test.sh` (~12 min). Swaps in the built app against a local stub server, checks 6 queue paths, restores the installed app. Refuses to start while recording. `--check <handoff.json> <notes-dir>` runs only the checks.

## Phase 1 gate check
After each gate meeting: `python3 plan/poc-transcription/gate-check.py` (reads the app queue and `~/Documents/Meeting Notes`, prints G1…Gn with no titles). Log results in `plan/phase1-gate-log.md`.

NotebookLM listen check of a MoM: `bash plan/poc-transcription/make-nlm-check.sh "<MoM.md>"...` writes `<stem>.nlm-check.txt` beside each MoM (Sonnet turns every (?) spot and every number, date and owner into numbered questions; ≤20). The owner uploads the audio to NotebookLM and pastes the prompt. Tested on the iPhone Duo MoM (original, before corrections): its 20 questions cover all 18 topics of the hand-written prompt.
Then save NotebookLM's reply as `<stem>.nlm-answers.txt` and run `bash plan/poc-transcription/make-nlm-apply.sh "<MoM.md>"...`: Sonnet rewrites the MoM in place (original kept in the work folder `notes/before-nlm/`) and writes `<stem>.nlm-open.txt` — changes, plus what is left for the owner (every name change, and anything NotebookLM itself was unsure of). Known-answer test on the iPhone Duo MoM: same open items as the hand correction (10 column, the uncertain name); run-to-run the change list varies in length.
Owner rulings (e.g. from an html-review page) go in `<stem>.owner-rulings.txt`; `bash plan/poc-transcription/make-owner-apply.sh "<MoM.md>"...` applies them (original kept in `notes/before-owner/`). First use 2026-12-16 on 4 MoMs, 26 rulings; checked by grep for the changed names and by reading the change lists.
