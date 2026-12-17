# Recorder, menu bar app and known issues — detail moved out of CLAUDE.md (2026-12-17)

> Moved verbatim from `CLAUDE.md` so that file stays short; CLAUDE.md keeps the rules that must fire every turn and points here. Read the section before touching the code it describes.

### Sidecar files (v2.0) — recorder → app, Python untouched

| File | Writer | Reader | Content |
|------|--------|--------|---------|
| `APP_SUPPORT_DIR/levels.json` | recorder, every 1 s while recording (`levelsQ`; accumulators on `writeQ`); deleted on stop | app popover meters + mic-silent alert | `{"ts","sysRms","micRms"` (dBFS, peak RMS of the last second, −120 = silence)`,"micAlive"` (mic buffer within 2 s)`,"micDevice","sysBuffers","sysDecoded"}` — app treats `ts` older than 3 s as "no data" |
| `<recording>.m4a.meta.json` | `recorder --mixdown`, after the in-place replace succeeds | app (`scheduleSpeechCheck`, polls 2 s × 45) | `{"speechRatio","durationSec","mixedAt"}` — `speechRatio` = share of 100 ms frames whose RMS > `kSpeechFrameRms` (−45 dBFS, calibrated) on the 0.8/0.8 mixed signal; identical algorithm in `scripts/speech_ratio.py` (verified 0.2653 vs 0.2650 on a known file) |

**Empty/ rule (app, `StatusBarController.speechMinRatio`):** a saved recording with `speechRatio` below the threshold **and** `durationSec ≥ 180` is moved to `<RECORDING_DIR>/Empty/` with its meta file and one notification. Files are never deleted. Short calls (< `MIN_DURATION`) keep the "Teams Call (Short)" rule and are never moved. Threshold calibration: `plan/phase3-speech-calibration.md`.

**Reading SCK audio samples:** SCK delivers mono float32 as several `AudioBuffer` chunks per sample buffer; `withFloatSamples()` must query `bufferListSizeNeededOut` first and iterate every buffer — a fixed 1–2 buffer list fails with `kCMSampleBufferError_ArrayTooSmall` (−12737), which read as "silence" for one test round on 2026-10-08.

### recorder binary CLI modes

```bash
recorder                      # long-lived stdin protocol (used by Python)
recorder --check              # prints OK + arch + macOS version, exits 0/1
recorder --list-devices       # UID<TAB>name [input/output], one per line
recorder --device <UID>       # override mic input device (system audio unaffected)
recorder --request-permission # trigger Screen Recording dialog (may open under Terminal)
recorder --diagnose-title      # DIAGNOSTICS: dump every Teams window + OCR line for 30s
recorder --meeting-title       # standalone/manual testing ONLY (make doctor, ad-hoc checks) —
                                # NEVER run this while another recorder process is recording,
                                # see stdin/stdout protocol section above. Production path is
                                # the "title" stdin command sent to the recording process itself.
recorder --mixdown <file>     # merge dual-track recording into single mono AAC track in place
                                # (NotebookLM reads only first track); original kept if validation fails;
                                # writes <file>.meta.json with speechRatio (see Sidecar files)
```

### Error tokens (stderr)

| Token | Meaning |
|-------|---------|
| `ERROR: already_recording` | `start` sent while already recording |
| `ERROR: disk_space_low` | < 200 MB free on output drive |
| `ERROR: screen_recording_permission_denied` | SCK permission not granted |
| `ERROR: no_teams_windows_found` | `--meeting-title`: Teams isn't running / no window ≥400×400 |
| `ERROR: no_live_meeting_detected` | `--meeting-title`: no window showed a live call timer, and no pre-join window either |
| `ERROR: teams_window_lookup_failed` | `--meeting-title`: `SCShareableContent` fetch failed for a reason other than permission |
| `ERROR: meeting_title_requires_macos_14` | `--meeting-title` called on macOS < 14 (ScreenCaptureKit single-shot API unavailable) |

---

### `menu-bar/` — status bar app (Phase 3)

**Architecture: wrap, don't rewrite.** The app launches and monitors the Python watcher; Python stays the brain. It reads `status.json` (the Phase 1A contract) — **never parses logs.**

Key files:
- `StatusBarController` — owns `NSStatusItem`; watches `status.json` via `DispatchSourceFileSystemObject` + 5s poll fallback. Atomic writes (Python's `os.replace`) trigger a `.rename` event — the handler re-attaches the source after a 0.2s settle delay. **Left-click = popover** (`PopoverView`, rebuilt from `status.json` + `levels.json`; 1 s timer for the meters while shown); **right-click = 3-item menu**: Settings…, Pause Auto-record / Resume Auto-record, Quit. The popover also shows Transcribing / Paused while recording / N waiting and rows Open Recordings Folder, Open Transcripts Folder, Pause Auto-record, Settings…, Quit. Also owns the mic-silent notification (`micSilentAlertSeconds` = 60) and the post-recording speech check that moves silent files to `Empty/`.
- `PopoverView` — SwiftUI; plain `PopoverSnapshot` data in, `PopoverActions` out (never reads WatcherManager/PermissionChecker itself). States: recording (+ stopping), waiting ("Ready"), paused, error, stale, launchFailed. Level bars "Others" / "My mic" render "no data" when `levels.json` is stale.
- `SettingsWindowController` — "Settings…" window (600 wide, resizable), four tabs (accepted UX review 2026-12-17, `plan/ux-review-2026-12-17-check.html`). **Overview**, ordered by daily use: one plain status line + Pause/Resume Auto-record, live levels while recording, last recording (remembered across restarts in UserDefaults), the transcript queue, permissions as one collapsed row when all granted (expands itself when not), and a **Details** disclosure (version, free space, auto-record process pid, raw state, recorder check, "Transcribe with" engine picker, Check for Updates, Recover Recorder…, Open Setup Guide…, Uninstall Team Recorder…). **General**: recordings folder, Launch at Login, `notifyOnSave`, Audio: Microphone picker → `AUDIO_INPUT_DEVICE_UID`, "Record my voice" → `RECORD_MIC`; Audio changes restart the watcher. **Transcription**: on/off, speech model, language, transcripts folder (`handoffNotesDir`), multi-track backup size, after-transcript script, Transcribe a File…. **Calendars**: tracked-calendar allowlist, Refresh events. Five toolbar tabs overflow at this width: a fifth section needs a sidebar. User-facing wording says **Auto-record**, never "watcher"/"watching". File rename/delete is deliberately not in the app — Finder.
- `WatcherManager` — resolves `watcher.pyz` via `Bundle.main.url(forResource:)` and uses `/usr/bin/python3` (system Python, ships with macOS). Sets `TEAM_RECORDER_APP=1`, `ENV_FILE` (App Support `.env`), and `RECORDER_BIN` (bundled `recorder` binary) in the subprocess environment. Falls back to the PID file to detect externally-launched watchers; also recognises `watcher.pyz` in pgrep fallback. `terminateStaleBundleWatcher()` (upgrade self-heal) and `uninstall()` (stop watcher, delete runtime files, reveal recordings folder, move the app to the Trash; keeps `.env` and recordings).
- `RecorderStatus` — `Codable` struct mirroring the exact schema from `write_status()`.
- `PermissionChecker` — static helpers using `CGPreflightScreenCaptureAccess()`, `AVCaptureDevice.authorizationStatus`, and `EKEventStore.authorizationStatus`. All request functions call back on the main thread. `calendarSkipped` persists the "organisation blocks calendar" choice (status `.skipped`); `writeSnapshot()` writes `permissions.json` on launch.
- `SetupWindowController` — singleton `NSWindowController`; shown on first launch (`setupCompleted` key absent from `UserDefaults`). Three steps: Screen Recording → Microphone → Calendar (skippable). Starts watcher on completion. When `upgradeStaleGrantLikely` is set, step 1 shows `staleGrantInstructions` (remove the old TeamRecorderBar row with −, add the app again).
- `AppDelegate` — gates `autoStartIfNeeded()` on `UserDefaults.setupCompleted`; shows setup window on first launch and on re-open if setup is incomplete. `healAfterVersionChange()` compares `CFBundleShortVersionString` with `lastRunVersion`: on a change it stops the old bundle's watcher and clears stale status/PID files; if setup was completed but Screen Recording is no longer granted (move from the ad-hoc 1.2.x builds) it sets `upgradeStaleGrantLikely`.

**Bundle resources (embedded by `make menu-bar`):** `watcher.pyz` (Python watcher + dotenv packaged via zipapp), `recorder` binary (signed with `SIGN_ID` + entitlements), `.env.example`. The whole app is signed with the stable "Team Recorder Signing" certificate (`make cert`; `make menu-bar` stops with `run: make cert` if it is missing), so the designated requirement is stable and TCC grants survive upgrades. No machine-absolute paths are baked in — the `.app` is portable. Build locally with `make menu-bar`; the `.app` bundle is **not** committed. `make dmg` / `make release` package it.

### `recorder/Sources/recorder/main.swift` — Swift source

~700 lines. Key sections:
- `RecorderEngine` class — manages AVAssetWriter, SCK stream, AVAudioEngine
- `start(path:)` — throws `RecorderError` on failure; never emits STARTED on error. Emits STARTED immediately; mic startup (which can block for minutes on BT HFP⇄A2DP switch) runs async on `micQ`
- `buildSCKStream()` — pure factory; fetches shareable content, configures stream, calls `startCapture`; no self-mutation; safe on any queue; used by both `startSCK()` and the restart path
- `startSCK()` — thin wrapper: calls `buildSCKStream()` then assigns `sckStream` + calls `registerSCKWakeObserver()` (normal start path only)
- `registerSCKWakeObserver()` — registers `NSWorkspace.didWakeNotification` on `.main`; defensively removes any existing observer first; must be called on the main queue
- `handleSCKStreamStop(_:)` — called on main from `didStopWithError` and wake observer; captures+clears old stream on main; background queue stops old stream + calls `buildSCKStream()`; main-queue second gate (`isRecording && sckRestartPending`) before installing new stream — discards stream if recording ended during restart window
- `sckRestartPending` — prevents concurrent restarts; reads/writes on main queue for the restart path; cleared in `stopSCK()`
- **`micQ` serial queue rule (v1.2.4):** all AVAudioEngine calls (installTap, start, removeTap, stop, config-change restart) run on dedicated `micQ`; these can block indefinitely during BT HFP⇄A2DP switch at meeting join/leave. Never call AVAudioEngine off `micQ`, and never wait on `micQ` without a timeout. `start` dispatches `startMic` async; the mic track is silence-filled from the system-audio clock (`fillMicSilence`) until real mic buffers arrive. The `stop` path finalizes the writer first (ensuring playable file), waits max 5s for mic teardown on `micQ`, then exits with code 3 if timeout occurs (planned respawn, not crash).
- **Threading note:** the restart path (`handleSCKStreamStop`) keeps all SCK state mutations on main. The normal start/stop path (`startSCK`, `stopSCK`) runs on the stdin protocol queue (background) — pre-existing behaviour, not introduced by Phase 2B. Mic async work runs only on `micQ`.
- `startCapture` error captured and rethrown after `sema.wait()`
- `emit(_:)` — uses `Darwin.write()` for unbuffered stdout (not `print()`)
- **The meeting NAME comes from `SCWindow.title`, never from OCR.** OCR is used only to read the call **timer** (digits — language-independent, reads reliably). Proven on real meetings 2026-09-01: for a meeting named `Test for Team Record ครับ`, the window title was exactly `'Test for Team Record ครับ | Microsoft Teams'`, while OCR of the same toolbar returned `'Test for Team Record Ašu'` and then `'Test for Team Record nu'` — Thai mangled, and mangled *differently* on consecutive samples. This team names meetings in Thai as a matter of course, so OCR could never have supplied the name. Do not "simplify" this back to reading the title out of the OCR text.
- `meetingNameFromWindowTitle(_:)` — strips Teams' window-title decoration: trailing `" | Microsoft Teams"`, leading `"Meeting join | "`. Returns nil for an empty remainder or a bare `"Microsoft Teams"`.
- `isPreJoinWindow(_:)` — true when the title starts with `"Meeting join | "`. **Teams' pre-join / green-room screen opens call-media UDP sockets before you press "Join now"**, so `UDP_MEET_THRESH` fires and recording starts while the user is still on that screen — no call toolbar, no timer, but the meeting name IS already in the window title. Confirmed via `--diagnose-title` on 2026-09-01; this was the actual cause of the v1.2.0–v1.2.2 "recordings still named Teams Meeting" reports, not the transition-timing theory those releases were built on.
- `captureMeetingTitleOnce()` — one ranked pass: (1) a non-pre-join Teams window whose toolbar OCR shows a live call timer → definitely the active call, take its window title; (2) otherwise a `"Meeting join | …"` window → take its window title. Windows are enumerated fresh each pass (New Teams can have Chat/Calendar/Meeting open at once) and captured via `SCContentFilter(desktopIndependentWindow:)` — never coordinate-based capture, proven unsafe (captures whatever window is on-screen at that rect, not the intended one). Only the top 14% (toolbar band) is captured, and only to find the timer.
- `captureMeetingTitle(attempts:)` — shared by the in-process `title` stdin command (`attempts: 1`) and the standalone `runMeetingTitle()` / `--meeting-title` CLI (`attempts: 4`, since nothing else is driving retries there). Touches `NSApplication.shared` once first (idempotent) — `SCScreenshotManager.captureImage` crashes with `CGS_REQUIRE_INIT` in a bare process otherwise; the continuous `SCStream` recording path doesn't need this. **Python drives the real retry loop** — see `TITLE_RETRY_EVERY` in `teams_recorder_v2.py`: while recording with no name yet, it re-sends `title` every ~15s for the whole meeting, so pre-join → in-call (and a minimized window later restored) resolves on its own. A long blocking retry inside Swift would only stall the stdin queue.
- `runDiagnoseTitle()` — `--diagnose-title`, diagnostics only. Samples every 2s for 30s and dumps each Teams window's title, size, size-filter verdict, parsed name, pre-join flag, and every OCR line with its `midY` and timer match. Use this before theorising about why a title wasn't found — it is what turned the pre-join discovery from guesswork into fact. Same rule as `--meeting-title`: never run it while a recording is in progress.

---

### Swift audio constants (`recorder/Sources/recorder/main.swift`)

```swift
kSampleRate                   = 16_000   // Hz — ASR-optimised (Whisper/NotebookLM sweet spot; was 48 000)
kBitrate                      = 32_000   // bps — ~14 MB/hr (32 kbps × 3600s ÷ 8; was 96 000 → ~43 MB/hr); bump to 48 000 if Thai ASR degrades
kChannels                     = 1        // mono — Teams audio is mono in practice
kFragmentSeconds              = 10       // m4a movieFragmentInterval; a killed recorder leaves a playable file up to the last fragment
kTeardownTimeoutSeconds       = 5        // max wait for AVAudioEngine teardown before exit 3 (planned respawn)
kExitTeardownHung             = 3        // exit code for planned respawn (matched to RESPAWN_EXIT_CODE in Python)
kMicMaxLag                    = 1.0      // seconds — backstop: when the mic track trails system audio by > 2× this, fill silence up to 1× behind (so a resuming mic never overlaps)
kAlignTolerance               = 0.1 s    // gap/overlap smaller than this is appended contiguously; larger → fill / trim
```

`kSampleRate` is used in three places: `aacOutputSettings()`, `targetMicFmt`, and `cfg.sampleRate` in `buildSCKStream()`. Changing it automatically adjusts both the mic resampling path and the SCK delivery rate — no other edits needed.

If Thai transcription accuracy degrades at 32 kbps: change `kBitrate` to `48_000` and rebuild. 48 kbps is the widely-cited transparent-for-speech threshold for AAC-LC mono.

`kFragmentSeconds` = 10 ensures that a killed recorder still leaves a playable file — every 10s, the writer emits a complete fragment. With no mic data, fragments can stall after ~220s; fixed by `kMicMaxLag` silence-filling from the system-audio clock.

Calendar matching is **not** a tunable constant — `find_matching_meeting()` matches a
recording to a calendar event by interval containment with a fixed ±5-minute slack.

**Title resolution order (v1.2.x):** Calendar (`find_matching_meeting()`) → Screen OCR
(`get_meeting_title_from_screen(proc)`, sends `"title\n"` via stdin to the already-recording
process — see stdin/stdout protocol above) → `"Teams Meeting"` placeholder. OCR only runs
when calendar returns no match, at recording-start only (a stop-time retry was tried and
removed, see `plan/DECISIONS.md`). This exists because calendar titles can be entirely
unavailable by org policy (Exchange sync blocked, calendar-publish locked to
free/busy-only) — see `plan/DECISIONS.md`, 2026-09-01.

`DISK_ABORT_MB = 200` **must stay in sync** with `kMinFreeBytes` in `main.swift`. If you change one, change both.

---

## Known Issues / Gotchas

| Issue | Cause | Fix |
|-------|-------|-----|
| Recording didn't start, or stop hung (pre-v1.2.4) | AVAudioEngine blocks (up to ~1 h) while a Bluetooth headset switches HFP⇄A2DP — Teams grabs/releases the headset mic at call join/leave, exactly when recording starts/stops. 2026-09-28: stop hung → file unplayable. 2026-09-29: `startMic` blocked 59 min → meeting not recorded. To reproduce: system input = MacBook mic, Teams mic = BT headset (setting the headset as system input pre-engages HFP, so no switch happens) | v1.2.4: all mic work on `micQ`; STARTED never waits for the mic; stop finalizes the file first, waits ≤5s for mic teardown, else exit 3 (planned respawn). Python respawns the recorder on a STARTED timeout. Remaining gap: while the engine is blocked, the user's own voice is not captured (others' voices are) — closed in v2.0 by the SCK mic path (see Microphone path) |
| Recording file marked INCOMPLETE_ (not playable, pre-v1.2.4) | Recorder crashed/hung before finalizing the file — no moov box written, no frames playable | v1.2.4+: file stays playable via fragment intervals. Pre-v1.2.4: recover with `untrunc --mk-frag …` (lossy, ~1 track may be skipped); preferred: upgrade to v1.2.4 |
| NotebookLM transcript missing user's own voice (pre-v1.2.4) | Dual-track recording (system audio + mic audio) but NotebookLM reads only the first track — user voice on second track never transcribed | v1.2.4+: `recorder --mixdown` merges tracks after each recording. Pre-v1.2.4 recordings were not re-mixed (user choice — apply mixdown manually if needed: `recorder --mixdown <file>` |
| `[WARN] teams_recorder กำลังทำงานอยู่` on fresh start | `pgrep -f` matches the current process via Python argv | Expected — self-PID is filtered, other PIDs are real conflicts |
| Recording named "Teams Meeting" | Terminal lacks Calendar permission | System Settings → Privacy & Security → Calendars → enable Terminal (or TeamRecorderBar) |
| Binary SIGKILL on macOS 26 | `swift build` produces linker-signed ad-hoc (rejected) | `make build-recorder` re-signs with the `Team Recorder Signing` certificate + entitlements |
| System audio silent after sleep/wake | SCK stream stops on display reconnect | Phase 2B: `handleSCKStreamStop` restarts stream in-place; requires real lid-close test to verify |
| Wrong arch binary | Binary built on different machine (arm64 vs x86_64) | `make build-recorder` on this machine, then commit |
| Mic silent but recording continues | Mic unavailable or permission denied | Non-fatal by design — system audio still captured; check mic permission |
| Quitting TeamRecorderBar stops the watcher | Watcher was auto-started by the app (managed process) | Expected — `stopManagedOnly()` only terminates processes the app itself started; `make run` watchers are unaffected |
| "Launch at Login" toggle fails | App is not in `/Applications/` | `make menu-bar-install` copies to `/Applications/` and then opens the app |
| Setup window appears again after reinstall | `UserDefaults.setupCompleted` is cleared when the app is deleted; or (v2.x) the build was not signed with "Team Recorder Signing", so macOS treats it as a new app | Expected after deleting the app — re-run setup to re-grant permissions, then it won't show again. If it appears on every upgrade: `make cert`, rebuild (a `SIGN_ID=-` build loses permissions each time) |
| Red recording icon persists after watcher crash | `status.json` can outlive the watcher process | Left-click the icon → Recover Recorder…; the app validates stale PID/status state |
| Screen Recording ticked after upgrading from 1.2.x, but nothing records (stale row) | 1.2.x builds were ad-hoc signed; macOS keeps the old TeamRecorderBar row listed and ticked but it no longer matches the cert-signed 2.0 app | **One-time:** System Settings → Privacy & Security → Screen Recording → select the old TeamRecorderBar row → − → + → add `/Applications/TeamRecorderBar.app` → Relaunch App. The Setup Guide shows this automatically (`upgradeStaleGrantLikely`). Later upgrades keep the grant |
| A recording is missing from the recordings folder; it is in `Empty/` | v2.0 speech check: `--mixdown` wrote `speechRatio` below 0.05 (−45 dBFS frames) and `durationSec ≥ 180`, so the app moved the file (and its `.meta.json`) to `<RECORDING_DIR>/Empty/` and notified | Drag the file back out in Finder — nothing is ever deleted. Only silent files of 3 min or more are moved; "Teams Call (Short)" files never are. If real meetings land there, the threshold needs recalibration (`plan/phase3-speech-calibration.md`, `StatusBarController.speechMinRatio`) |
| Popover shows "My mic" with "off" | "Record my voice" is off: `RECORD_MIC=0` in the App Support `.env` (General tab switch) | Settings… → General → turn on Record my voice (locked while recording; changing it restarts the watcher). "not captured" is a different state: mic buffers stopped for real — check Microphone permission and the chosen device |
| ⚠ menu icon on first launch from public `.app` | `watcher.pyz` or `recorder` missing from bundle — corrupted download | Re-download from GitHub Releases |
| `watcher.pyz not found` at launch | App bundle missing `watcher.pyz` — build artifact not embedded | `make menu-bar` to rebuild the bundle |
| `ModuleNotFoundError: No module named 'dotenv'` via `make run` | python-dotenv not installed in the active Python | `make setup` then retry |
| Recording named "Teams Meeting" when using TeamRecorderBar | Calendar not granted to TeamRecorderBar, or bridge file stale | System Settings → Privacy & Security → Calendars → enable TeamRecorderBar; then Settings… → Overview (or Status) should show Calendar as Granted; Calendars tab → Refresh events rewrites the bridge file |
| Recording still named "Teams Meeting" even with no calendar issue (v1.2.0+) | No Teams window showed a live call timer AND no pre-join window was found — Teams not running, the meeting window minimized (`onScreenWindowsOnly: true` excludes minimized windows), or Screen Recording not granted to `recorder` | Run `recorder/recorder --diagnose-title` while in the meeting (watcher stopped) — it prints every Teams window, its size, the parsed name, and every OCR line, which tells you immediately which stage failed. Check `session.log` for `Screen OCR ไม่พบชื่อ meeting`; confirm Screen Recording via `make doctor` |
| Screen OCR returns the wrong window's title (e.g. "Calendar" instead of the meeting name) | New Teams UI update moved/removed the call timer from the toolbar, breaking the confidence gate in `captureMeetingTitle()` | Same fix pattern as the 2026-07-03 UDP-port change: check what the toolbar looks like now, adjust the timer regex or window-selection heuristic in `recorder/main.swift`, rebuild |
| System audio silent or briefly gapped, recording still completes | A second `recorder --meeting-title` process ran concurrently with the recording process — different ScreenCaptureKit client, interrupts the first one's SCStream | **Confirmed production bug, fixed in v1.2.2 — do not reintroduce.** Screen-title capture during an active recording MUST go through the `title` stdin command sent to the already-recording process (see stdin/stdout protocol section). Never spawn a second `recorder --meeting-title` process while one is already recording. |

---

