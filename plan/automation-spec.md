# Meeting → MoM → KB automation — spec + plan (v3, 2026-12-14 — after the owner's grill session)

**Superseded 2026-12-17 for stages [4]–[6]:** the chain after the MoM is now the Work Log pipeline — `~/Documents/Claude/Projects/Work Log/plan.md`. MoMs go to `~/Documents/Work Log/<month>/<day>/meeting/` (not KB raw); the KB is written unattended by skill `work-log-ingest` under the owner's rules (meeting-only facts as `รอยืนยัน`, conflicts reported, not overwritten); Duet reads a private Claude page and the whole KB (owner decisions 2026-12-17), not an outbox. The sections below are kept as history.

Status (2026-12-16): the transcription PoC ran and closed as V1 with written limits (`DECISIONS.md` 2026-12-15). Phase 1 (recording → MoM, auto hand-off) is built — steps 0–2 done, step 3 gate on real meetings in progress (`phase1-handoff-plan.md`, `phase1-gate-log.md`). The later phases below (MoM → KB raw → scheduled ingest → Claude Duet) are not built.

## 1. Goal
A meeting ends and, with no clicks: the audio is saved, transcribed on the Mac, summarised as MoM in Thai, dropped into the Knowledge Base raw folder, and picked up by a scheduled ingest. Claude Duet adds the proactive layer on top.

## 1a. Owner decisions (2026-12-14)
1. **Every MoM goes to the KB raw folder first.** Raw is the archive; what is promoted into notes is the ingest's question, not the drop's.
2. **Data line:** Claude (Anthropic) is unavoidable and accepted; the gain is removing Google. Duet is the same vendor, so it sits inside this line.
3. **Consent and voice profiles:** the owner accepts the risk for personal use. Revisit before anyone else uses it (decision 5): other people's consent cannot be accepted on their behalf.
4. **Duet's job:** personal secretary for follow-up: track tasks and commitments from MoM, remind, draft follow-ups.
5. **Scope:** the owner's Mac first; a shareable product for other teams later.

## 1b. Grill log (2026-12-14) — the owner's answers
- **PoC test files:** first recording #2 with a listening key; later the same day redirected by the owner to old recordings that have notes in the KB raw folder, transcript tested first (the PoC plan in `~/Documents/MeetingTranscriber PoC/plan/` v5).
- **Reference for names and terms:** the KB. The calendar is not used (it mostly holds non-work entries).
- **PoC pass bar:** facts ≥ 9/10; terms ≥ 8/10; wrong corrections ≤ 1, and 0 on names, numbers, dates.
- **Ingest:** Mode B. Target: the ingest writes everything to the KB itself. During the pilot it writes every category from day one; the owner reads the summary after each run and adjusts the rules.
  - One commit per run in the vault and a short summary after each run (confirmed).
  - Unclear names/dates/numbers are written with an "unverified" mark (confirmed).
  - Needs an unattended mode in `kb-curator` (separate task, owner's go).
- **Restricted meetings:** treated like any other meeting end to end, including Duet. The owner changed the restricted rule on 2026-12-14: exception written in the vault's root `CLAUDE.md`, pointers in `Main/CLAUDE.md` and the global `CLAUDE.md`. The exception covers the MoM file only; Duet never gets the vault or a restricted note.
  - The outbox receives every MoM; the classification line no longer gates Duet. It stays in the MoM so the ingest knows what belongs in restricted notes (confirmed).
- **Follow-up channel:** Duet sends the brief and drafts to the owner in the Duet chat; nothing else is connected.
- **Duet account:** the owner's personal Claude account.

## 1c. Owner decisions (2026-12-16 grill) — rules the ingest follows

- **Restricted content:** readable and ingestable. A note may mix tiers when the restricted part sits in a `> [!restricted]` callout with `has_restricted: true` in frontmatter. Warn the owner before exporting KB content that contains it (pdf, html, shareable files) or sending it to a cloud other than Microsoft and Anthropic. Raw files (audio, transcripts, MoMs before ingest) are outside the warning, so the NotebookLM listen check needs none. Full text: vault `CLAUDE.md` → Restricted notes, `GOVERNANCE.md` → Restricted rules.
- **Conflicts with the KB:** grade first (clear decision → update; said in passing → dated status line, owner reviews). Latest value on top with date, source and status (`ใช้อยู่` / `รอยืนยัน` / `ยกเลิก`); old values kept below as history. Full text: `GOVERNANCE.md` → Conflicts between a source and the KB.
- **MoMs without decisions** (dailies, rehearsals) still go in, as dated status lines ("วันที่ xx สถานะงานยังดำเนินอยู่"), unless a newer update exists.
- **Skill demos** are reviews of other people's skills: specs go to one note per demo series; pass/fail and contributor changes go in a restricted callout.

## 2. What exists today (checked 2026-12-14)
| Piece | State | Evidence |
|---|---|---|
| Recording + naming | Works daily (Team Recorder 2.0.1) | 495 recordings May–Dec 2026 in `~/Documents/Teams Recording` incl. subfolders (313 two-track, 173 mono, 9 unreadable) |
| Transcription + MoM engine | MeetingTranscriber 0.9.0 installed, never launched; Thai templates in place | `plan/poc-transcription/README.md` |
| Thai quality | **Unknown** — PoC not run | — |
| KB drop zone | `Main/raw/meeting transcription/` → `raw/processed/meeting transcription/` | `kb-curator/SKILL.md:232-240` |
| KB ingest | `kb-curator`, attended: sweeps `raw/` at session start, asks before restricted writes and new notes | `kb-curator/SKILL.md:37-64, 94` |
| Scheduling | No local scheduled task exists | `list_scheduled_tasks` → 0 (cloud tasks not listed by that call) |
| Duet | Not set up | — |

## 3. Research: Claude Duet (sources at the end)
From Anthropic's Help Center (two articles read) and launch coverage. Help Center wins where they differ.
- Proactive agent, generally available 10–11 Dec 2026; Pro, Max, Ultra, Team; 153 countries, Thailand listed. Team plans: turns on 17 Dec 2026 unless an Owner keeps it off.
- Runs on its own computer in the cloud; scheduled "routines" run without the app open.
- **Local files:** cannot see the Mac's files, except files attached or folders added in the Mac app (Settings → This Mac; beta, off by default; Team needs an Owner to enable computer use). Adding a folder is read-only. Files it uses are processed on Anthropic's servers, and what it read stays in the conversation after the folder is removed.
- **Claude Code:** can be asked to start a Claude Code session or post to a project; asks before messaging a session unless "always allow"; a session on this computer may require limiting the chat to trusted devices.
- **Connectors named:** Gmail, Google Calendar, Google Drive, Slack (limited). Outlook / Microsoft 365, Teams, Jira: not mentioned in the articles read.
- **Usage:** same plan limits as the rest of Claude; background work counts toward the weekly limit.
- **Not stated in the pages read:** training use, retention period, handling of HR/sensitive data. Duet chats are not in the Compliance API yet.
- Mac app: Apple silicon, macOS 26.5+ (this Mac: arm64, 26.5.1).

**What this means for the design**
1. Duet cannot write into the KB and should not read it: the vault holds restricted notes that are "never published, exported, embedded or synced out". Duet gets a separate read-only **outbox** folder that holds MoM files only (all meetings, by the owner's rule exception of 2026-12-14).
2. Duet is not needed for the core chain (record → MoM → KB). A local scheduled task is simpler and keeps everything on the Mac. Duet's value is what the local chain lacks: reaching the owner (phone, morning brief) and acting through connectors (drafts, calendar).
3. The work calendar and chat are Microsoft. With no Outlook/Teams connector confirmed, Duet's reach into work systems is unverified.

## 4. Target pipeline
```
[1] Team Recorder        meeting ends → <title> - <time>.m4a            (exists)
[2] Hand-off             menu-bar app → MeetingTranscriber local API     (new, small)
[3] Transcribe + MoM     WhisperKit (Thai) → Claude CLI → .md + .txt     (their app; PoC decides settings)
[4] KB drop              MoM + transcript → Main/raw/meeting transcription/, with a header   (new, small)
[5] Scheduled ingest     local scheduled task → kb-curator → proposal → owner approves → KB  (new: task + one curator mode)
[6] Duet                 reads outbox of Internal MoM → morning brief, follow-up drafts      (pilot, last)
```

### Stage specs
**[2] Hand-off** (menu-bar app; Python main loop untouched)
- Trigger: recording saved and mixdown finished (same point as today's speech check).
- Skip when: file moved to `Empty/`, or "Teams Call (Short)".
- Call per PoC result: mono → `POST /v1/transcribe`; two-track → write `_app.wav`/`_mic.wav` + sidecar, `POST /v1/jobs`, then naming skip.
- Their app must be running with the API on; token re-read per call. If unreachable: keep the audio, queue the job, show it in the popover ("MoM pending"), retry on next launch. Never block or delay the next recording.

**[3] Transcribe + MoM**
- Template adds one machine-readable line at the top: `classification: internal | restricted` + reason. Restricted when the meeting discusses a named person's hiring, performance, pay, health, staffing or leave (the KB's own definition); unsure → restricted.
- Output folder: a staging folder outside both the recordings folder and the vault.

**[3a] Listen check (owner rule 2026-12-16)**
- Owner: "พวกชื่อผิด คำผิด ฉันพอตรวจให้ได้ แต่ถูกพูดใน meeting จริงไหม ฉันตรวจให้ไม่ได้ ถ้าอยากให้ตรวจ ใส่ notebookLM ให้ช่วยก่อน แล้วถ้าไม่ได้ให้ฉันตรวจต่อ".
- So: whether something was said → NotebookLM (has the audio) via `make-nlm-check.sh` questions; answers applied by `make-nlm-apply.sh`. Only what NotebookLM cannot settle goes to the owner, plus names and spellings, which the owner checks by reading.
- Today manual: the owner uploads each audio file and pastes prompt and answers. A cost per meeting; candidate for later automation.

**[3b] KB triage (owner direction 2026-12-16; sketch, non-binding until tested)**
- Owner: "ถ้าจะ automate ต้องวิเคราะห์ก่อน แล้วตัดสินใจว่าควรเอาเข้า KB ไหม". So not every MoM goes to [4].
- Per MoM, Claude reads the MoM, the KB `Main/index.md` and the matching hub, and writes one decision: `kb: yes | no`, reason, target hub/notes, classification.
- Likely `no`: test or accidental calls, calls with no decision, task or new fact, a meeting already in the KB (duplicate), content outside every KB domain. Unsure → `yes` with the reason, so nothing is dropped silently.
- `no` keeps the MoM in `~/Documents/Meeting Notes/` (still feeds Duet tasks); only `yes` reaches [4].
- First test: the 15 backlog recordings of 4, 14 and 15 Dec (queued 2026-12-16 00:13): triage each, owner reviews the decisions on one page, approved ones ingested with `kb-curator`. Measure: share the owner overturns, and why.
- Signal that speech level cannot triage: all 15 have speechRatio 0.27–0.71 (meta files), including the 291-min recording.

**[4] KB drop**
- For each finished job: write `Main/raw/meeting transcription/<YYYY-MM-DD> <title>.md` = header (title, start time, duration, source audio path, engine + model + template, classification, `ai_generated: true`) + MoM; transcript `.txt` beside it.
- Audio stays in `~/Documents/Teams Recording` (never copied into the vault).
- Every MoM is also copied to the Duet outbox (stage 6), restricted meetings included (rule exception, 2026-12-14). Transcripts and audio are not.
- Idempotent: a job already dropped is not dropped twice.

**[5] Scheduled ingest**
- Local scheduled task in the Claude desktop app, working folder = the KB project, e.g. weekdays 18:30 (needs the app open and the Mac awake).
- kb-curator rules that an unattended run must respect: restricted needs confirmation; a new note needs approval; an AI-written source is unverified on names, roll-ups and dates and must be checked against the transcript; never one note per meeting (integrate into existing notes).
- **Chosen: full auto from day one of the pilot.** The run writes every category itself: edits to existing notes, new notes, restricted notes. Still in force: never one note per meeting; names and scores never go into Internal notes; restricted reported as counts only.
- Each run: check names, dates and numbers against the transcript; unclear ones are written with an "unverified" mark; one commit in the vault; a short summary (notes touched, counts, unverified items); sources moved to `processed/`.
- The owner reads the summary and adjusts the rules; a bad run is reverted as a whole.
- Requires an unattended mode in `kb-curator`, which today asks before restricted writes and new notes.

**[6] Duet = follow-up secretary (pilot)**
- Mac app → add the outbox folder only (read-only).
- Input: each MoM's "งานที่ต้องทำ" table and decisions, all meetings.
- Job 1 (week 1): weekday morning brief = tasks the owner owes, tasks others owe the owner, what is due or overdue, + "MoM waiting for your KB approval: N".
- Job 2 (after week 1): draft follow-up messages for overdue tasks owned by others, delivered in the Duet chat; the owner sends them.
- Duet keeps the running task list itself (it cannot write to the Mac). A task is closed when the owner says so or a later MoM says so.
- Depends on MoM quality: task owner and deadline are exactly the fields an AI summary gets wrong most. The brief links each task to its MoM so the owner can check.
- Not Duet's job: triggering the ingest, reading the vault or a restricted note, reading audio or transcripts, sending anything to other people.
- Account: the owner's personal Claude account (shares usage limits with Claude Code and the MoM step).

## 5. Risks
| Risk | Why it matters | Handling |
|---|---|---|
| Thai transcript quality unproven | Everything downstream inherits its errors | Phase 0 gate; no automation built before it passes |
| A person's name misheard | A follow-up goes to the wrong person; names are what speech recognition gets wrong most | `people.tsv` built from the KB and confirmed by the owner, fed to the notes step; a name not in the list is kept as heard and marked (?); people recall measured in the PoC |
| Wrong MoM enters the KB automatically | The KB is the source other work trusts; no approval step by the owner's choice | Transcript check + "unverified" marks; one commit per run; summary after each run; header marks `ai_generated` |
| People data in Duet | By the owner's decision, MoM of restricted meetings goes to Duet; Anthropic's pages state no retention period, and what Duet read stays in its chats | Outbox holds MoM only (no transcript, audio, vault); revisit before sharing the product |
| Restricted content written into an Internal note | Full-auto ingest relies on the MoM's own classification line | Plant a fake 1:1 in the gate; summary reports restricted counts; whole-run revert |
| Classification done by the same model that wrote the MoM | Self-check, not independent | Second signal: the meeting title; owner spot-check in Phase 2. Calendar not used (owner's decision) |
| Usage limits | MoM per meeting + ingest + Duet share one allowance; about 74 recordings in November 2026; December files run up to 160 min | Measure tokens per meeting in the PoC; ingest once a day, not per meeting |
| Three moving parts must be running | Team Recorder, MeetingTranscriber, Claude desktop app | Queue + visible "pending" state; daily ingest tolerates a missed day |
| Their app is pre-1.0 | API or template behaviour may change on update | Pin the version during the pilot; re-run the gate after an update |
| Company policy on Duet | Internal MoM would be processed on Anthropic's servers by a new product; not in the Compliance API yet | Owner's decision before Phase 4 |

## 6. Phases and gates
Each phase ships something usable and stops at its gate.
| Phase | Delivers | Gate (what the owner sees) |
|---|---|---|
| 0. PoC | Thai MoM quality known (existing plan v4) | PoC pass bar. **Closed 2026-12-15 as V1 with written limits** (`DECISIONS.md`): the owner reads every MoM before the KB until V2 meets the bar |
| 1. Auto hand-off | Meeting ends → MoM file appears, no clicks | 5 consecutive real meetings: correct title and time, MoM present; one run with their app closed → job queued, recovered on launch |
| 2. KB drop + classification | MoM + transcript in the KB raw folder with header | Planted fake 1:1 → classified `restricted`; 10 real MoM spot-checked by the owner |
| 3. Scheduled ingest, full auto | Daily run writes to the KB and reports | 5 working days: a summary each day; a planted wrong name is written with the "unverified" mark; planted fake 1:1 lands only in a restricted note; one run reverted cleanly as a test |
| 4. Duet pilot | Morning brief + follow-up drafts in the Duet chat | 1 week; owner judges useful or not; outbox audit shows MoM files only |
| 5. Decide | Product for other teams? | Owner's call with the numbers from 1–4 |

Work split: Swift changes in the menu-bar app (`swift-expert`); the curator's proposal mode is a change to the `kb-curator` skill (separate task plan in the KB/skills area, owner's go); review page via `html-review`; lessons via `working-retro`.

## 7. Decisions still open
None from the grill session. Unverified facts are in §8.

## 7a. Product later (decision 5): keep cheap now, do not build now
- No machine-absolute paths: recordings folder, staging folder, drop target and outbox are settings.
- The drop target is "a folder", not "the KB": another team points it elsewhere.
- Before sharing: consent notice for participants, voice-profile default off, setup script (Homebrew, model, Claude CLI), and a decision on who supports it.

## 8. Not checked
- Whether Duet's Mac app accepts a folder inside `~/Documents` that is not source code, and how often it re-reads it.
- Whether a Duet routine can read an added Mac folder while running in the cloud with the Mac asleep.
- Outlook / Teams / Jira connectors in Duet.
- Token cost per meeting for MoM and for ingest.
- Whether the local scheduled task can run kb-curator without permission prompts stalling it.

## Sources
- https://support.claude.com/en/articles/17631495-get-started-with-claude-duet
- https://support.claude.com/en/articles/18942477-install-and-use-claude-duet-for-mac
- https://www.macrumors.com/2026/10/21/anthropic-claude-duet/
- https://the-decoder.com/anthropic-officially-launches-claude-duet-in-more-than-150-countries-without-a-waitlist/
- https://www.techradar.com/ai-platforms-assistants/anthropic-finally-ends-the-wait-list-for-its-proactive-claude-duet-ai-agent-but-some-users-arent-happy-it-comes-as-a-separate-app
