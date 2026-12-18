# Now — Team Recorder

## Current focus (2026-12-17) — v3.0 release tracker (branch `v3-transcription`)
v3.0 runs daily on the owner's Mac (installed 2026-12-17 14:22, build of 83ce906). This list is what stands between that and a release for the team; 16 items, counted by the agent from `v3.0-requirements.md`, the plan's "After v3.0 core" section and the 2026-12-17 work. Evidence for each done item: `plan/v3.0-gate-log.md`.

**Done (10)**
1. A-1 quality parity on the two keyed meetings (terms only; speaker labels not scored).
2. A-2 291-min recording transcribes (39 min, 2.9 GB peak).
3. A-3 recording under transcription load (real recording through the installed app).
4. A-4 queue test — 11/11 on the installed build (2026-12-17).
5. Two-track backup in `Tracks/` from real recordings (4 meetings, all decode).
6. Whole-app UX review implemented and seen on screen by the owner (popover, menu, 4 tabs; grouped popover rows).
7. Owner's look at the Transcription tab.
8. Notes step survives a sign-out: retryable script, reason shown (tested with a planted bad token; no real sign-out since).
9. Long-lived Claude token in Keychain, token-only call answers.
10. Chain no longer needs MeetingTranscriber (engine `builtin`; own model copies).

**In progress (2)**
11. A-5 five real meetings on the real path — 3 of 5 (2026-12-17 10:01, 10:33, 13:01); counts itself from normal meetings.
12. Version number — `3.0.0` + `TRPrerelease` beta set; final number at release.

**Not started (4)**
13. ~~Listen check of speaker labels~~ — **declined by the owner 2026-12-17:** "เอาเท่าที่ AI สามารถแยกแยะจากไฟล์เสียงได้"; generic labels (Speaker 1, 2 …) are acceptable. Release notes say labels are the diarizer's guess.
14. Release notes + README/user-docs pass for v3.0 — agent.
15. **Models on other Macs** — owner 2026-12-17 chose: the app asks once when Transcription is first turned on, then downloads the speech model (one variant, ~1.5 GB measured; the earlier ~3 GB was two variants) and the diarizer (~21 MB) with progress; try on one teammate's Mac first. If the company network blocks HuggingFace → models zip as a separate GitHub Release asset (owner agreed 2026-12-18; plan step 4). Not built; the transcriber runs with `download: false` today.
16. Push branch + tag/release/DMG — owner 2026-12-17: push the branch after the agent shows a scan of the added lines for team terms, names and meeting titles; release later.

Total 10 done + 2 in progress + 3 not started + 1 declined = 16. After v3.0: v3.1 speaker recognition (needs a who-spoke answer key first), v3.2 echo removal (measure first) — plans in `v3.0-transcription-plan.md`.
Owner may uninstall MeetingTranscriber (`brew uninstall --cask meeting-transcriber`, keep data until v3.0 ships; advice given 2026-12-17).

## Open outside the tracker
- Before any push (public repo): read the added lines for team terms, names and meeting titles by eye after a scan proven on one planted name (lesson 18). Unpushed now: 3 commits on `main`, the whole `v3-transcription` branch.
- Retro 2026-12-17 (lessons 27–29): all four environment changes done 2026-12-17 — calendar rule in one function, installer prints the clipboard token steps, CLAUDE.md detail moved to `project-context/recorder-internals.md`, this file archived. Shared items: AI Optimization P-188, P-191, P-192.
- Retro 2026-12-16 backlog (owner's go needed; lessons 16–18):
  - `handoff-stub-test.sh` refuses to run while `makeMeetingNotes` is set and its restore deletes it, so after a test meeting notes stay off unless someone sets it back: save and restore the prior value instead.
  - The restricted rule repeated in ~20 files: moved to AI Optimization P-194 (owner 2026-12-17: shared changes go there).
  - Check candidates: a pre-question hook listing commits this session did not make (lesson 16, AI Optimization P-179); a pre-push scan using the template names list, proven on a planted name (lesson 18).
- Queue tests: `bash plan/poc-transcription/handoff-builtin-test.sh` (built-in engine, ~16 min, refuses while the real queue has work) after `make menu-bar`.

History (Phase 1 hand-off, v2.0, v1.2.4, the 2026-12-16/17 state lines): `plan/archive/NOW-before-2026-12-17.md`.
