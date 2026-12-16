import Foundation
import WhisperKit

struct Segment {
    var start: Double
    var end: Double
    var text: String
}

struct Options {
    var audio = ""
    var out = ""
    var modelDir = ""
    var downloadBase = ""
    var language: String? = "th"
    var vadChunking = false
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data(("ERROR: " + message + "\n").utf8))
    exit(code)
}

func say(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

func parseArguments() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    while !args.isEmpty {
        let arg = args.removeFirst()
        func value() -> String {
            guard !args.isEmpty else { fail("missing value for \(arg)", code: 2) }
            return args.removeFirst()
        }
        switch arg {
        case "--out": options.out = value()
        case "--model-dir": options.modelDir = value()
        case "--download-base": options.downloadBase = value()
        case "--vad-chunking": options.vadChunking = true
        case "--language":
            let code = value()
            options.language = code == "auto" ? nil : code
        default:
            if arg.hasPrefix("--") { fail("unknown option \(arg)", code: 2) }
            options.audio = arg
        }
    }
    if options.audio.isEmpty || options.out.isEmpty || options.modelDir.isEmpty {
        fail("usage: transcriber <audio> --out <txt> --model-dir <dir> [--download-base <dir>] [--language th|auto] [--vad-chunking]", code: 2)
    }
    return options
}

func stripTokens(_ text: String) -> String {
    text.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
}

func filtered(_ results: [TranscriptionResult]) -> [Segment] {
    var segments: [Segment] = []
    var last = ""
    for segment in results.flatMap(\.segments) {
        let text = stripTokens(segment.text).trimmingCharacters(in: .whitespaces)
        if text.isEmpty || text == last { continue }
        last = text
        segments.append(Segment(start: Double(segment.start), end: Double(segment.end), text: text))
    }
    return segments
}

func stamp(_ seconds: Double) -> String {
    let total = Int(seconds)
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "[%d:%02d:%02d]", h, m, s) : String(format: "[%02d:%02d]", m, s)
}

let options = parseArguments()
let started = Date()

let modelURL = URL(fileURLWithPath: options.modelDir)
let variant = modelURL.lastPathComponent
let base = options.downloadBase.isEmpty ? modelURL.deletingLastPathComponent() : URL(fileURLWithPath: options.downloadBase)
let config = WhisperKitConfig(
    model: variant,
    downloadBase: base,
    modelFolder: modelURL.path(percentEncoded: false),
    verbose: false,
    download: false
)

let pipe: WhisperKit
do {
    pipe = try await WhisperKit(config)
} catch {
    fail("model load failed: \(error.localizedDescription)", code: 3)
}
let loaded = Date()
say(String(format: "LOADED %.1f", loaded.timeIntervalSince(started)))

let decoding = DecodingOptions(
    language: options.language,
    detectLanguage: options.language == nil,
    wordTimestamps: false,
    chunkingStrategy: options.vadChunking ? .vad : nil
)

var lastWindow = -1
let results: [TranscriptionResult]
do {
    results = try await pipe.transcribe(audioPath: options.audio, decodeOptions: decoding) { progress in
        if progress.windowId != lastWindow {
            lastWindow = progress.windowId
            say("WINDOW \(progress.windowId)")
        }
        return nil
    }
} catch {
    fail("transcription failed: \(error.localizedDescription)", code: 4)
}

let segments = filtered(results)
if segments.isEmpty { fail("empty transcript", code: 5) }

let text = segments.map { "\(stamp($0.start)) \($0.text)" }.joined(separator: "\n") + "\n"
do {
    try text.write(toFile: options.out, atomically: true, encoding: .utf8)
} catch {
    fail("cannot write \(options.out): \(error.localizedDescription)", code: 6)
}
say(String(format: "DONE segments=%d transcribe=%.1f total=%.1f", segments.count, Date().timeIntervalSince(loaded), Date().timeIntervalSince(started)))
