# Lessons — Team Recorder

Post-release lessons captured here.

---

## v1.0.0 — 2026-05-27

### What worked well

- **zipapp + system Python** was the right call. No native extensions needed (psutil was never a real dependency), so the entire watcher bundle is 208 KB. No arch-specific wheels, no PyInstaller complexity.
- **Incremental EARS spec first** (Phase 3) meant Phase 4 implementation had zero ambiguous requirements. Every Swift and Python change had a matching FR/AC to verify against.
- **Keeping `TEAM_RECORDER_APP` over introducing a new env var** — the bridge reader already existed and already used that flag. Adding a second flag (`TEAM_RECORDER_LAUNCH_MODE`) would have created drift with no benefit.
- **Phased QA gates** caught real bugs: empty `RECORDING_DIR` bootstrap (P1), stale PID detection for `watcher.pyz` (P2), trailing whitespace in docs (P2). Each was caught before the commit gate.

### What was harder than expected

- **`BASE_DIR` inside a `.pyz`** — `os.path.dirname(os.path.abspath(__file__))` resolves to the `.pyz` archive path, not a directory. The fix (set `RECORDER_BIN` from WatcherManager) was clean, but this wasn't obvious from reading the code.
- **The `dist:` target warning was wrong for two phases** — it said the zip was "LOCAL MACHINE ONLY" throughout Phase 4 even after the absolute-path writes were removed, until Phase 6 cleanup. A single-source-of-truth for "is this zip portable" would have caught it earlier.
- **Sonoma device unavailability** — the smoke test deferred from Phase 2 remained deferred through all phases. For future releases, establish a Sonoma VM (UTM + macOS 14 IPSW) as part of the release infrastructure before starting the release cycle.

### Architecture notes for next release

- **Universal binary** (`lipo -create arm64 x86_64 -output recorder`) would eliminate the arch-specific release problem. Requires building on both arch machines or using a cross-compilation CI setup.
- **Notarization** — as the app gains more external users, the right-click bypass friction will increase. Apple Developer Program ($99/yr) + `xcrun notarytool` is the path. Gatekeeper policy tightens with each macOS version.
- **Auto-update** — no mechanism exists. Users must re-download from Releases. Sparkle framework is the standard macOS approach if this becomes a priority.

---

## v1.2.4 — 2026-09-29 (stop/start hang on Bluetooth switch)

Each item: principle / case / trigger / action / scope.

1. **A PoC gate must include the failure condition itself, not just the happy path.**
   - Case: fragmented writing (`movieFragmentInterval`) passed a kill -9 test with a healthy mic. In production the mic was dead, and AVAssetWriter stopped fragmenting after ~220s (seen in the atom list of `rec_14-00_29-09-2026.m4a`: 21 moof, then one 23 MB mdat).
   - Trigger: a fix is meant to protect against condition X, and the gate test doesn't create X.
   - Action: write the gate as "reproduce X, then check the output", and run it past any known thresholds (here: 6 min > 220s, verified by decoding the full length, not ffprobe's header).
   - Scope: any agent work.

2. **Validate a recovery or repair tool on a known answer before handing its output over.**
   - Case: untrunc's "(recovered)" 09-28 file passed ffprobe and decoded with 0 errors, but it had assigned packets between the 2 tracks by strict alternation, while the writer uses runs of about 8 packets. The result was chopped speech, which the user found through NotebookLM.
   - Trigger: a tool reconstructs structure (tracks, indexes, tables) and we only checked the structure is valid.
   - Action: run the tool on a healthy sample with the answer stripped, and compare against the truth (here: per-packet `stream_index`) before delivering.
   - Scope: any agent work.

3. **An AI critique of an artifact is a list of claims, and each one gets checked separately.**
   - Case: NotebookLM's audio report mixed a real defect (chopped audio from the recovery) with false positives: VAD (we have none), fillers, cross-talk. Checking each claim also surfaced that NotebookLM reads only track 1.
   - Trigger: a pasted AI review or QA list.
   - Action: for each item, name the measurement that settles it (volumedetect, silencedetect, packet runs) and classify it as real, false positive or open.
   - Scope: any agent work.

4. **When the root cause is a class, fix every call site of the class in the same round.**
   - Case: round 1 bounded the AVAudioEngine call on the **stop** path. The next day the same class (an AVAudioEngine call on the control thread during a BT HFP switch) blocked **start** for 59 min, and a meeting was lost.
   - Trigger: the root cause is worded as "X can block/fail", and X is called from more than one place.
   - Action: grep every call of X, and fix or bound them all (here: all of them onto `micQ`, and `start`/`stop` never wait unbounded).
   - Scope: any agent work.

5. **Derive the test setup from the incident log, not from intuition.**
   - Case: I told the user to set the BT headset as the system input. That pre-engages HFP, so no switch happened in 2 test runs. The incident log showed the real setup: system input = MacBook mic, with Teams picking the headset.
   - Trigger: asking the user to reproduce a field incident.
   - Action: read the device and route state from the incident's system log first, and copy that state into the test steps.
   - Scope: this project, and any hardware-dependent repro.

6. **Review a subagent's diff against the surrounding control flow, not only against its own tests.**
   - Case: the start-timeout rate-limit returned a killed process. On the next loop, the main loop's `proc.poll()` check would have counted that as a crash. The subagent's unit tests passed.
   - Trigger: a subagent changes code called from a loop or state machine.
   - Action: trace one iteration of the caller with the new return values before accepting.
   - Scope: any agent work.

**Strengths (keep doing):**
- Sampling the live stuck process (`sample <pid>`) plus the thread's silence in `log show` turned a hypothesis into proof.
- A 20-line experiment proved that `cancelWriting()` deletes the output file, before we relied on it.
- Asking the user one decisive question with a crafted test file (a 2-track NotebookLM test) settled a product question in 5 minutes.

---

## v2.0 planning — 2026-10-08

Each item: principle / case / trigger / action / scope.

1. **Measure a reported quality complaint against the artifacts you already have before choosing a fix.**
   - Case: "echo" feedback arrived with no file. Cross-correlating system vs mic track on the owner's own dual-track recordings (28–29 Sep) gave max 0.04 — no speaker bleed. That relocated the problem to the reporter's setup (speakers + MacBook mic) instead of a guessed audio-path change. Script: scratchpad `echo/xcorr.py`, to be moved to `scripts/` when Phase 6 runs.
   - Trigger: a user-reported audio/quality complaint, no sample attached.
   - Action: write a ≤40-line measurement on existing recordings first; report the negative result with numbers; only then rank fixes.
   - Scope: any agent work.

2. **When the pain is "we have to re-grant permissions after every install", read the installed artifact's identity before designing installer UX.**
   - Case: `codesign -dr - /Applications/TeamRecorderBar.app` → `designated => cdhash H"…"`, `Signature=adhoc`. The fix is a stable signing identity (D-1), not a smarter setup window. `security find-identity -v -p codesigning` → 0 identities confirmed nothing existed to reuse.
   - Trigger: a request worded as "easier install", "clean reinstall", or "permissions reset again".
   - Action: run `codesign -dr -` and `security find-identity` first; put the output in the plan's evidence table.
   - Scope: this project and any macOS app work.

3. **`git status` is part of orientation on a shared repo — another session may already have built part of the plan.**
   - Case: an uncommitted `PopoverView.swift` + 114-line `StatusBarController` diff from a parallel session was found only because the owner mentioned it; it changed Phase 3 from "build" to "fix two contrast issues on device".
   - Trigger: start of a planning session; working tree not clean.
   - Action: list modified/untracked files and read their purpose before writing phases.
   - Scope: any agent work.

**Strengths (keep doing):**
- One grill question per turn, each with a recommended answer and the tension stated: 7 decisions settled in 6 turns; the owner took 4 recommendations as-is and modified 2 (hybrid popover+window; PoC B inside v2.0). When one answer settles two questions (macOS floor + release line), accept it and move on — don't re-ask.
- Advisor passes before and after the plan each added concrete gate conditions (teammate-Mac cert test, stale TCC row, tools-version 6.0) that the first draft lacked.

## v2.0 Phase 1 — 2026-10-08 (stable signing identity)

1. **A gate that reads state from inside the app beats a screenshot.** Writing `permissions.json` at launch (non-prompting checks) made every cycle a one-command run with machine-readable evidence. Trigger: a test whose pass condition is "what System Settings shows for this app". Action: have the app write the state it sees. Scope: this project.
2. **Snapshot-at-launch has a timing hole.** Cycle 1's file showed Mic/Calendar undetermined because the user granted them after the relaunch that wrote it; cycle 2 settled it. Trigger: reading a launch-time snapshot right after an interactive grant. Action: relaunch (or read the next cycle) before calling it a failure. Scope: this project.
3. **The control run came free by using the current state.** The installed ad-hoc app already had grants, so "rebuild ad-hoc → lost" was the first run and cost no extra grant round; the cert build then needed exactly one. Trigger: a gate that needs a "fails as expected" control. Action: order runs so the existing state is the control. Scope: any agent work.

## v2.0 Phase 2 — 2026-10-08 (self-healing upgrade)

1. **Rule out the test harness before blaming the product (again).** The app's `pgrep -f watcher.pyz` fallback matched my own Bash command line, which contained that literal, so the app believed a watcher was running and never started one. Phase 1 cycles passed only because their command lines lacked the word. Trigger: a check that greps process argv, run from a shell whose command mentions the same string. Action: put verification in a script file and build the pattern from pieces (`'watcher.py''z'`); harden the product check to real executables. Scope: any agent work on this project.
2. **"Stop then start" needs "wait for exit" in between.** SIGTERM returned immediately, auto-start saw the dying process and skipped, and the dying watcher wrote `idle` over the cleared status. Trigger: a sequence that terminates a process and then checks whether something is running. Action: poll `kill(pid, 0)` with a bound before the next step. Scope: any agent work.

**Strength:** the one-command check script (`scripts/phase2-upgrade-check.sh`) turned a 6-step manual scenario into a PASS/FAIL line with every preserved value printed.
3. **`ls ~/.Trash` from a script is TCC-blocked and returns nothing — ask Finder.** The uninstall looked like it had not trashed the app until `osascript … Finder … items of trash` listed it. Trigger: verifying anything under `~/.Trash`, `~/Desktop`, `~/Documents` from a non-authorised process. Action: use Finder via osascript, or check for the TCC denial before concluding. Scope: this project / macOS work.

## v2.0 Phase 3 — 2026-10-08 (levels sidecar, speech check)

1. **A reader that fails closed can look exactly like silence — count what you received and what you decoded.** The SCK float reader rejected every buffer (`ArrayTooSmall`) and the meter showed −120 dBFS, indistinguishable from "nothing playing". Adding `sysBuffers`/`sysDecoded` to the sidecar turned it into a one-line diagnosis. Trigger: a level/health reading that sits at its floor while the source is known to be active. Action: emit received-vs-decoded counters next to the value before theorising. Scope: any agent work.
2. **An absolute loudness cutoff is a guess until measured on the real corpus.** −40 dBFS put two long quiet meetings (66 and 114 min) at 0.022 — within a hair of the truly empty files (0.000). Re-measuring at −45/−50 found the cutoff with the widest gap (−45: 0.0047 vs 0.1108). Trigger: a threshold chosen "by convention" for a classifier that moves or hides user files. Action: run it over the existing corpus with the same code path, report the gap between classes, and keep a hard guard (here `durationSec ≥ 180`) so the worst case is bounded. Scope: any agent work.
3. **Validate the production implementation against the calibration script on one known file.** Swift vs Python: 0.2653/0.2650 at −40 and 0.2977/0.2974 at −45. Without that, the calibration would have described a different function than the one shipping. Trigger: a threshold calibrated with a script but enforced by other code. Action: same input, both implementations, numbers side by side. Scope: any agent work.

## v2.0 Phase 5 — 2026-10-08 (SCK microphone gate)

1. **A harness number that is "too clean" is a harness bug until shown otherwise.** The first gate run reported max mic gap 0 s; the local run minutes earlier showed 0.011–0.017 s. The script's max() lacked `import sys`, so the fallback kept 0 forever and the PASS line was printed on a value that was never computed. Trigger: a metric that equals its initial value exactly, or a cleaner result than the dry run. Action: self-test every computed line of a gate script on a known input before the owner runs it (here: `python3 -c … 0 0.017` → 0.017). Scope: any agent work.
2. **The PoC's helper carried the same bug as production.** `pcmBuffer(from:)` in `plan/poc-sck-mic` used a one-buffer AudioBufferList — the ArrayTooSmall failure found in Phase 3. Porting it unreviewed would have silently dropped mic audio. Trigger: copying a helper from a PoC. Action: re-derive it against the API contract, not the PoC. Scope: this project.

**Strength:** the gate script samples the live sidecar, so the owner's two Meet-now runs produced machine-checked evidence without screenshots or log archaeology.

## v2.0 Phase 6 — 2026-10-08 (echo = clock skew, not bleed)

1. **When a reported artefact "grows", measure it as a function of time before naming a cause.** A single autocorrelation number hid it; per-window lags (146, 333, 663, 766, 983, 1153 ms) made the straight line obvious and pointed away from the speaker-bleed hypothesis. Trigger: a user says an effect gets worse during a session, or a measurement differs between the start and end of a file. Action: report the metric per window along the timeline, not one aggregate. Scope: any agent work.
2. **Cross-check a track against the wall clock, not only against the other track.** The two tracks disagreed by 23 s; only the watcher log's start/stop times (2051 s) said which one was right (the mic). Trigger: two sources disagree. Action: find a third, independent reference before choosing. Scope: any agent work.
3. **A design note that reads "X avoids drift" is a hypothesis.** The Thai comment "sample counting เลี่ยง host-clock drift" was the drift. Trigger: a comment justifying a non-obvious choice without a measurement next to it. Action: test the justification once with the instrument at hand before building on it. Scope: this project.

**Strength:** the controlled test (synthetic speech via `say` through the speakers, two tracks kept) gave a reproducible before/after in under five minutes per run.

## v2.0 Phase 7 — 2026-10-08 (release)

1. **Give a docs agent the ground-truth files and ask it to list what it could not verify.** The Sonnet docs pass returned 10 explicit uncertainties; two were real gaps (popover permission rows always shown, unbound ⌘Q) and got fixed before release. Trigger: delegating user-facing docs. Action: brief with sources, forbid guessing, require a "claims I was unsure about" list. Scope: any agent work.

**Candidates for the owner's global CLAUDE.md** (all occurred ≥ 2× in this project; see Phases 1–6):
- A harness number that equals its initial value, or is cleaner than the dry run, is a harness bug until shown otherwise.
- When a reported artefact "grows", report the metric per window along the timeline before naming a cause.
- Emit received-vs-decoded counters next to any level/health value that can fail closed.
- Cross-check against a third, independent reference (wall clock, log) when two sources disagree.
- Order gate runs so the existing state is the control run.

## Transcription PoC — 2026-12-14/15 (MeetingTranscriber, T1–T4, notes stage)

1. **A precondition you read is not a gate until the command stops on it.** The "is Team Recorder recording?" check was printed at the top of the T4 relaunch command and showed `"state": "recording"`, but nothing stopped on it; the app was relaunched (and downloaded a 1.5 GB model) during a live meeting, and T3 had already transcribed through the same meeting (10:07–10:22). The recording survived (full decode OK, no silence ≥ 20 s; `~/Documents/MeetingTranscriber PoC/plan/transcription-poc-plan.md` (outside the repo) T4 result). Trigger: a command that launches, submits or changes something has a safety check in it. Action: write the check as `<check> && exit 1` (or a guard script) in the same command, before the action; for a long job, re-check while it runs. Scope: any agent work. Check built 2026-12-15: `plan/poc-transcription/mt-guard.sh` (self-test 3/3; planted defects FAIL).
2. **An inventory count needs a recursive search and an evidence line.** "14 recordings, 0 two-track" came from a top-level listing; the real figure was 495 (313 two-track) once subfolders were counted, and the plan, spec and review page had to carry a correction. The global rule asking for a `searched: … → N; not read: …` line already existed and was not followed. Trigger: about to state "only N" / "none" / "N items". Action: search recursively and write the evidence line in the same message. Scope: any agent work.
3. **Before blaming a downstream stage, search its input for the missing answer.** Every MoM missed the same 3 M1 facts and 1 M2 fact; searching the transcripts (Thai and English forms) found 0 traces, so the loss was in transcription, not summarising — this redirected the next step to a Thai model (T8a). Trigger: an item is missed by every variant of a stage. Action: grep the stage's input for it before tuning the stage. Scope: any agent work. Strength: done before reporting this time.
4. **Measure the reference table's coverage of the key before running the arm that uses it.** The glossary held 7/13 (M1) and 9/16 (M2) key terms; arm c could only repair those, and its gain stayed inside the a/a′ run-to-run spread (1–2 facts). Trigger: an experiment arm adds a lookup table. Action: report "key items covered by the table" next to the arm's score. Scope: this project.
5. **A new output format re-runs the checker's planted test before its numbers are read.** The scorer counted speaker labels as unknown English words twice: `S10` (T1), then `R_S1`/`M_S1` (T3, two-track). Both were caught only because the unknown-token list looked wrong. Trigger: a run produces a format the checker has not seen (new labels, new prefixes). Action: add one planted line of the new format to the self-test and see it FAIL on the old code first. Scope: any agent work. Check candidate.
6. **Fetch sizes and costs before asking for a download, not from memory.** The large-v3 model was announced as ~3 GB (unverified); it is 1.5 GB. For T8a one Hugging Face tree-API call gave the exact 489 MB before downloading. Trigger: a permission ask names a size, price or duration. Action: get it from the source's metadata first. Scope: any agent work.

7. **"Zero errors in a handful of runs" is not a property until a second batch repeats it.** c3 gave 0 wrong values in 4/4 MoMs and was written into a decision as a V1 limit; the next 4 runs of the same template had wrong values in 3. Trigger: about to record "0 X" or "never X" from fewer than ~10 runs of a stochastic step. Action: run a second batch first, or record it as "0 in N runs, not repeated". Scope: any agent work.
8. **A child CLI inherits the parent agent's environment.** `claude -p` called from inside this session inherited its logging and routing variables and wrote SDK log lines into every PoC MoM; the product will run it from a GUI app with a bare environment. Trigger: a script calls an agent CLI that the product will later call from another process. Action: call it with `env -i HOME USER PATH` in tests, so the test runs what the product runs. Scope: any agent work.

9. **A checking prompt must enumerate before it judges.** "Check every value in this MoM" fixed 2 of 4 known wrong values; "first list every value occurrence with its line, then decide each" fixed 4 of 4, and across 8 fresh runs cut MoMs with a wrong value from 3/8 to 1/8. Trigger: an LLM pass that must cover every item of a kind in a long text. Action: make it output the full item list (with line numbers) before any verdict, and keep that list for review. Scope: any agent work.
10. **Fixture timestamps age while the run waits — write them at launch, relative to now.** The queue seed was written at 15:22 and used at 19:32 (the run waited for a live meeting to end); its `addedAt` was past the 30-minute mixdown timeout, so the item skipped straight to pending and the "meta arrives while waiting" path was not exercised. A second seed written at launch time covered it (`plan/phase1-handoff-plan.md` → Step 1 result). Trigger: a test fixture holds a timestamp and the code under test has a time-based rule. Action: generate the timestamp in the same command that starts the run, and name in the plan which path each fixture is meant to hit, then check it did. Scope: any agent work. Observed once.
11. **A progress loop must print unbuffered.** The queue watch loop was piped through `uniq`, which held every line until the loop ended, so "where is it now?" from the owner needed a separate read. Trigger: a background watch loop the owner may ask about. Action: print state lines straight to the output file (dedupe inside the loop). Scope: any agent work. Observed once.
12. **A second transcriber is a witness, not an authority — names and team terms go to the person who knows them.** NotebookLM's listen check fixed real wrong values (a date "17" that was never said, in 2 MoMs; a "4 token" count), but on names and team words it was wrong too: it changed a correct nickname spelling in 2 MoMs, wrote a common word as a person's name, and gave two candidates for team terms (UIS/UIG). The owner settled all 26 open spots on one review page in one pass, several from team knowledge no audio holds (UIS = UI Strategy; the three GLN product names). Trigger: an AI check (second ASR, a summary) wants to change a name, nickname or team term. Action: apply it only as an open item for the owner; let the AI settle only whether a value was said. Scope: any agent work. Observed once (`automation-spec.md` [3a]).

13. **A meeting that disagrees with a KB rule is not one kind of thing — grade it before proposing a write.** The KB triage listed 10 "conflicts" as equals; the owner split them: 4 were new decisions (update the rule, keep a dated "was X, changed on <date> in <meeting>" line), 2 were still open (write as reported, not ruled), and 1 was a misreading — the meeting's "no landscape" meant the closed posture, and that meeting only mentioned it in passing against a clearly confirmed KB rule. The owner asked to review conflicts first, sorted by level. Trigger: a draft says a meeting contradicts a KB note. Action: label each as confirmed decision / reported, not ruled / remark in passing, quote the meeting line, and show the owner before any KB write. Scope: any agent work. Observed once (`kb-triage-2026-12-16-reply.txt` in the work folder).
14. **On a review page, a comment can turn an "agree" around — read it before the button.** Six dailies were answered "agree" with "kb: no", and the comment said put them in as dated status. Trigger: Mode 2 of a review page. Action: map each answer from the comment first and list every reversal back to the owner. Scope: any agent work. Observed once.
15. **Speaker numbers belong to one transcript — never carry them across.** The owner answered "yes, I said all of it" to lines NotebookLM had put under its Speaker 1; the apply step moved those lines onto the MoM's Speaker 1, who in that MoM is the other person, the one reporting. The meeting lead, who checks Jira, is the MoM's Speaker 2. Caught by reading the diff against the backup, not the change list (one daily MoM, 16 Dec). In the same run one ruling (who creates the meeting invite) spread to a second, different line. Trigger: a ruling names a person for lines another tool numbered. Action: in the rulings file, quote the MoM's own line or its own label, never another tool's number, and diff every applied MoM against its backup before reporting. Scope: any agent work. Observed once.

Strengths (Phase 1 step 1): a local stub server that fails on a planted file name tested retry → failed without the real app; every app swap ran its "not recording" check as `|| exit 1` in the same command (lesson 1 applied); at a usage limit the 15-minute app swap was not started, so nothing was left half-changed.

**Strengths to keep:**
- Mirroring the app's exact prompt in `plan/poc-transcription/run-notes.sh` (template + diarization note + transcript, `claude -p --model sonnet`, no tools) ran 6 notes jobs in parallel in about a minute with no app restarts or UI clicks.
- Reading the app's source for settings keys before writing `defaults` (raw enum values, `defaultProtocolTemplate`, custom model folder) made every preset work on the first launch.
- The owner accepted the two-layer direction (tune the transcriber fully; Claude corrects knowing its limits) — recorded in `DECISIONS.md` 2026-12-15.
16. **Before asking the owner anything, read the shared state another session may have moved — not your own memory of what is pending.** Case 2026-12-16: a grill of 10 questions was built from the main session's morning list; a forked session had already put the same KB-triage questions to the owner, written part of the KB (KB commit 809faae) and logged it in NOW.md and 8 commits. The grill re-asked them; one answer ("ตามแนะนำ") accepted a stale recommendation that contradicted the owner's earlier ruling, and one question rested on a false premise ("no one decided margin 20"). Caught only when the commit list showed "KB triage ruled by the owner". Trigger: about to ask the owner a question, write a plan, or offer a recommendation while a linked session exists or `git log` has commits you did not make. Action: read NOW.md, `git log` since your last commit and the linked sessions' last reports first; drop questions already answered and quote the earlier answer instead; when an answer conflicts, show both. Scope: any agent work (check candidate: a pre-question hook that lists commits not made by this session).
17. **Parse model output by its marker words, not by its exact formatting.** Case 2026-12-16: 1 of 15 backlog MoMs skipped its value check because the checker model wrote `## =====MOM=====` where the script matched only `=====MOM=====` (`check-values.sh`, gate log → Backlog run). Fix normalises `#`/`*` around the markers first; proven on the real failing raw plus planted plain / `##` / `**` variants (pass) and a no-marker raw (still fails safe). Strength worth keeping: the fail-safe path (keep the unchecked draft, flag it, notify) meant no notes were lost. Trigger: a script greps a fixed line out of `claude -p` output. Action: strip Markdown decoration before matching, keep a fail-safe for a truly missing marker, test with the real failing output. Scope: any agent work.
18. **A leak scan reports zero only after it finds the leak you already know about.** Case 2026-12-16: a scan of 27 unpushed commits for names, meeting titles and team terms reported no person names, while the diff in front of it contained a known nickname and a meeting title (commit a0bef06). The name list came from the first 40 lines of the template and the title match was too strict. Reading the 28 Thai-bearing added lines by eye found both. The global rule "plant one defect per rule it claims" existed and was not applied. Trigger: about to report "nothing sensitive found" before a push or publish. Action: run the scan on one known leak first; if it misses, read the candidate lines directly (they are usually few). Scope: any agent work (check candidate: a pre-push script with the template names list).
19. **A test that posts real notifications or quits the user's app is announced before it runs.** Case 2026-12-16: the built-in queue test planted failing items; the app correctly posted "Transcript failed" notifications, and the owner, working on the same Mac, asked what had happened ("ยิง noti มา 2 รอบ เกิดอะไรขึ้น"). Trigger: a test drives the installed app, its notifications, or anything the owner sees while they are at the machine. Action: say in one line what they will see and for how long before starting; name the test items so a notification is recognisable as a test ("Fail Test"). Scope: any agent work.
20. **A stub is test code too: a failing "should pass" row points at the stub before the product.** Case 2026-12-16: 3 of 9 queue rows failed because the stub transcriber ended on `[ -n "$tracks" ] && echo …`, which exits 1 when the variable is empty; the app was right to count a failure. Read from `handoff.json` (`transcriber exit 1`, no stderr line) in one step. Kept as a strength: the accidental failure showed those rows can fail, and the other rows got one planted defect each. Trigger: a shell stub whose last command is a `&&` chain. Action: end stubs with an explicit `exit 0`; read the item's recorded error before touching product code. Scope: any agent work.
21. **A liveness check must read something that changes when the thing is alive.** Case 2026-12-16: the first "recording under load" check sampled `sysBuffers` and saw 50 every second — which is also what a frozen `levels.json` shows; duration and a clean decode prove nothing either, because the recorder fills gaps with silence. Caught by the advisor, redone reading distinct timestamps, the audio level, and the pause state of the other process. Trigger: a monitor reports the same value N times and that is read as "healthy". Action: sample a timestamp or counter that must advance, and one signal that the content is real (level, text). Scope: any agent work.
22. **Gates on fixtures and stubs do not cover the path the user's next real event takes — walk that path once before switching the default.** Case 2026-12-16: A-1…A-4 passed, the Mac was switched to the new engine, and the advisor listed what no test had touched: a recorder-written two-track file, the hook living in a branch-only path, quit mid-job, the fallback engine. One real recording through the installed app (manual start) closed four of them in 20 minutes and found nothing broken — but the hook path would have silently stopped notes on the next branch switch. Trigger: about to make new code the default on the user's machine. Action: list each hop of the real path, mark which test exercised it with real inputs, and run one real pass for the rest; keep anything the default depends on out of the working tree. Scope: any agent work.
23. **Never launch a permission-gated binary from inside an app bundle out of the agent's shell.** Case 2026-12-16: starting `TeamRecorderBar.app/Contents/Resources/recorder` from the shell produced "The user declined TCCs for application, window, display capture"; after that the project's own `recorder` build, which had recorded from the same shell an hour earlier, was denied too. macOS attributes the capture request to the launching app. Two test runs were lost and a clip played twice for nothing. Trigger: a test needs Screen Recording, microphone or calendar access. Action: drive the installed app itself (here: SIGUSR1/SIGUSR2 to the watcher), not its binaries. Scope: this project and any macOS TCC work.
24. **A UI change is not done until someone has looked at the window.** Case 2026-12-17: a fifth settings tab compiled and passed every queue test, and was reported with "not visually checked"; when the owner opened it, all tabs had collapsed behind a » overflow button (five toolbar tabs do not fit a fixed 520-pt window). The agent could not screenshot (screen capture denied to its shell), which made the check the owner's by default. Trigger: adding or removing a tab, toolbar item or fixed-width element. Action: count what the container already holds and its width before adding; get a screenshot (ask the owner for one when the agent cannot take it) before calling the UI built. Scope: any UI work.

25. **A test that swaps a live app's state file must give back everything the app wrote during the test, not the snapshot it took before.** Case 2026-12-17: the queue test backed up `handoff.json`, ran the test build, and restored the backup; a real meeting ended mid-test, was queued by the test app, and vanished at restore. It was found two hours later only because the notes folder was one file short (gate log → First real meetings). Trigger: a test replaces a file a running product also appends to. Action: at restore, merge the product's new real entries into the backup (`handoff-builtin-test.sh --merge`), and refuse to start while real work is queued. Scope: any agent work.
26. **A step that depends on someone's login will fail one day; it has to stay retryable and say why.** Case 2026-12-17: the notes script's `claude -p` login expired; two real meetings got transcripts, the queue marked them done, and the notification said only "The script after it failed." Kept as a strength: the transcript was saved before the script ran, so rerunning three notes took four minutes once the login was back. Trigger: a pipeline step calls a signed-in CLI or a network service. Action: keep the item in a retryable state, pass the tool's own reason to the user in plain words, and prove it with a planted bad credential (a working login makes the happy path pass for the wrong reason). Scope: any agent work.
27. **A command the owner runs must work from where their Terminal opens, and a secret they store must be checked by its shape, never by its value.** Case 2026-12-17: the agent gave `bash plan/poc-transcription/install-notes-hook.sh` — a project-relative path — and it failed in the owner's Terminal, which opens at `~`. The token was then stored twice with only its first 79 characters (copied from one wrapped Terminal line) and a third time with a leading space; each was caught by printing length, prefix and whitespace of the Keychain value, never the value, and the third was absorbed by stripping whitespace in `claude-call.sh` (commits d02872b, 951f393). Trigger: writing a command for the owner to run, or asking them to paste a secret. Action: use absolute paths or start with `cd "<project>"`; store secrets from the clipboard with a length check first (`pbpaste | tr -d '\n ' | wc -c`, then `-w "$(pbpaste | tr -d '\n ')"`); verify with a shape check and one call that uses only the stored value. Scope: any agent work (check candidate: the installer prints the clipboard form).
28. **Trace how the loss actually happened before proposing the prevention.** Case 2026-12-17: after the queue test lost a real meeting, the agent's first proposal was a busy guard plus a calendar look-ahead; the advisor pointed out that the test already backed up the queue — the item was lost because the app queued it into the test's file mid-test and the restore overwrote it. Neither proposed guard would have stopped that; a merge at restore does (`handoff-builtin-test.sh --merge`, planted fixtures pass). Kept as a strength: the busy guard that was also built refused the next run while the 13:01 meeting was transcribing, then the test started by itself when the queue went idle. Trigger: proposing a fix for data that went missing. Action: write the sequence of writes that lost it (who wrote what, when, over what), then check the fix breaks that sequence. Scope: any agent work.
29. **When the UI and the behaviour read the same stored setting, derive both from one function.** Case 2026-12-17: the Calendars tab showed every calendar off while the app read all of them — the saved list held one id matching no current calendar; `CalendarEventBridge` falls back to all, the tab's `isTracked` did not. Found only on the owner's screenshot. The fix copied the fallback rule into the tab, so there are still two copies (backlog). Trigger: a view computes "is X on" from a setting that another component also interprets. Action: put the interpretation in one function both call; test the edge states (absent, empty, stale, valid). Scope: any code work. Observed once.
- Strengths 2026-12-17 (keep doing): consulting the advisor before declaring done caught three real gaps in one pass (hook replaced under a running job, a refused token overriding a working login, P4 aimed at the wrong cause); the owner accepted the grouped popover unchanged — icons were taken from the existing right-click menu rather than chosen fresh.

