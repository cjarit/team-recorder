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
13. Listen check of speaker labels on 2–3 meetings — **owner** (e.g. 10:33 two-person call got four remote labels).
14. Release notes + README/user-docs pass for v3.0 — agent.
15. Diarizer model on other Macs: download on first use (~21 MB) or bundle — **owner decides**.
16. Push branch + tag/release/DMG — **owner** (20 commits on the branch, 3 on `main`, none pushed).

Total 10 + 2 + 4 = 16. After v3.0: v3.1 speaker recognition (needs a who-spoke answer key first), v3.2 echo removal (measure first) — plans in `v3.0-transcription-plan.md`.
Owner may uninstall MeetingTranscriber (`brew uninstall --cask meeting-transcriber`, keep data until v3.0 ships; advice given 2026-12-17).

## Previous focus (2026-12-15) — automation Phase 1 (auto hand-off), plan `plan/phase1-handoff-plan.md`: steps 0–2 done (queue 5eb8166, switch + popover 4fe04ff, installed in /Applications with Make meeting notes on); step 3 gate live — 5 real meetings + the closed-MeetingTranscriber case, logged in `plan/phase1-gate-log.md`, checked with `python3 plan/poc-transcription/gate-check.py`

- Direction: Team Recorder keeps recording; transcription and Thai meeting notes move from NotebookLM to MeetingTranscriber (their app as the engine, not a fork). Decisions: `plan/DECISIONS.md` → 2026-12-14.
- PoC plan: `~/Documents/MeetingTranscriber PoC/plan/transcription-poc-plan.md` (outside the repo: meeting content) (v5). Runbook: `plan/poc-transcription/README.md`. Status 2026-12-15: T1–T4 and the notes stage are done, and every MoM fails the pass bar. The facts missed by all MoMs are not in the transcripts, so the transcriber is the limit. T8a (Thai small model) finished 2026-12-15: 12 vs 16.5 min, 6/13 vs 5/13 terms, but 3 repetition loops (plan → T8a result); the PoC then closed as V1 (`DECISIONS.md` 2026-12-15). Results: plan → T1/T2–T3/T4/Notes stage result.
- Full chain after the PoC (MoM → KB raw → scheduled ingest → Claude Duet): `plan/automation-spec.md` (v3).
- Team Recorder itself is unchanged: v2.0.1 released 2026-10-27. The v2.0 section below is history.
- Open (2026-12-15 retro, `plan/LESSONS.md` → Transcription PoC):
  - Settled 2026-12-15: pass bar on the MoM as shares; guessed values count as wrong; keys reduced to what was said (NotebookLM listen check); V1 with written limits (`DECISIONS.md`).
  - V2 backlog: transcriber runs T5–T7 and T8b (Thai large model, needs conversion); a larger answer key from 2–3 more meetings.
- Queue regression test: `bash plan/poc-transcription/handoff-stub-test.sh` after `make menu-bar` (~12 min, not while recording; restores the installed app). Re-run after any change to the queue.
- Overnight 2026-12-16 (details in the gate log): backlog of 15 recordings done 15/15, 0 retries, the 291-min item skipped its value check (marker format; fixed, reinstalled and its check applied the same morning, gate log); queue cleared before G1 (read back `[]`, `waiting`). NotebookLM listen check: scripts `make-nlm-check.sh` / `make-nlm-apply.sh` / `make-owner-apply.sh` (README); 7 MoMs corrected, prompts ready for the other 10 (7 MoMs in all have a part-2 file; part-2 can re-ask terms the template already settles). KB triage of all 17 MoMs ruled by the owner 2026-12-16 (reply saved in the work folder as `kb-triage-2026-12-16-reply.txt`): all 17 go in (6 as dated status lines only), 8 conflicts remain; no KB writes yet. All meeting-content files are in the work folder `plan/`.
- Waiting on the owner (morning 2026-12-16):
  - Round-2 listen-check page answered and applied; KB triage page answered (rulings applied to the page JSON).
  - Settled 16 Dec in chat: K-7 = skill version difference; DEC-2 = use the MoM as is; Duet may read restricted content with a warning first (rule change drafted in the work folder `duet-rule-draft-2026-12-16.md`, not written to the vault or global CLAUDE.md yet).
  - iPhone Duo KB edits written 16 Dec after the owner's OK (KB commit 809faae, 4 notes + hub; no onboarding impact). Listen checks applied for all 10; the owner's round-3 page (67 spots, work folder `nlm-open-2026-12-16c-check`) applied 16 Dec: 38 settled, 29 kept as (?) (27 after the owner answered B-4 and A-12 the same day) because the owner was unsure (open list in each MoM's `> แก้` line); 7 names and 2 terms added to the template (backup `notes/mom-template-before-2026-12-16c.md`); 14 Dec confirms 548, so the KB stands. The 291-min recording failed to upload to NotebookLM whole; split losslessly into 3 parts it uploaded and was checked in one notebook (8 changes, 7 open; NotebookLM gave no timestamps on it). One daily status-line sample still to draft.
  - Listen-check material for the 10 MoMs copied into one folder: work folder `listen-check/` (how-to in `00 วิธีทำ.txt`; answers go in the files beside each question).
  - Grill 16 Dec (main session, answers in the work folder `rules-draft-2026-12-16b.md` and the chat): Permission Problem notification left as is; the 9 pre-v1.2.4 recordings not recovered; all 17 MoMs go in (6 as dated status lines); new restricted rule (callout, warn before export or non-Microsoft/Anthropic cloud) and conflict rule written to global CLAUDE.md, vault CLAUDE.md/GOVERNANCE and `automation-spec.md` §1c; KB guideline: max width 548 decided, margin 20 back to pending (KB 799af53). Done the same day: KB skills curator/steward/acquisitions/archivist aligned to the callout rule (Skills repo ad8267f..237a7a9, gate passed); all 17 MoMs in the KB (KB commits edc5c19, 79c7e24, 2f60a05, 337cbc5, 1eb51fa — new note `operations/ai-projects/dx-skill-audit.md` with one restricted callout; audit process merged into `skill-review-criteria`). Open from the ingest: Rollover has no workstream note (status sits in the Corp Bond overview); CW Curator version 3.1.0 in the MoM vs 2.1.4 installed; `gen-ai-tooling` says "the True team" where True may be a person; 10 `รอยืนยัน` items in the DX Skill Audit note.
  - Push: every commit since 2026-12-16 00:00 is unpushed (`git log origin/main..`); some plan/lesson lines name team terms and one product — public repo, owner to say keep, reword before push, or leave.
- **Current work (owner's go 2026-12-16, run to the end):** v3.0 transcription inside Team Recorder on branch `v3-transcription`. Requirements `plan/v3.0-requirements.md`, spec `plan/v3.0-spec.md`, grill log in `plan/v3.0-transcription-plan.md`, gates in `plan/v3.0-gate-log.md`. The Phase 1 chain stays live and is the comparison; G1–G5 moved to the v3.0 pre-release gate. **Held for the owner:** push of the branch, tag/release/DMG, deleting or rewriting a recording, removing MeetingTranscriber or its models, any new model or LocalVQE download, turning speaker recognition on. Everything else the agent decides (advisor before a new plan and when a test fails).
  - **State 2026-12-16 20:36:** v3.0 core built and installed on this Mac from the branch (backup of the 2.0.1 app in the work folder `backup/`). Gates A-1…A-4 pass (`plan/v3.0-gate-log.md`): parity on M1/M2, 291-min file, recording under transcription load, queue test 9/9, one old recording end to end through the command hook. This Mac now runs `transcriptionEngine=builtin` with the notes hook; MeetingTranscriber is installed but unused. Review round the same evening closed the real-path gaps (one real recording through the installed app: pause-while-recording, `Tracks/`, two-track labels, hook from Application Support; quit mid-job; old engine 6/6) — gate log → Review round. Open: A-5 five real meetings (speaker-label accuracy), the owner's look at the Transcription tab (not visually checked), version number/release notes/README, v3.1 and v3.2 (plans in `v3.0-transcription-plan.md`). Left for the owner: test recording `Teams Meeting - 20-52_16-12-2026.m4a` + its `Tracks/` copy in the recordings folder; the agent's host app may show as denied under Screen Recording (lesson 23). Nothing pushed.
- Retro 2026-12-17 backlog (lessons 27–29) — all four are in the plan (`v3.0-transcription-plan.md` → Project environment changes, owner 2026-12-17); shared items in AI Optimization P-188, P-191, P-192:
  - Calendar tracking rule in one function used by both `CalendarEventBridge` and the Calendars tab (lesson 29).
  - `install-notes-hook.sh` prints the clipboard form of the token command with the length check (lesson 27).
  - Project `CLAUDE.md` is 461 lines and loaded every turn; move the Swift/known-issues detail to `project-context/` with pointers — owner's go.
  - NOW.md keeps superseded "State" lines and old focus sections; archive everything below the v3.0 tracker to `plan/archive/` — owner's go.
- Retro 2026-12-16 backlog (proposals, owner's go needed; lessons 16–18 in `plan/LESSONS.md`):
  - `handoff-stub-test.sh` refuses to run while `makeMeetingNotes` is set and its restore deletes it, so after a test meeting notes stay off unless someone sets it back: save and restore the prior value instead.
  - The restricted rule is repeated in about 20 files (global CLAUDE.md, vault CLAUDE.md, Main/CLAUDE.md, GOVERNANCE, DP-003/005, 6 skills, vault command mirrors): make GOVERNANCE the one source and leave pointers.
  - Check candidates: a pre-question hook listing commits this session did not make (lesson 16, AI Optimization P-179); a pre-push scan using the template names list, proven on a planted name (lesson 18).
- iPhone Duo MoM check done 2026-12-16 (result in `phase1-handoff-plan.md` → Step 0 result); the owner ruled its 3 open spots on the round-1 review page (16 Dec).
- 9 recordings with no readable audio stream (checked 2026-12-16): all 9 report `moov atom not found` (writer never finalized), all dated 28 May–28 Sep 2026, i.e. before v1.2.4 (29 Sep) made files playable under a kill; none since. 4 carry `INCOMPLETE_`, 5 have normal names (in project folders). Recovery would need `untrunc --mk-frag` (not installed; lossy, see CLAUDE.md Known Issues) — owner decides whether those meetings are worth it.
  - **State 2026-12-17 14:15:** UX pass + notes-step reliability installed after the queue test passed 11/11; token stored and working; A-5 3 of 5. Owner's screenshots received and fixes installed the same afternoon (tracker above supersedes this line); a listen check of speaker labels before a team release. Superseded line below kept for history.
  - **State 2026-12-17 afternoon:** today's three meetings now have notes (rerun after sign-in). Notes-step reliability (4 items, owner's go) is built and committed; hook scripts installed in Application Support; **the app build with the UX pass + retryable script is not installed and not queue-tested — rerun `handoff-builtin-test.sh` (~12 min) and install only at a time the owner names.** Waits on the owner: store the long-lived token (commands printed by `bash plan/poc-transcription/install-notes-hook.sh`); screenshots of the changed UI.
  - **State 2026-12-17 12:40:** first real meetings went through the installed v3 build — gate log → "First real meetings (2026-12-17)". Recording, `Tracks/`, pause-while-recording and transcripts worked on two meetings (A-5: 2 of 5). **Two failures:** (1) no notes today — the notes script's `claude -p` login expired; waits on the owner (`claude` → `/login`), then rerun the script on the three transcripts; (2) the 09:45 meeting was dropped from the queue by the agent's own queue test and was transcribed by hand. Backlog from this: queue should retry or surface a failed after-transcript script; a test that swaps `handoff.json` must carry over every real item. **UX pass (accepted 2026-12-17, section in `v3.0-transcription-plan.md`) is in the working tree, built, not installed, not committed**; its queue test was interrupted by a real meeting and has no verdict — rerun it only at a time the owner names, then install and commit.

## Previous focus (2026-10-08) — v2.0 on `main`, v1.2.x maintenance on `release/1.x`

- Plan: `plan/v2.0-plan.md` (decisions D-1…D-9 answered). Spec for all agents: `plan/v2.0-spec.md`.
- Two release lines: `release/1.x` = macOS 14, bug fixes only (v1.2.4 is Latest on GitHub Releases); `main` = v2.0, macOS 15+.
- Phase 0 in progress: branch cut, planning docs + popover WIP committed, macOS 15 floor bump + build/test verification running, UI inventory (`plan/v2.0-ui-inventory.md`) being generated.
- Next: Phase 1 (self-signed signing identity + 3-cycle TCC persistence gate, incl. the never-seen-the-cert Mac test) before any on-device UI round.

## Previous focus — v1.2.4 (released 2026-09-29)

**v1.2.4 — Resilient to Bluetooth hangs; single-track output for NotebookLM.**
Two critical incidents identified and fixed:
- (2026-09-28 14:52) Stop hung indefinitely → Python killed binary after 30s → file had no moov, marked INCOMPLETE_, meeting name lost. Recovered with untrunc but audio was chopped (tracks misaligned).
- (2026-09-29 14:00) StartMic blocked for 59 minutes during BT HFP⇄A2DP switch → STARTED never arrived → meeting lost.

Root cause: AVAudioEngine calls (installTap/start/removeTap/stop) can block for hours during Bluetooth headset mode switching, which Teams triggers exactly at meeting join/leave.

Fixes (v1.2.4):
- All AVAudioEngine work on dedicated `micQ` serial queue; `start` emits STARTED without waiting.
- `stop` finalizes writer first (playable file), waits max 5s for mic teardown, exits code 3 on timeout (planned respawn).
- `movieFragmentInterval=10s`: killed recorder still leaves playable file up to last fragment.
- Silence-fill mic track from system-audio clock to prevent fragment stalls after ~220s with no mic.
- New `recorder --mixdown`: NotebookLM reads only first track, so pre-v1.2.4 recordings were missing user's voice in transcripts.
- Status fields survive respawns; Python immediately re-spawns on start timeout.

Tests: 136 passed, 3 skipped. Tests show files playable; natural BT collision not yet reproduced on demand (3 real meet-now runs no hang, one switch 6s after stop = healthy).

## Phase status (v1.2.4)

| Phase | Status | Description |
|---|---|---|
| 0 — Root cause analysis | ✅ Done | AVAudioEngine blocking on BT HFP⇄A2DP during meeting join/leave identified via incident post-mortems (2026-09-28/29) |
| 1 — Playable files under kill | ✅ Done | `movieFragmentInterval=10s`; finalizer-first stop order; no `cancelWriting()` |
| 2 — Mic async + timeout | ✅ Done | All AVAudioEngine on `micQ` serial queue; `start` non-blocking (STARTED immediate); `stop` waits max 5s then exits 3 |
| 3 — Silence fill | ✅ Done | Mic track filled from system-audio clock (kMicMaxLag=1s, chunk ≤10s) prevents fragment stalls after ~220s |
| 4 — Track merge | ✅ Done | `recorder --mixdown` post-recording (NotebookLM single-track read); original kept if validation fails |
| 5 — Python respawn path | ✅ Done | Start timeout (no ERROR token) → terminate + respawn immediately; status "error" + one notification per meeting |
| 6 — Docs + tests | ✅ Done | CLAUDE.md stdin/CLI/constants/Known Issues updated; 136 passed, 3 skipped |
| 7 — Release | ✅ Done | v1.2.4 published 2026-09-29 (GitHub Releases, Latest) |

## Open items (v1.2.4+)

- [x] Mic blocking forever on BT switch — fixed with async `micQ` + 5s timeout (exit 3)
- [x] Killed recorder leaves corrupt file — fixed with fragment intervals (playable)
- [x] NotebookLM missing user voice — fixed with `--mixdown` post-record
- [ ] Natural BT HFP⇄A2DP collision during recording still unobserved: 3 real Meet-now runs, including 1 switch 6s after stop (process stayed healthy). Confidence rests on the design, the 350s no-mic kill test, and the healthy-path tests.
- [ ] **v1.2.5 — PoC B: mic via ScreenCaptureKit `captureMicrophone` (macOS 15+, out-of-process in replayd), so a stuck BT switch can't cost the user's own voice.** Source is in `plan/poc-sck-mic/` (`main.swift`, `run.py`; sign with `recorder/entitlements.plist`, since `*.plist` is gitignored); it is untested.
  - Build with `swiftc -O main.swift -o recorder-poc`, then codesign with the entitlements. SPM needs tools-version ≥ 6.0 for `.macOS(.v15)`.
  - A run from Claude's Bash hit a Screen Recording TCC error that the production binary did not hit. Run it from the user's Terminal instead so the prompt can appear.
  - Test: stop the watcher, set system input = MacBook mic and Teams mic = BT headset, run `python3 run.py`, then join and leave Meet now, and check the `MIC_GAP`/`STAT` lines.
  - Decision needed: keep AVAudioEngine as the macOS 14 fallback? Does anyone on the team still run 14?
- [ ] Thai-language Teams **UI** (menu/section names in Thai) — window-title parsing strips only `" | Microsoft Teams"` / `"Meeting join | "`, which are likely localized too; unverified, would need a Thai-UI Teams client
- [x] Upgrade test: does replacing the installed `.app` re-trigger TCC prompts? Observed 2× on 2026-09-28/29: after `make menu-bar-install` the ad-hoc signature changes, `setupCompleted` reads 0 and the watcher does not start until Setup Guide is completed again. Document this in `docs/user/troubleshooting.md` for public upgrades.

## Blocking decisions made (v1.2.4)

- **AVAudioEngine work on dedicated `micQ`, never awaited unbounded.** Teardown can block for hours on BT mode switch. `start` emits STARTED immediately, mic startup async. `stop` waits max 5s then respawns (exit 3), not fatal.
- **Playable file first, cleanup second.** Writer finalized before mic/SCK teardown; file safe even if binary dies. On timeout, `movieFragmentInterval=10s` ensures up-to-the-last-fragment playability.
- **No `cancelWriting()` on timeout.** Confirmed it deletes the output file entirely — was a false fix attempt.
- **Mic track silence-filled from system-audio clock.** Without mic data, fragments stall after ~220s (AVAssetWriter implementation detail, unfixable from user side). Fill with silence (0 amplitude) on system clock to keep fragments flowing, max `kMicMaxLag=1.0s` lag.
- **Post-record mixdown, not retroactive.** NotebookLM reads first track only; pre-v1.2.4 recordings never re-mixed by user choice (evidence trail, not limitation). `recorder --mixdown` available on demand.
- **Start timeout (no ERROR stderr) triggers respawn.** Python immediately re-spawns, surfaces as "error" status + one notification. Not a crash; status fields (last_start, etc.) survive.
- Existing naming/pre-join decisions (v1.2.3) unchanged.
