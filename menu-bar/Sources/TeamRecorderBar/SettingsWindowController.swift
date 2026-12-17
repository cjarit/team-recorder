import AppKit
import CoreAudio
import EventKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable {
    case overview, general, transcription, calendars
}

enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate
    case available(tag: String, url: URL)
    case failed
}

final class SettingsNavigator: ObservableObject {
    @Published var tab: SettingsTab = .overview
}

struct CalendarRow: Identifiable {
    let id: String
    let title: String
    let source: String
}

final class SettingsModel: ObservableObject {
    static let diskWarnGB = 0.5
    static let diskAbortGB = 0.2
    static let levelFloorDB = -60.0

    @Published var watcherRunning = false
    @Published var watcherPid: pid_t?
    @Published var launchError: String?
    @Published var status: RecorderStatus?
    @Published var levels: RecorderLevels?
    @Published var binaryLine: String?
    @Published var screen: PermissionStatus = .undetermined
    @Published var mic: PermissionStatus = .undetermined
    @Published var calendar: PermissionStatus = .undetermined
    @Published var diskFreeGB: Double?
    @Published var recordingDir: URL = WatcherManager.shared.recordingDirectory()
    @Published var launchAtLogin = false
    @Published var devices: [(uid: String, name: String)] = []
    @Published var micUID = ""
    @Published var recordMic = true
    @Published var speakers: String?
    @Published var calendars: [CalendarRow] = []
    @Published var trackedIds: [String]?
    @Published var update: UpdateCheckState = .idle

    private var timer: Timer?
    private var observer: NSObjectProtocol?

    var isRecording: Bool { status?.state == "recording" }

    var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        return (info?["TRPrerelease"] as? String).map { "\(version) \($0)" } ?? version
    }

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .watcherStateChanged, object: nil, queue: .main
        ) { [weak self] _ in
            guard self?.timer != nil else { return }
            self?.refresh()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func startPolling() {
        refresh()
        loadDevices()
        runBinaryCheck()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let watcher = WatcherManager.shared
        watcherRunning = watcher.isRunning
        watcherPid = watcherRunning ? watcher.currentWatcherPid() : nil
        launchError = watcherRunning ? nil : watcher.lastLaunchError?.userDescription
        status = RecorderStatus.load()
        levels = isRecording ? RecorderLevels.load() : nil
        screen = PermissionChecker.screenRecording()
        mic = PermissionChecker.microphone()
        calendar = PermissionChecker.calendar()
        recordingDir = watcher.recordingDirectory()
        diskFreeGB = Self.freeGB(at: recordingDir)
        launchAtLogin = SMAppService.mainApp.status == .enabled
        micUID = watcher.envValue("AUDIO_INPUT_DEVICE_UID") ?? ""
        recordMic = watcher.envValue("RECORD_MIC") != "0"
        speakers = Self.defaultOutputName()
        trackedIds = CalendarEventBridge.shared.trackedCalendarIds
        calendars = CalendarEventBridge.shared.allCalendars().map {
            CalendarRow(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? "")
        }
    }

    private func loadDevices() {
        DispatchQueue.global(qos: .utility).async {
            let list = WatcherManager.shared.listInputDevices()
            DispatchQueue.main.async { self.devices = list }
        }
    }

    private func runBinaryCheck() {
        guard let bin = Bundle.main.url(forResource: "recorder", withExtension: nil) else {
            binaryLine = nil
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = bin
            p.arguments = ["--check"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            var line = "Could not run"
            if (try? p.run()) != nil {
                p.waitUntilExit()
                let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let first = out.split(separator: "\n").first.map(String.init) ?? ""
                if p.terminationStatus == 0 {
                    line = first.isEmpty ? "OK" : first
                } else {
                    line = first.isEmpty ? "Failed (exit \(p.terminationStatus))" : first
                }
            }
            DispatchQueue.main.async { self.binaryLine = line }
        }
    }

    private var effectiveTrackedIds: [String]? {
        guard let ids = trackedIds, !ids.isEmpty else { return trackedIds }
        return calendars.contains { ids.contains($0.id) } ? ids : nil
    }

    func isTracked(_ id: String) -> Bool {
        effectiveTrackedIds?.contains(id) ?? true
    }

    func setTracked(_ id: String, _ on: Bool) {
        var ids = Set(effectiveTrackedIds ?? calendars.map(\.id))
        if on { ids.insert(id) } else { ids.remove(id) }
        let all = Set(calendars.map(\.id))
        CalendarEventBridge.shared.setTrackedCalendarIds(all.isSubset(of: ids) ? nil : Array(ids))
        trackedIds = CalendarEventBridge.shared.trackedCalendarIds
    }

    func selectAllCalendars() {
        CalendarEventBridge.shared.setTrackedCalendarIds(nil)
        trackedIds = nil
    }

    func setEnv(_ key: String, _ value: String) {
        WatcherManager.shared.setEnvValue(key, value)
        refresh()
    }

    func setLaunchAtLogin(_ on: Bool) {
        let svc = SMAppService.mainApp
        do {
            if on { try svc.register() } else { try svc.unregister() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Launch at Login"
            alert.informativeText = svc.status == .notFound
                ? "Move TeamRecorderBar.app to /Applications/ first, then try again."
                : "Could not update Login Item:\n\(error.localizedDescription)"
            alert.alertStyle = .warning
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        launchAtLogin = svc.status == .enabled
    }

    func chooseRecordingsFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = recordingDir
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        WatcherManager.shared.setRecordingDir(url)
        refresh()
    }

    func toggleWatcher() {
        if watcherRunning { WatcherManager.shared.stop() } else { WatcherManager.shared.start() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() }
    }

    func recover() {
        let alert = NSAlert()
        alert.messageText = "Recover Recorder?"
        alert.informativeText = "This will stop any stuck recording process and clear stale menu-bar status. The current file may be incomplete."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Recover")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        WatcherManager.shared.recoverStaleRecordingState()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() }
    }

    func showLastRecording() {
        guard let path = (status?.shownLastRecording ?? RecorderStatus.rememberedLastRecording)?.path else { return }
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func checkForUpdates() {
        update = .checking
        let current = appVersion
        Task { @MainActor in
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/cjarit/team-recorder/releases/latest")!)
            request.timeoutInterval = 10
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let urlString = json["html_url"] as? String,
                  let url = URL(string: urlString),
                  let latest = Self.versionParts(tag),
                  let running = Self.versionParts(current)
            else {
                self.update = .failed
                return
            }
            self.update = Self.isNewer(latest, than: running) ? .available(tag: tag, url: url) : .upToDate
        }
    }

    static func versionParts(_ raw: String) -> [Int]? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") { s.removeFirst() }
        s = s.components(separatedBy: "-").first ?? s
        let parts = s.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }
    }

    static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func freeGB(at dir: URL) -> Double? {
        var url = dir
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" {
            url.deleteLastPathComponent()
        }
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
              let free = attrs[.systemFreeSize] as? NSNumber else { return nil }
        return free.doubleValue / 1_073_741_824
    }

    static func defaultOutputName() -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        addr.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &name) == noErr,
              let name else { return nil }
        return name.takeRetainedValue() as String
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private let model = SettingsModel()
    private let navigator = SettingsNavigator()
    static let width: CGFloat = 600
    static let height: CGFloat = 660

    private init() {
        UserDefaults.standard.register(defaults: ["notifyOnSave": true])
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Settings"
        win.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: SettingsRootView(model: model, navigator: navigator))
        host.sizingOptions = []
        win.contentViewController = host
        win.setContentSize(NSSize(width: Self.width, height: Self.height))
        win.contentMinSize = NSSize(width: Self.width, height: 480)
        super.init(window: win)
        win.delegate = self
        if !win.setFrameAutosaveName("TeamRecorderSettingsWindow5") { win.center() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(tab: SettingsTab = .overview) {
        guard let win = window else { return }
        navigator.tab = tab
        if !win.isVisible { model.startPolling() }
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
        NSApp.setActivationPolicy(.accessory)
    }
}

private struct SettingsRootView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var navigator: SettingsNavigator

    var body: some View {
        TabView(selection: $navigator.tab) {
            OverviewTab(model: model)
                .tabItem { Label("Overview", systemImage: "waveform") }
                .tag(SettingsTab.overview)
            GeneralTab(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            TranscriptionTab(model: model)
                .tabItem { Label("Transcription", systemImage: "text.quote") }
                .tag(SettingsTab.transcription)
            CalendarsTab(model: model, navigator: navigator)
                .tabItem { Label("Calendars", systemImage: "calendar") }
                .tag(SettingsTab.calendars)
        }
        .frame(minWidth: SettingsWindowController.width, minHeight: 480)
    }
}

private func statusColor(_ s: PermissionStatus) -> Color {
    switch s {
    case .granted: return .green
    case .denied: return .red
    case .undetermined: return .orange
    case .skipped: return .secondary
    }
}

private func statusText(_ s: PermissionStatus) -> String {
    switch s {
    case .granted: return "Granted"
    case .denied: return "Not granted"
    case .undetermined: return "Not asked yet"
    case .skipped: return "Skipped"
    }
}

private struct StatusDot: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text)
        }
    }
}

private struct OverviewTab: View {
    @ObservedObject var model: SettingsModel
    @State private var showDetails = false
    @State private var showPermissions = false
    @AppStorage(HandoffQueue.engineKey) private var engine = ""

    private var permissionsOK: Bool {
        model.screen == .granted && model.mic == .granted && (model.calendar == .granted || model.calendar == .skipped)
    }

    private var diskLow: Bool { (model.diskFreeGB ?? .infinity) < SettingsModel.diskWarnGB }

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") { summary }
                if let err = model.status?.lastError, !err.isEmpty {
                    LabeledContent("Last error") {
                        Text(err).foregroundStyle(.red).multilineTextAlignment(.trailing)
                    }
                }
                if diskLow { LabeledContent("Free space") { diskText } }
                Button(model.watcherRunning ? "Pause Auto-record" : "Resume Auto-record") { model.toggleWatcher() }
            }
            if model.isRecording {
                Section("Live levels") {
                    levelRow("Others", db: model.levels?.sysRms)
                    levelRow("My mic", db: model.levels?.micRms, off: model.levels?.micEnabled == false)
                }
            }
            Section("Last recording") {
                LabeledContent("Name") { Text(lastName).multilineTextAlignment(.trailing) }
                LabeledContent("Saved") { Text(lastSaved) }
                Button("Show in Finder") { model.showLastRecording() }
                    .disabled(last == nil)
            }
            if HandoffQueue.enabled {
                Section("Transcripts") {
                    LabeledContent("Queue") { Text(queueText).multilineTextAlignment(.trailing) }
                    Button("Open Transcripts Folder") { HandoffQueue.openNotesFolder() }
                }
            }
            Section {
                DisclosureGroup(isExpanded: Binding(
                    get: { showPermissions || !permissionsOK },
                    set: { showPermissions = $0 })) {
                    permissionRow("Screen Recording", model.screen, pane: "Privacy_ScreenCapture") {
                        Button("Request Access") {
                            PermissionChecker.requestScreenRecording()
                            model.refresh()
                        }
                    }
                    permissionRow("Microphone", model.mic, pane: "Privacy_Microphone") {
                        if model.mic == .undetermined {
                            Button("Allow…") { PermissionChecker.requestMicrophone { _ in model.refresh() } }
                        }
                    }
                    permissionRow("Calendar", model.calendar, pane: "Privacy_Calendars") {
                        if model.calendar == .undetermined {
                            Button("Allow…") { PermissionChecker.requestCalendar { _ in model.refresh() } }
                        }
                    }
                    if model.calendar != .granted {
                        Toggle("Skip — my organisation blocks calendar", isOn: Binding(
                            get: { PermissionChecker.calendarSkipped },
                            set: {
                                PermissionChecker.calendarSkipped = $0
                                model.refresh()
                            }))
                    }
                } label: {
                    LabeledContent("Permissions") {
                        StatusDot(text: permissionsOK ? "All granted" : "Needs attention",
                                  color: permissionsOK ? .green : .orange)
                    }
                }
            } footer: {
                if model.screen != .granted { Text("Changing Screen Recording requires relaunching Team Recorder.") }
            }
            Section {
                DisclosureGroup("Details", isExpanded: $showDetails) {
                    LabeledContent("Version") { Text(model.appVersion) }
                    LabeledContent("Free space") { diskText }
                    LabeledContent("Auto-record process") { watcherText }
                    LabeledContent("State") { Text(stateText).multilineTextAlignment(.trailing) }
                    LabeledContent("Recorder") { binaryText }
                    Picker("Transcribe with", selection: $engine) {
                        Text("This app").tag(HandoffQueue.engineBuiltin)
                        Text("MeetingTranscriber app (old)").tag("")
                    }
                    HStack {
                        Button("Check for Updates") { model.checkForUpdates() }
                            .disabled(model.update == .checking)
                        Spacer()
                        updateText
                    }
                    Button("Recover Recorder…") { model.recover() }
                    Button("Open Setup Guide…") { SetupWindowController.shared.show() }
                    Button("Uninstall Team Recorder…") { StatusBarController.confirmUninstall() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var queueText: String {
        guard let queue = HandoffQueue.shared.summary else { return "Nothing waiting" }
        var parts: [String] = []
        if queue.pausedForRecording {
            parts.append("Paused while recording")
        } else if let title = queue.transcribingTitle {
            parts.append("Transcribing: \(title)")
        }
        if queue.waitingCount > 0 { parts.append("\(queue.waitingCount) waiting") }
        if !queue.failed.isEmpty { parts.append("\(queue.failed.count) failed") }
        return parts.isEmpty ? "Nothing waiting" : parts.joined(separator: " · ")
    }

    private var summary: some View {
        Group {
            if let err = model.launchError, !model.watcherRunning {
                Text(err).foregroundStyle(.red).multilineTextAlignment(.trailing)
            } else if !model.watcherRunning {
                StatusDot(text: "Auto-record is off", color: .secondary)
            } else if model.isRecording {
                StatusDot(text: model.status?.meetingName.flatMap { $0.isEmpty ? nil : "Recording — \($0)" } ?? "Recording", color: .red)
            } else if model.status?.state == "waiting" {
                StatusDot(text: "Ready — waiting for a meeting", color: .green)
            } else {
                StatusDot(text: model.status?.state.capitalized ?? "Starting…", color: .orange)
            }
        }
    }

    private func permissionRow<Extra: View>(_ title: String, _ status: PermissionStatus, pane: String,
                                            @ViewBuilder extra: () -> Extra) -> some View {
        LabeledContent(title) {
            HStack {
                StatusDot(text: statusText(status), color: statusColor(status))
                if status != .granted {
                    extra()
                    Button("Open System Settings…") { PermissionChecker.openPane(pane) }
                }
            }
        }
    }

    private var watcherText: some View {
        Group {
            if model.watcherRunning {
                StatusDot(text: model.watcherPid.map { "Running (pid \($0))" } ?? "Running", color: .green)
            } else if let err = model.launchError {
                Text(err).foregroundStyle(.red).multilineTextAlignment(.trailing)
            } else {
                StatusDot(text: "Not running", color: .secondary)
            }
        }
    }

    private var stateText: String {
        guard let s = model.status else { return "No status yet" }
        if let name = s.meetingName, !name.isEmpty { return "\(s.state) — \(name)" }
        return s.state
    }

    private var binaryText: some View {
        Group {
            if Bundle.main.url(forResource: "recorder", withExtension: nil) == nil {
                StatusDot(text: "Missing from app", color: .red)
            } else if let line = model.binaryLine {
                Text(line).multilineTextAlignment(.trailing)
            } else {
                Text("Checking…").foregroundStyle(.secondary)
            }
        }
    }

    private var diskText: some View {
        Group {
            if let gb = model.diskFreeGB {
                let color: Color = gb < SettingsModel.diskAbortGB ? .red : (gb < SettingsModel.diskWarnGB ? .orange : .green)
                StatusDot(text: String(format: "%.1f GB", gb), color: color)
            } else {
                Text("Unknown").foregroundStyle(.secondary)
            }
        }
    }

    private var last: RecorderStatus.LastRecording? {
        model.status?.shownLastRecording ?? RecorderStatus.rememberedLastRecording
    }

    private var lastName: String {
        last?.name ?? "None yet"
    }

    private var lastSaved: String {
        guard let raw = last?.savedAt else { return "—" }
        guard let date = DateFormatter.teamRecorderStatus.date(from: raw) else { return raw }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, calendar: Calendar(identifier: .gregorian)))
    }

    private func levelRow(_ title: String, db: Double?, off: Bool = false) -> some View {
        LabeledContent(title) {
            if off {
                Text("Off").foregroundStyle(.secondary)
            } else if let db, let levels = model.levels, !levels.isStale {
                HStack {
                    ProgressView(value: min(max((db - SettingsModel.levelFloorDB) / -SettingsModel.levelFloorDB, 0), 1))
                        .frame(width: 120)
                    Text(String(format: "%.0f dB", db)).monospacedDigit()
                }
            } else {
                Text("No data").foregroundStyle(.secondary)
            }
        }
    }

    private var updateText: some View {
        Group {
            switch model.update {
            case .idle:
                EmptyView()
            case .checking:
                Text("Checking…").foregroundStyle(.secondary)
            case .upToDate:
                Text("Up to date").foregroundStyle(.secondary)
            case .available(let tag, let url):
                HStack {
                    Text("\(tag) available")
                    Button("Download") { NSWorkspace.shared.open(url) }
                }
            case .failed:
                Text("Couldn't check — try later").foregroundStyle(.secondary)
            }
        }
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("notifyOnSave") private var notifyOnSave = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Recordings folder") {
                    HStack {
                        Text(model.recordingDir.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Change…") { model.chooseRecordingsFolder() }
                            .disabled(model.isRecording)
                    }
                }
                Toggle("Launch at Login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                Toggle("Notify when a recording is saved", isOn: $notifyOnSave)
            } footer: {
                if model.isRecording { Text("Change after the current recording") }
            }
            Section {
                Picker("Microphone", selection: Binding(
                    get: { model.micUID },
                    set: { model.setEnv("AUDIO_INPUT_DEVICE_UID", $0) })) {
                    Text("Auto (system default)").tag("")
                    ForEach(model.devices, id: \.uid) { Text($0.name).tag($0.uid) }
                    if !model.micUID.isEmpty, !model.devices.contains(where: { $0.uid == model.micUID }) {
                        Text("Unavailable device").tag(model.micUID)
                    }
                }
                .disabled(model.isRecording)
                Toggle("Record my voice", isOn: Binding(
                    get: { model.recordMic },
                    set: { model.setEnv("RECORD_MIC", $0 ? "1" : "0") }))
                    .disabled(model.isRecording)
                if let speakers = model.speakers {
                    LabeledContent("Speakers") { Text(speakers).foregroundStyle(.secondary) }
                }
            } header: {
                Text("Audio")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Changing a setting here restarts auto-record.")
                    if model.isRecording { Text("Change after the current recording") }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct TranscriptionTab: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(HandoffQueue.enabledKey) private var enabled = false
    @AppStorage(HandoffQueue.engineKey) private var engine = ""
    @AppStorage(HandoffQueue.modelKey) private var variant = HandoffQueue.defaultModel
    @AppStorage(HandoffQueue.languageKey) private var language = HandoffQueue.defaultLanguage
    @AppStorage(HandoffQueue.commandKey) private var command = ""
    @AppStorage(HandoffQueue.notesDirKey) private var notesDirSetting = ""
    @State private var models: [String] = []
    @State private var importNote = ""
    @State private var backupSize = ""

    private var builtin: Bool { engine == HandoffQueue.engineBuiltin }
    private var tracksDir: URL { model.recordingDir.appendingPathComponent("Tracks", isDirectory: true) }

    var body: some View {
        Form {
            Section {
                Toggle("Transcribe recordings", isOn: $enabled)
            } footer: {
                Text(builtin
                     ? "After each recording of 3 minutes or more, Team Recorder writes a transcript with speakers. Everything runs on this Mac."
                     : "Using the MeetingTranscriber app, which also writes notes with Claude. To switch to this app: Overview › Details › Transcribe with.")
            }
            if builtin {
                Section {
                    Picker("Speech model", selection: $variant) {
                        ForEach(models, id: \.self) { Text(Self.modelLabel($0)).tag($0) }
                        if !models.contains(variant) { Text("Not installed").tag(variant) }
                    }
                    Picker("Language", selection: $language) {
                        Text("Thai").tag("th")
                        Text("English").tag("en")
                        Text("Detect automatically").tag("auto")
                    }
                } header: {
                    Text("Quality")
                } footer: {
                    Text(models.isEmpty
                         ? "No model found in Application Support › Team Recorder › whisper."
                         : "Large v3 is the tested default. Turbo is about 10% faster.")
                }
                Section {
                    LabeledContent("Transcripts folder") {
                        HStack {
                            Text(HandoffQueue.notesDir.path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                            Button("Change…") { chooseNotesFolder() }
                            Button("Show") { HandoffQueue.openNotesFolder() }
                        }
                    }
                    LabeledContent("Multi-track backups") {
                        HStack {
                            Text(backupSize).foregroundStyle(.secondary)
                            Button("Show") { NSWorkspace.shared.open(FileManager.default.fileExists(atPath: tracksDir.path) ? tracksDir : model.recordingDir) }
                        }
                    }
                } header: {
                    Text("Files")
                } footer: {
                    Text("Each recording keeps a two-track copy (others and your mic) in Recordings › Tracks, about 30 MB per hour. Team Recorder never deletes it.")
                }
                Section {
                    LabeledContent("Run a script") {
                        HStack {
                            Text(command.isEmpty ? "None" : URL(fileURLWithPath: command).lastPathComponent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                                .help(command)
                            Button("Choose…") { chooseCommand() }
                            if !command.isEmpty {
                                Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: command)]) }
                                Button("Clear") { command = "" }
                            }
                        }
                    }
                } header: {
                    Text("After a transcript is saved")
                } footer: {
                    Text("Optional. The script gets the transcript, meeting title, start time and audio file, for example to write meeting notes with an AI on this Mac.")
                }
                Section {
                    Button("Transcribe a File…") { chooseFile() }
                        .disabled(!enabled)
                } footer: {
                    Text(importNote.isEmpty ? "Adds an audio file to the queue." : importNote)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            models = HandoffQueue.installedModels()
            backupSize = Self.folderSize(tracksDir)
        }
    }

    private static func folderSize(_ dir: URL) -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        return files.isEmpty ? "None yet" : "\(files.count) \(files.count == 1 ? "file" : "files") · \(size)"
    }

    private func chooseNotesFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = HandoffQueue.notesDir
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        notesDirSetting = url.path
    }

    private static func modelLabel(_ variant: String) -> String {
        switch variant {
        case HandoffQueue.defaultModel: return "Large v3"
        case HandoffQueue.defaultModel + "_turbo": return "Large v3 Turbo"
        default: return variant
        }
    }

    private func chooseCommand() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        command = url.path
    }

    private func chooseFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .movie]
        panel.prompt = "Transcribe"
        guard panel.runModal() == .OK else { return }
        let added = panel.urls.filter { HandoffQueue.shared.enqueueFile($0) }.count
        importNote = added == 0 ? "Already in the queue."
            : "\(added) \(added == 1 ? "file" : "files") added. See progress from the menu bar icon."
    }
}

private struct CalendarsTab: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var navigator: SettingsNavigator

    var body: some View {
        Form {
            if model.calendar == .granted {
                Section {
                    ForEach(model.calendars) { cal in
                        Toggle(isOn: Binding(
                            get: { model.isTracked(cal.id) },
                            set: { model.setTracked(cal.id, $0) })) {
                            VStack(alignment: .leading) {
                                Text(cal.title)
                                if !cal.source.isEmpty {
                                    Text(cal.source).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Calendars used to name recordings")
                }
                Section {
                    Button("Select All") { model.selectAllCalendars() }
                    Button("Refresh events") { CalendarEventBridge.shared.writeEventsIfAuthorized() }
                }
            } else {
                Section {
                    Text(model.calendar == .skipped
                         ? "Calendar access is skipped, so recordings are named \"Teams Meeting\"."
                         : "Calendar access is needed to name recordings after your meetings.")
                    Button("Go to Overview") { navigator.tab = .overview }
                }
            }
        }
        .formStyle(.grouped)
    }
}
