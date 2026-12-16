import AVFoundation

let kRate: Double = 16_000
let kFrame = 1_600
let kSpeechRms: Float = 0.005623

enum AudioError: Error, CustomStringConvertible {
    case noTrack(Int)
    case reader(String)

    var description: String {
        switch self {
        case .noTrack(let index): return "audio track \(index) not found"
        case .reader(let reason): return "cannot read audio: \(reason)"
        }
    }
}

func audioTrackCount(_ url: URL) async -> Int {
    ((try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio)) ?? []).count
}

func readTrack(_ url: URL, index: Int, wav: URL?) async throws -> [Float] {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard index < tracks.count else { throw AudioError.noTrack(index) }
    let reader = try AVAssetReader(asset: asset)
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: kRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: tracks[index], outputSettings: settings)
    reader.add(output)
    guard reader.startReading() else { throw AudioError.reader(reader.error?.localizedDescription ?? "start failed") }

    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: kRate, channels: 1, interleaved: false)!
    let file = try wav.map { try AVAudioFile(forWriting: $0, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false) }

    var rms: [Float] = []
    var sumSq: Float = 0
    var filled = 0
    while let sample = output.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
        let bytes = CMBlockBufferGetDataLength(block)
        let count = bytes / MemoryLayout<Float>.size
        if count == 0 { continue }
        var samples = [Float](repeating: 0, count: count)
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: &samples)
        for value in samples {
            sumSq += value * value
            filled += 1
            if filled == kFrame {
                rms.append((sumSq / Float(kFrame)).squareRoot())
                sumSq = 0
                filled = 0
            }
        }
        if let file, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) {
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { source in
                buffer.floatChannelData![0].update(from: source.baseAddress!, count: count)
            }
            try file.write(from: buffer)
        }
    }
    if reader.status == .failed { throw AudioError.reader(reader.error?.localizedDescription ?? "read failed") }
    return rms
}
