import Foundation
import WhisperKit

struct Options {
    var audio = ""
    var out = ""
    var modelDir = ""
    var downloadBase = ""
    var tracks = ""
    var language: String? = "th"
    var speakers = true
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
        case "--tracks": options.tracks = value()
        case "--no-speakers": options.speakers = false
        case "--language":
            let code = value()
            options.language = code == "auto" ? nil : code
        default:
            if arg.hasPrefix("--") { fail("unknown option \(arg)", code: 2) }
            options.audio = arg
        }
    }
    if options.audio.isEmpty || options.out.isEmpty || options.modelDir.isEmpty {
        fail("usage: transcriber <audio> --out <txt> --model-dir <dir> [--download-base <dir>] [--tracks <two-track audio>] [--language th|auto] [--no-speakers]", code: 2)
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

func write(_ segments: [Segment], to path: String) {
    do {
        try render(segments).write(toFile: path, atomically: true, encoding: .utf8)
    } catch {
        fail("cannot write \(path): \(error.localizedDescription)", code: 6)
    }
}

func separateSpeakers(_ segments: [Segment], options: Options) async throws -> [Segment] {
    let audio = URL(fileURLWithPath: options.audio)
    let tracks = options.tracks.isEmpty ? nil : URL(fileURLWithPath: options.tracks)
    let twoTrack: Bool
    if let tracks {
        twoTrack = await audioTrackCount(tracks) >= 2
    } else {
        twoTrack = false
    }
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("transcriber-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: scratch) }

    if twoTrack, let tracks {
        let app = try await readTrack(tracks, index: 0, wav: scratch)
        let mic = try await readTrack(tracks, index: 1, wav: nil)
        let turns = try await diarize(scratch)
        return merge(label(segments, turns: turns, mic: mic, app: app))
    }
    _ = try await readTrack(audio, index: 0, wav: scratch)
    let turns = try await diarize(scratch)
    return merge(label(segments, turns: turns, mic: nil, app: nil))
}

let options = parseArguments()
let started = Date()

let modelURL = URL(fileURLWithPath: options.modelDir)
let base = options.downloadBase.isEmpty ? modelURL.deletingLastPathComponent() : URL(fileURLWithPath: options.downloadBase)
let config = WhisperKitConfig(
    model: modelURL.lastPathComponent,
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
    wordTimestamps: false
)

let results: [TranscriptionResult]
do {
    results = try await pipe.transcribe(audioPath: options.audio, decodeOptions: decoding) { progress in
        say("WINDOW \(progress.windowId)")
        return nil
    }
} catch {
    fail("transcription failed: \(error.localizedDescription)", code: 4)
}

var segments = filtered(results)
if segments.isEmpty { fail("empty transcript", code: 5) }
write(segments, to: options.out)
let transcribed = Date()
say(String(format: "TRANSCRIBED segments=%d seconds=%.1f", segments.count, transcribed.timeIntervalSince(loaded)))

if options.speakers {
    do {
        segments = try await separateSpeakers(segments, options: options)
        write(segments, to: options.out)
        say(String(format: "SPEAKERS lines=%d seconds=%.1f", segments.count, Date().timeIntervalSince(transcribed)))
    } catch {
        say("WARNING speakers_failed \(error)")
    }
}
say(String(format: "DONE total=%.1f", Date().timeIntervalSince(started)))
