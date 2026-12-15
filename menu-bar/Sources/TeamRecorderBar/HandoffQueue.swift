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
    nonisolated private static let scriptTimeoutSeconds: TimeInterval = 600
    private static let transcriberApp = URL(fileURLWithPath: "/Applications/MeetingTranscriber.app")

    var notify: ((String, String?) -> Void)?
    var onChange: (() -> Void)?

    struct Summary {
        var activeCount: Int
        var activeNote: String?
        var failed: [HandoffItem]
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
        let failed = items.filter { $0.state == .failed && Date().timeIntervalSince($0.updatedAt) < 24 * 3600 }
        guard !active.isEmpty || !failed.isEmpty else { return nil }
        return Summary(activeCount: active.count, activeNote: active.compactMap(\.lastError).first, failed: failed)
    }

    func retry(path: String) {
        update(path) { $0.state = .pending; $0.attempts = 0; $0.lastError = nil }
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

    private static var notesDir: URL {
        if let custom = UserDefaults.standard.string(forKey: "handoffNotesDir") {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Meeting Notes", isDirectory: true)
    }

    private static var isRecording: Bool { RecorderStatus.load()?.state == "recording" }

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
        case .pending: await submit(item)
        case .transcribing(let jobID): await poll(item, jobID: jobID)
        case .notes: await makeNotes(item)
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
            notify?("Meeting notes failed: \(item.title) — \(message)", path)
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
