import AppKit
import Foundation

struct HandoffItem: Codable {
    enum State: Codable, Equatable {
        case waitingMixdown
        case pending
        case transcribing(jobID: String)
        case notes
        case done
        case failed
    }

    var path: String
    var title: String
    var start: String
    var state: State
    var attempts: Int
    var lastError: String?
    var afterScript: Bool?
    var addedAt: Date
    var updatedAt: Date

    var stem: String {
        let parts = start.split(separator: " ")
        return "\(parts[0]) \(parts[1].replacingOccurrences(of: ":", with: "")) \(title)"
    }
}

@MainActor
final class HandoffQueue {
    static let shared = HandoffQueue()

    static let enabledKey = "makeMeetingNotes"
    private static let tickSeconds: TimeInterval = 120
    private static let mixdownWaitSeconds: TimeInterval = 30 * 60
    private static let maxAttempts = 3
    private static let commandErrorPrefix = "after-transcript command exit"
    private static let scriptFailedShownSeconds: TimeInterval = 7 * 24 * 3600
    private static let failedShownSeconds: TimeInterval = 24 * 3600
    nonisolated private static let scriptTimeoutSeconds: TimeInterval = 600
    private static let transcriberApp = URL(fileURLWithPath: "/Applications/MeetingTranscriber.app")

    static let engineKey = "transcriptionEngine"
    static let engineBuiltin = "builtin"
    static let modelKey = "transcriptionModel"
    static let defaultModel = "openai_whisper-large-v3-v20240930"
    static let languageKey = "transcriptionLanguage"
    static let defaultLanguage = "th"
    static let commandKey = "afterTranscriptCommand"
    private static let builtinJobID = "builtin"
    nonisolated private static let transcribeTimeoutSeconds: TimeInterval = 6 * 3600
    nonisolated private static let recordingPollSeconds: TimeInterval = 3

    var notify: ((String, String?) -> Void)?
    var onChange: (() -> Void)?

    struct Summary {
        var activeCount: Int
        var activeNote: String?
        var failed: [HandoffItem]
        var transcribingTitle: String?
        var waitingCount: Int
        var pausedForRecording: Bool
    }

    static func plainError(_ raw: String) -> String {
        if raw.hasPrefix(commandErrorPrefix) {
            let reason = raw.split(separator: ":", maxSplits: 1).dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return reason.isEmpty ? "The transcript is saved, but the script after it failed." : "Transcript saved. \(reason)"
        }
        if raw.contains("model not installed") { return "Speech model not found. Check Settings › Transcription." }
        if raw.contains("transcriber missing") { return "Transcriber is missing. Reinstall Team Recorder." }
        if raw.contains("recording file not found") { return "The recording file was moved or deleted." }
        if raw.contains("command not found") { return "Script not found. Choose it again in Settings › Transcription." }
        if raw.hasPrefix("transcriber exit") { return "Couldn't transcribe this recording." }
        return raw
    }

    private(set) var items: [HandoffItem] = []
    private var timer: Timer?
    private var busy = false
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 10
        return URLSession(configuration: cfg)
    }()

    private init() {
        items = Self.loadItems()
    }

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    var summary: Summary? {
        guard Self.enabled else { return nil }
        let active = items.filter { $0.state != .done && $0.state != .failed }
        let failed = items.filter {
            $0.state == .failed && Date().timeIntervalSince($0.updatedAt)
                < ($0.afterScript == true ? Self.scriptFailedShownSeconds : Self.failedShownSeconds)
        }
        guard !active.isEmpty || !failed.isEmpty else { return nil }
        let transcribing = active.first { if case .transcribing = $0.state { return true } else { return false } }
        return Summary(activeCount: active.count, activeNote: active.compactMap(\.lastError).first.map(Self.plainError),
                       failed: failed, transcribingTitle: transcribing?.title,
                       waitingCount: active.count - (transcribing == nil ? 0 : 1),
                       pausedForRecording: Self.isRecording && !active.isEmpty)
    }

    func retry(path: String) {
        let scriptOnly = items.first { $0.path == path }.map {
            $0.afterScript == true && FileManager.default.fileExists(atPath: Self.transcriptURL($0).path)
        } ?? false
        update(path) {
            $0.state = scriptOnly ? .notes : .pending
            $0.afterScript = scriptOnly ? true : nil
            $0.attempts = 0
            $0.lastError = nil
        }
        save()
        tick()
    }

    private static var supportDir: URL { RecorderStatus.statusFileURL.deletingLastPathComponent() }
    private static var fileURL: URL { supportDir.appendingPathComponent("handoff.json") }
    private static var templateURL: URL { supportDir.appendingPathComponent("mom-template.md") }

    private static var tokenURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MeetingTranscriber/.rpc-token")
    }

    private static var apiBase: String {
        UserDefaults.standard.string(forKey: "handoffAPIBase") ?? "http://127.0.0.1:9876"
    }

    static let notesDirKey = "handoffNotesDir"

    private static func transcriptURL(_ item: HandoffItem) -> URL {
        notesDir.appendingPathComponent("\(item.stem).txt")
    }

    static var notesDir: URL {
        if let custom = UserDefaults.standard.string(forKey: notesDirKey) {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Meeting Notes", isDirectory: true)
    }

    nonisolated private static var isRecording: Bool { RecorderStatus.load()?.state == "recording" }

    static var builtinEngine: Bool { UserDefaults.standard.string(forKey: engineKey) == engineBuiltin }

    static var whisperBase: URL { supportDir.appendingPathComponent("whisper", isDirectory: true) }

    static var modelDir: URL {
        let variant = UserDefaults.standard.string(forKey: modelKey) ?? defaultModel
        return whisperBase.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(variant)", isDirectory: true)
    }

    // MARK: — Lifecycle

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.tickSeconds, repeats: true) { _ in
            MainActor.assumeIsolated { HandoffQueue.shared.tick() }
        }
        tick()
    }

    func enqueue(path: String, metaPresent: Bool) {
        guard Self.enabled, !items.contains(where: { $0.path == path }),
              let (title, start) = Self.parseName(path) else { return }
        let now = Date()
        items.append(HandoffItem(path: path, title: title, start: start,
                                 state: metaPresent ? .pending : .waitingMixdown,
                                 attempts: 0, lastError: nil, addedAt: now, updatedAt: now))
        save()
        NSLog("[TeamRecorderBar] handoff: queued %@", URL(fileURLWithPath: path).lastPathComponent)
    }

    @discardableResult
    func enqueueFile(_ url: URL) -> Bool {
        guard Self.enabled, !items.contains(where: { $0.path == url.path }) else { return false }
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        let now = Date()
        items.append(HandoffItem(path: url.path, title: url.deletingPathExtension().lastPathComponent,
                                 start: format.string(from: created), state: .pending,
                                 attempts: 0, lastError: nil, addedAt: now, updatedAt: now))
        save()
        tick()
        return true
    }

    static func openNotesFolder() {
        try? FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(notesDir)
    }

    static func installedModels() -> [String] {
        let dir = whisperBase.appendingPathComponent("models/argmaxinc/whisperkit-coreml", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    static func parseName(_ path: String) -> (title: String, start: String)? {
        var base = URL(fileURLWithPath: path).lastPathComponent
        if base.hasSuffix(".m4a") { base = String(base.dropLast(4)) }
        let re = try! NSRegularExpression(pattern: #"^(.*) - ([0-9]{2})-([0-9]{2})_([0-9]{2})-([0-9]{2})-([0-9]{4})$"#)
        guard let m = re.firstMatch(in: base, range: NSRange(base.startIndex..., in: base)) else { return nil }
        let g = (1...6).map { i -> String in
            guard let r = Range(m.range(at: i), in: base) else { return "" }
            return String(base[r])
        }
        return (g[0], "\(g[5])-\(g[4])-\(g[3]) \(g[1]):\(g[2])")
    }

    // MARK: — Tick

    private func tick() {
        guard Self.enabled, !busy, !Self.isRecording else { return }
        promoteWaiting()
        let order: [(HandoffItem.State) -> Bool] = [
            { if case .transcribing = $0 { return true } else { return false } },
            { $0 == .notes },
            { $0 == .pending },
        ]
        for matches in order {
            if let i = items.firstIndex(where: { matches($0.state) }) {
                busy = true
                let path = items[i].path
                Task { @MainActor in
                    await self.step(path: path)
                    self.busy = false
                }
                return
            }
        }
    }

    private func promoteWaiting() {
        var changed = false
        for item in items where item.state == .waitingMixdown {
            let fm = FileManager.default
            let src = URL(fileURLWithPath: item.path)
            let emptyCopy = src.deletingLastPathComponent().appendingPathComponent("Empty")
                .appendingPathComponent(src.lastPathComponent)
            if !fm.fileExists(atPath: item.path) && fm.fileExists(atPath: emptyCopy.path) {
                items.removeAll { $0.path == item.path }
                changed = true
                continue
            }
            if let meta = RecordingMeta.load(forRecording: item.path) {
                if meta.speechRatio < StatusBarController.speechMinRatio
                    || meta.durationSec < StatusBarController.shortCallSeconds {
                    items.removeAll { $0.path == item.path }
                } else {
                    update(item.path) { $0.state = .pending }
                }
                changed = true
            } else if Date().timeIntervalSince(item.addedAt) >= Self.mixdownWaitSeconds {
                update(item.path) { $0.state = .pending }
                changed = true
            }
        }
        if changed { save() }
    }

    private func step(path: String) async {
        guard let item = items.first(where: { $0.path == path }) else { return }
        switch item.state {
        case .pending:
            if Self.builtinEngine { await transcribeBuiltin(item) } else { await submit(item) }
        case .transcribing(let jobID):
            if jobID == Self.builtinJobID { await transcribeBuiltin(item) } else { await poll(item, jobID: jobID) }
        case .notes:
            guard item.afterScript == true else { await makeNotes(item); return }
            let txt = Self.transcriptURL(item)
            guard FileManager.default.fileExists(atPath: txt.path) else {
                update(item.path) { $0.state = .pending; $0.afterScript = nil; $0.attempts = 0 }
                save()
                return
            }
            await runCommand(item, transcript: txt.path)
        default: break
        }
    }

    // MARK: — Steps

    private func submit(_ item: HandoffItem) async {
        guard Self.scriptURLs() != nil,
              FileManager.default.fileExists(atPath: Self.templateURL.path) else {
            setError(item.path, "notes template or scripts missing")
            return
        }
        guard FileManager.default.fileExists(atPath: item.path) else {
            countFailure(item.path, "recording file not found")
            return
        }
        guard await ensureAPI(item.path) else { return }
        guard !Self.isRecording else { return }
        guard let body = try? JSONSerialization.data(withJSONObject: ["path": item.path, "maxWaitSeconds": 0]),
              let (status, json) = await request("POST", "/v1/transcribe", body: body) else {
            setError(item.path, "transcribe request failed")
            return
        }
        guard status == 200 || status == 202, let jobID = json?["jobID"] as? String, !jobID.isEmpty else {
            countFailure(item.path, "transcribe submit HTTP \(status)")
            return
        }
        update(item.path) { $0.state = .transcribing(jobID: jobID); $0.lastError = nil }
        save()
    }

    private func poll(_ item: HandoffItem, jobID: String) async {
        guard await ensureAPI(item.path) else { return }
        guard let (status, json) = await request("GET", "/v1/jobs/\(jobID)") else {
            setError(item.path, "job status request failed")
            return
        }
        if status == 404 {
            countFailure(item.path, "job \(jobID) not found")
            return
        }
        let state = json?["state"] as? String
        if state == "error" {
            countFailure(item.path, "transcription error: \(json?["error"] as? String ?? "unknown")")
            return
        }
        guard state == "done" else { return }
        guard let transcript = json?["transcriptPath"] as? String else {
            countFailure(item.path, "job done without transcriptPath")
            return
        }
        let dir = Self.notesDir
        let txt = dir.appendingPathComponent("\(item.stem).txt")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: txt)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: transcript), to: txt)
        } catch {
            countFailure(item.path, "transcript copy failed: \(error.localizedDescription)")
            return
        }
        update(item.path) { $0.state = .notes; $0.attempts = 0; $0.lastError = nil }
        save()
        await makeNotes(items.first { $0.path == item.path } ?? item)
    }

    private func makeNotes(_ item: HandoffItem) async {
        guard let (makeMom, checkValues) = Self.scriptURLs(),
              FileManager.default.fileExists(atPath: Self.templateURL.path) else {
            setError(item.path, "notes template or scripts missing")
            return
        }
        let dir = Self.notesDir
        let txt = dir.appendingPathComponent("\(item.stem).txt").path
        let draft = dir.appendingPathComponent("\(item.stem).draft.md").path
        let md = dir.appendingPathComponent("\(item.stem).md").path
        let tpl = Self.templateURL.path
        guard FileManager.default.fileExists(atPath: txt) else {
            update(item.path) { $0.state = .pending; $0.lastError = "transcript copy missing" }
            save()
            return
        }

        let momStatus = await Self.runScript(makeMom, [txt, item.title, item.start, tpl, draft])
        guard momStatus == 0 else {
            countFailure(item.path, "make-mom.sh exit \(momStatus)", retryState: .notes)
            return
        }
        let checkStatus = await Self.runScript(checkValues, [draft, txt, tpl, md])
        let fm = FileManager.default
        let mdSize = (try? fm.attributesOfItem(atPath: md)[.size] as? Int) ?? 0
        if mdSize == 0 {
            try? fm.removeItem(atPath: md)
            try? fm.moveItem(atPath: draft, toPath: md)
        }
        let checks = dir.appendingPathComponent("\(item.stem).checks.txt").path
        try? fm.removeItem(atPath: checks)
        try? fm.moveItem(atPath: md + ".changes.txt", toPath: checks)
        try? fm.removeItem(atPath: draft)
        try? fm.removeItem(atPath: md + ".values.txt")

        if checkStatus != 0 { NSLog("[TeamRecorderBar] handoff: value check failed (exit %d), unchecked draft kept", checkStatus) }
        update(item.path) {
            $0.state = .done
            $0.lastError = checkStatus == 0 ? nil : "value check failed: unchecked draft kept"
        }
        save()
        notify?(checkStatus == 0 ? "Meeting notes saved" : "Meeting notes saved — values not checked", md)
    }

    // MARK: — Built-in transcriber

    private func transcribeBuiltin(_ item: HandoffItem) async {
        let fm = FileManager.default
        let override = UserDefaults.standard.string(forKey: "transcriberBinary").map { URL(fileURLWithPath: $0) }
        guard let binary = override ?? Bundle.main.url(forResource: "transcriber", withExtension: nil) else {
            setError(item.path, "transcriber missing from the app")
            return
        }
        guard fm.fileExists(atPath: Self.modelDir.path) else {
            setError(item.path, "transcription model not installed")
            return
        }
        guard fm.fileExists(atPath: item.path) else {
            countFailure(item.path, "recording file not found")
            return
        }
        let dir = Self.notesDir
        let txt = dir.appendingPathComponent("\(item.stem).txt")
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            countFailure(item.path, "notes folder: \(error.localizedDescription)")
            return
        }
        var args = [item.path, "--out", txt.path, "--model-dir", Self.modelDir.path,
                    "--download-base", Self.whisperBase.path,
                    "--language", UserDefaults.standard.string(forKey: Self.languageKey) ?? Self.defaultLanguage]
        if let tracks = RecordingMeta.load(forRecording: item.path)?.tracks, fm.fileExists(atPath: tracks) {
            args += ["--tracks", tracks]
        }
        update(item.path) { $0.state = .transcribing(jobID: Self.builtinJobID); $0.lastError = nil }
        save()

        let (status, message) = await Self.runProcess(binary, args, timeout: Self.transcribeTimeoutSeconds, pauseWhileRecording: true)
        guard status == 0, fm.fileExists(atPath: txt.path) else {
            countFailure(item.path, "transcriber exit \(status)\(message.isEmpty ? "" : ": \(message)")")
            return
        }
        update(item.path) { $0.state = .notes; $0.afterScript = true; $0.attempts = 0; $0.lastError = nil }
        save()
        await runCommand(item, transcript: txt.path)
    }

    private func runCommand(_ item: HandoffItem, transcript: String) async {
        let raw = (UserDefaults.standard.string(forKey: Self.commandKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            update(item.path) { $0.state = .done; $0.afterScript = nil; $0.lastError = nil }
            save()
            notify?("Transcript ready: \(item.title)", transcript)
            return
        }
        let command = (raw as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: command) else {
            update(item.path) { $0.state = .failed; $0.lastError = "after-transcript command not found" }
            save()
            notify?("Transcript ready: \(item.title). The script to run after it was not found.", transcript)
            return
        }
        let args = [transcript, item.title, item.start, item.path]
        let direct = FileManager.default.isExecutableFile(atPath: command)
        let (status, message) = await Self.runProcess(direct ? URL(fileURLWithPath: command) : URL(fileURLWithPath: "/bin/bash"),
                                                direct ? args : [command] + args,
                                                timeout: Self.scriptTimeoutSeconds * 3, pauseWhileRecording: false,
                                                directory: Self.notesDir)
        guard status != 0 else {
            update(item.path) { $0.state = .done; $0.afterScript = nil; $0.lastError = nil }
            save()
            return
        }
        let reason = String(message.prefix(200))
        let error = "\(Self.commandErrorPrefix) \(status)\(reason.isEmpty ? "" : ": \(reason)")"
        update(item.path) {
            $0.attempts += 1
            $0.lastError = error
            if $0.attempts >= Self.maxAttempts { $0.state = .failed }
        }
        save()
        NSLog("[TeamRecorderBar] handoff: %@", error)
        if items.first(where: { $0.path == item.path })?.state == .failed {
            notify?("Transcript ready: \(item.title). \(reason.isEmpty ? "The script after it failed." : reason)", transcript)
        }
    }

    nonisolated(unsafe) private static var running: Process?
    nonisolated private static let runningLock = NSLock()

    nonisolated static func stopRunningProcess() {
        runningLock.lock()
        let process = running
        runningLock.unlock()
        guard let process, process.isRunning else { return }
        process.resume()
        process.terminate()
    }

    private static func runProcess(_ executable: URL, _ args: [String], timeout: TimeInterval,
                                   pauseWhileRecording: Bool, directory: URL? = nil) async -> (Int32, String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = executable
                p.arguments = args
                p.currentDirectoryURL = directory
                p.qualityOfService = .utility
                p.standardOutput = FileHandle.nullDevice
                let errURL = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString).err")
                FileManager.default.createFile(atPath: errURL.path, contents: nil)
                p.standardError = try? FileHandle(forWritingTo: errURL)
                defer { try? FileManager.default.removeItem(at: errURL) }
                let done = DispatchSemaphore(value: 0)
                p.terminationHandler = { _ in done.signal() }
                do { try p.run() } catch {
                    cont.resume(returning: (-1, error.localizedDescription))
                    return
                }
                if pauseWhileRecording {
                    runningLock.lock(); running = p; runningLock.unlock()
                }
                defer {
                    if pauseWhileRecording {
                        runningLock.lock(); running = nil; runningLock.unlock()
                    }
                }
                let deadline = Date().addingTimeInterval(timeout)
                var paused = false
                while done.wait(timeout: .now() + recordingPollSeconds) == .timedOut {
                    if pauseWhileRecording {
                        let recording = isRecording
                        if recording && !paused { paused = p.suspend() }
                        if !recording && paused { paused = !p.resume() }
                    }
                    if Date() > deadline && !paused {
                        p.terminate()
                        cont.resume(returning: (-2, "timed out"))
                        return
                    }
                }
                let tail = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
                let last = tail.split(separator: "\n").last.map(String.init) ?? ""
                cont.resume(returning: (p.terminationStatus, last))
            }
        }
    }

    // MARK: — MeetingTranscriber API

    private func ensureAPI(_ path: String) async -> Bool {
        if let (status, _) = await request("GET", "/v1/watch"), status == 200 { return true }
        guard FileManager.default.fileExists(atPath: Self.transcriberApp.path) else {
            setError(path, "MeetingTranscriber is not installed")
            return false
        }
        setError(path, "MeetingTranscriber is closed")
        guard !Self.isRecording else { return false }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        NSWorkspace.shared.openApplication(at: Self.transcriberApp, configuration: cfg) { _, error in
            if let error { NSLog("[TeamRecorderBar] handoff: could not open MeetingTranscriber: \(error)") }
        }
        return false
    }

    private func request(_ method: String, _ endpoint: String, body: Data? = nil) async -> (Int, [String: Any]?)? {
        guard let url = URL(string: Self.apiBase + endpoint) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        let token = (try? String(contentsOf: Self.tokenURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse else { return nil }
        return (http.statusCode, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
    }

    // MARK: — Scripts

    private static func scriptURLs() -> (URL, URL)? {
        guard let a = Bundle.main.url(forResource: "make-mom", withExtension: "sh"),
              let b = Bundle.main.url(forResource: "check-values", withExtension: "sh") else { return nil }
        return (a, b)
    }

    private static func runScript(_ script: URL, _ args: [String]) async -> Int32 {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = [script.path] + args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                let done = DispatchSemaphore(value: 0)
                p.terminationHandler = { _ in done.signal() }
                do { try p.run() } catch {
                    cont.resume(returning: -1)
                    return
                }
                if done.wait(timeout: .now() + scriptTimeoutSeconds) == .timedOut {
                    p.terminate()
                    NSLog("[TeamRecorderBar] handoff: %@ timed out", script.lastPathComponent)
                    cont.resume(returning: -2)
                    return
                }
                cont.resume(returning: p.terminationStatus)
            }
        }
    }

    // MARK: — State helpers

    private func update(_ path: String, _ change: (inout HandoffItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.path == path }) else { return }
        change(&items[i])
        items[i].updatedAt = Date()
    }

    private func setError(_ path: String, _ message: String) {
        guard items.first(where: { $0.path == path })?.lastError != message else { return }
        update(path) { $0.lastError = message }
        save()
        NSLog("[TeamRecorderBar] handoff: %@", message)
    }

    private func countFailure(_ path: String, _ message: String, retryState: HandoffItem.State = .pending) {
        update(path) {
            $0.attempts += 1
            $0.lastError = message
            $0.state = $0.attempts >= Self.maxAttempts ? .failed : retryState
        }
        save()
        NSLog("[TeamRecorderBar] handoff: %@", message)
        if let item = items.first(where: { $0.path == path }), item.state == .failed {
            notify?(Self.builtinEngine ? "Couldn't transcribe \(item.title). \(Self.plainError(message))"
                                       : "Meeting notes failed: \(item.title) — \(message)", path)
        }
    }

    // MARK: — Persistence

    private static func loadItems() -> [HandoffItem] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([HandoffItem].self, from: data)) ?? []
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
            try enc.encode(items).write(to: Self.fileURL, options: .atomic)
        } catch {
            NSLog("[TeamRecorderBar] handoff: could not save queue: \(error)")
        }
        onChange?()
    }
}
