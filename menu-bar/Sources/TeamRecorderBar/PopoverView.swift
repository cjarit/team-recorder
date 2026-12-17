import SwiftUI

/// Everything the popover shows, built by StatusBarController from status.json + live checks.
/// Plain data only — the view never reads WatcherManager or PermissionChecker itself.
struct PopoverSnapshot {
    enum Phase { case recording, stopping, waiting, paused, error, stale, launchFailed }

    var phase: Phase
    var meetingName: String?
    var startedAt: Date?
    var errorText: String?
    var watcherConfigured: Bool
    var lastRecordingName: String?
    var lastSavedTime: String?
    var lastFallbackReason: String?
    var canOpenLastRecording: Bool
    var screenRecording: PermissionStatus
    var microphone: PermissionStatus
    var calendar: PermissionStatus
    var levels: RecorderLevels?
    var notes: HandoffQueue.Summary?
}

enum PermissionPane: String {
    case screenRecording = "Privacy_ScreenCapture"
    case microphone      = "Privacy_Microphone"
    case calendar        = "Privacy_Calendars"
}

struct PopoverActions {
    var startRecording: () -> Void
    var stopRecording: () -> Void
    var toggleWatcher: () -> Void
    var recover: () -> Void
    var showLaunchError: () -> Void
    var openLastRecording: () -> Void
    var openFolder: () -> Void
    var openTranscripts: () -> Void
    var openPermission: (PermissionPane) -> Void
    var openWindow: () -> Void
    var retryNotes: (String) -> Void
    var quit: () -> Void
}

struct PopoverView: View {
    let snapshot: PopoverSnapshot
    let actions: PopoverActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusCard
            Divider().padding(.vertical, 4)
            sectionLabel("Last Recording")
            lastRecordingRow
            Divider().padding(.vertical, 4)
            if let notes = snapshot.notes {
                sectionLabel(HandoffQueue.builtinEngine ? "Transcripts" : "Meeting Notes")
                notesRows(notes)
                Divider().padding(.vertical, 4)
            }
            if permissionsNeedAttention {
                sectionLabel("Permissions")
                permissionRow("Screen Recording", snapshot.screenRecording, .screenRecording)
                permissionRow("Microphone", snapshot.microphone, .microphone)
                permissionRow("Calendar", snapshot.calendar, .calendar)
                Divider().padding(.vertical, 4)
            }
            MenuRow(action: actions.openFolder) { menuLabel("Open Recordings Folder", "folder") }
            if HandoffQueue.enabled {
                MenuRow(action: actions.openTranscripts) { menuLabel("Open Transcripts Folder", "doc.text") }
            }
            Divider().padding(.vertical, 4)
            if snapshot.phase == .waiting {
                MenuRow(action: actions.toggleWatcher) { menuLabel("Pause Auto-record", "eye.slash") }
            }
            MenuRow(action: actions.openWindow) { menuLabel("Settings…", "macwindow") }
            Divider().padding(.vertical, 4)
            MenuRow(action: actions.quit) { menuLabel("Quit Team Recorder", "xmark.square") }
        }
        .padding(6)
        .frame(width: 300)
        .font(.system(size: 13))
    }

    private var permissionsNeedAttention: Bool {
        [snapshot.screenRecording, snapshot.microphone].contains { $0 != .granted }
            || !(snapshot.calendar == .granted || snapshot.calendar == .skipped)
    }

    @ViewBuilder
    private var statusCard: some View {
        switch snapshot.phase {
        case .recording:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    StatusDot(color: .red)
                    Text("Recording").fontWeight(.semibold)
                    Spacer()
                    if let started = snapshot.startedAt {
                        Text(started, style: .timer)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Text(snapshot.meetingName ?? "Teams Meeting")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                LevelMeters(levels: snapshot.levels)
                    .padding(.top, 2)
                Button(action: actions.stopRecording) {
                    Text("Stop Recording").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .padding(.top, 4)
            }
            .padding(8)

        case .stopping:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Saving Recording…").fontWeight(.semibold)
            }
            .padding(8)

        case .waiting:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    StatusDot(color: .green)
                    Text("Ready").fontWeight(.semibold)
                }
                Text("Recording starts when you join a Teams meeting.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Start Recording Now", action: actions.startRecording)
                    .padding(.top, 2)
            }
            .padding(8)

        case .paused:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    StatusDot(color: .gray)
                    Text("Auto-record is off").fontWeight(.semibold)
                }
                Text("Meetings won't be recorded.")
                    .foregroundStyle(.secondary)
                Button(action: actions.toggleWatcher) {
                    Text(snapshot.watcherConfigured ? "Resume Auto-record" : "Auto-record isn't set up")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .disabled(!snapshot.watcherConfigured)
                .padding(.top, 4)
            }
            .padding(8)

        case .error:
            WarningCard(
                title: "Recorder Error",
                message: snapshot.errorText ?? "Something went wrong with the recorder.",
                buttonTitle: "Recover Recorder…",
                action: actions.recover
            )

        case .stale:
            WarningCard(
                title: "Recorder Stopped Responding",
                message: "The status is out of date. Recover to catch the next meeting — the current file may be incomplete.",
                buttonTitle: "Recover Recorder…",
                action: actions.recover
            )

        case .launchFailed:
            WarningCard(
                title: "Can't Start Auto-record",
                message: "Meetings won't be recorded until this is fixed.",
                buttonTitle: "Show Details…",
                action: actions.showLaunchError
            )
        }
    }

    @ViewBuilder
    private var lastRecordingRow: some View {
        if let name = snapshot.lastRecordingName {
            MenuRow(action: actions.openLastRecording) {
                Image(systemName: "waveform")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    if let reason = snapshot.lastFallbackReason, !reason.isEmpty {
                        Text("Named “Teams Meeting” — \(reason)")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                if let time = snapshot.lastSavedTime {
                    Text(time).foregroundStyle(.secondary)
                }
            }
            .disabled(!snapshot.canOpenLastRecording)
        } else {
            Text("No recordings yet")
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func notesRows(_ notes: HandoffQueue.Summary) -> some View {
        let builtin = HandoffQueue.builtinEngine
        if notes.activeCount > 0 {
            VStack(alignment: .leading, spacing: 2) {
                if builtin, notes.pausedForRecording {
                    queueRow(icon: "pause.circle", text: "Paused while recording")
                } else if builtin, let title = notes.transcribingTitle {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).frame(width: 16)
                        Text("Transcribing: \(title)").lineLimit(1).truncationMode(.middle)
                    }
                }
                if !builtin {
                    queueRow(icon: "clock", text: "Notes waiting for \(notes.activeCount) \(notes.activeCount == 1 ? "meeting" : "meetings")")
                } else if notes.waitingCount > 0 {
                    queueRow(icon: "clock", text: "\(notes.waitingCount) \(notes.waitingCount == 1 ? "meeting" : "meetings") waiting")
                }
                if let note = notes.activeNote {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        ForEach(notes.failed, id: \.path) { item in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).frame(width: 16)
                    Text(item.afterScript == true ? "Script failed: \(item.title)" : builtin ? "Couldn't transcribe: \(item.title)" : "Notes failed: \(item.title)")
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Retry") { actions.retryNotes(item.path) }
                        .controlSize(.small)
                }
                if let error = item.lastError {
                    Text(HandoffQueue.plainError(error))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.leading, 24)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
    }

    private func queueRow(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
            Text(text)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }

    private func permissionRow(_ title: String, _ status: PermissionStatus, _ pane: PermissionPane) -> some View {
        MenuRow(action: { actions.openPermission(pane) }) {
            Image(systemName: status == .granted ? "checkmark.circle.fill"
                              : status == .skipped ? "minus.circle" : "exclamationmark.circle.fill")
                .foregroundStyle(status == .granted ? Color.green
                                 : status == .skipped ? Color.secondary : Color.orange)
                .frame(width: 16)
            Text(title)
            Spacer()
            if status == .skipped {
                Text("Skipped").foregroundStyle(.secondary)
            } else if status != .granted {
                Text("Allow…").foregroundStyle(Color.accentColor)
            }
        }
    }
}

/// Two live level bars from levels.json. Stale or missing data renders as "no data", never frozen bars.
private struct LevelMeters: View {
    let levels: RecorderLevels?

    private func fraction(_ db: Double) -> Double { min(max((db + 60) / 60, 0), 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let levels, !levels.isStale {
                meter("Others", value: fraction(levels.sysRms), note: nil)
                meter("My mic",
                      value: levels.micAlive ? fraction(levels.micRms) : 0,
                      note: levels.micEnabled == false ? "off" : levels.micAlive ? nil : "not captured")
            } else {
                meter("Others", value: 0, note: "no data")
                meter("My mic", value: 0, note: "no data")
            }
        }
        .font(.system(size: 11))
    }

    private func meter(_ label: String, value: Double, note: String?) -> some View {
        HStack(spacing: 8) {
            Text(label).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
            ProgressView(value: value).progressViewStyle(.linear)
            if let note {
                Text(note).foregroundStyle(note == "not captured" ? Color.orange : Color.secondary)
                    .frame(width: 74, alignment: .trailing)
            }
        }
    }
}

private struct StatusDot: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
    }
}

private struct WarningCard: View {
    let title: String
    let message: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(title).fontWeight(.semibold).foregroundStyle(.primary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
            Button(buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .padding(.top, 2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .padding(2)
    }
}

@ViewBuilder
private func menuLabel(_ title: String, _ symbol: String) -> some View {
    Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16)
    Text(title)
}

/// Full-width row that highlights on hover, like a native menu item.
private struct MenuRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(hovering && isEnabled ? Color.primary.opacity(0.08) : .clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
