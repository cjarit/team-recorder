import Foundation

struct Segment {
    var start: Double
    var end: Double
    var text: String
    var speaker: String? = nil
}

struct Turn {
    var start: Double
    var end: Double
    var speaker: String
}

let kMe = "ฉัน"
let kMicOverApp: Float = 1.5
let kMeShare = 0.5
let kMergeGap = 2.0

func micShare(_ segment: Segment, mic: [Float], app: [Float]) -> Double {
    let first = max(0, Int(segment.start * kRate) / kFrame)
    let last = min(mic.count, max(first + 1, Int(segment.end * kRate) / kFrame + 1))
    guard first < last else { return 0 }
    var mine = 0
    var voiced = 0
    for index in first..<last {
        let micLevel = mic[index]
        let appLevel = index < app.count ? app[index] : 0
        if micLevel > kSpeechRms || appLevel > kSpeechRms { voiced += 1 }
        if micLevel > kSpeechRms && micLevel > appLevel * kMicOverApp { mine += 1 }
    }
    return voiced == 0 ? 0 : Double(mine) / Double(voiced)
}

func speaker(for segment: Segment, in turns: [Turn]) -> String? {
    var totals: [String: Double] = [:]
    for turn in turns where turn.end > segment.start && turn.start < segment.end {
        totals[turn.speaker, default: 0] += min(turn.end, segment.end) - max(turn.start, segment.start)
    }
    if let best = totals.max(by: { $0.value < $1.value }) { return best.key }
    let middle = (segment.start + segment.end) / 2
    return turns.min(by: { abs(($0.start + $0.end) / 2 - middle) < abs(($1.start + $1.end) / 2 - middle) })?.speaker
}

func label(_ segments: [Segment], turns: [Turn], mic: [Float]?, app: [Float]?) -> [Segment] {
    var names: [String: String] = [:]
    return segments.map { segment in
        var labelled = segment
        if let mic, let app, micShare(segment, mic: mic, app: app) >= kMeShare {
            labelled.speaker = kMe
        } else if let raw = speaker(for: segment, in: turns) {
            if names[raw] == nil { names[raw] = "Speaker \(names.count + 1)" }
            labelled.speaker = names[raw]
        }
        return labelled
    }
}

func merge(_ segments: [Segment]) -> [Segment] {
    var merged: [Segment] = []
    for segment in segments {
        if let last = merged.last, let name = segment.speaker, last.speaker == name, segment.start - last.end <= kMergeGap {
            merged[merged.count - 1].end = segment.end
            merged[merged.count - 1].text += " " + segment.text
        } else {
            merged.append(segment)
        }
    }
    return merged
}

func stamp(_ seconds: Double) -> String {
    let total = Int(seconds)
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "[%d:%02d:%02d]", h, m, s) : String(format: "[%02d:%02d]", m, s)
}

func render(_ segments: [Segment]) -> String {
    segments.map { segment in
        segment.speaker.map { "\(stamp(segment.start)) \($0): \(segment.text)" } ?? "\(stamp(segment.start)) \(segment.text)"
    }.joined(separator: "\n") + "\n"
}
