// recorder/Sources/recorder/main.swift
// Teams Recorder v2 — standalone audio capture binary
//
// Build:     cd recorder && swift build -c release
//            cp .build/release/recorder recorder   (commit the result)
//            codesign -s - --force --entitlements entitlements.plist recorder
//
// Protocol (stdin/stdout, one command per line):
//   start /absolute/path/to/output.m4a  →  STARTED
//   stop                                →  STOPPED_OK | STOPPED_ERROR: <reason>
//   (stdin closed)                      →  exits cleanly
//
// CLI modes (exit immediately):
//   --check              prints OK + arch + macOS version
//   --list-devices       prints tab-separated: UID<TAB>name [type]
//   --device <UID>       override mic input device only (system audio uses default)
//   --request-permission triggers Screen Recording permission dialog
//   --meeting-title      OCRs the live Teams call window; prints the meeting
//                        title to stdout on success (exit 0), or nothing +
//                        an ERROR token to stderr on failure (exit 1)

import AppKit
import AVFoundation
import CoreAudio
import Foundation
import ScreenCaptureKit
import Vision

// ─── Audio output parameters ──────────────────────────────────
// ปรับสำหรับ ASR (Whisper/NotebookLM): 16 kHz mono 32 kbps ≈ 3.5 MB/hr
// kSampleRate ใช้ 3 จุด: aacOutputSettings, targetMicFmt, cfg.sampleRate
private let kSampleRate: Double = 16_000
private let kBitrate:    Int    = 32_000
private let kChannels:   Int    = 1
// เขียน index เป็นช่วงๆ — process โดน kill กลางทางไฟล์ยังเปิดได้ถึง fragment ล่าสุด
private let kFragmentSeconds: Double = 10
// teardown ไมค์ค้างเกินนี้ → exit ให้ Python respawn (ต้องตรงกับ RESPAWN_EXIT_CODE ใน teams_recorder_v2.py)
private let kTeardownTimeoutSeconds: Double = 5
private let kExitTeardownHung: Int32 = 3
// ไมค์ตามหลังเสียงระบบเกินนี้ (วินาที) → เติมความเงียบให้ track ไมค์
private let kMicMaxLag: Double = 1
// ตำแหน่งใน track มาจาก timestamp ของ buffer (host clock) ไม่ใช่การนับ sample — SCK ส่ง 16 kHz มาขาดไป ~1%
// (ไฟล์ 28-09: track ระบบ 2028s, ไมค์ 2051s, นาฬิกาจริง 2051s) ทำให้เสียงคนอื่นวิ่งนำไมค์สะสม = "echo"
private let kAlignTolerance = Int64(0.1 * kSampleRate)
// gain ต่อ track ตอนรวมเป็น track เดียว (--mixdown)
private let kMixdownTrackGain: Double = 0.8
// levels.json — ระดับเสียงสดให้ menu bar app แสดง meter (ต้องตรงกับ APP_SUPPORT_DIR ใน teams_recorder_v2.py)
private let kAppSupportDir = NSString(string: "~/Library/Application Support/Team Recorder").expandingTildeInPath
private let kLevelsInterval: Double = 1
private let kMicAliveWindow: Double = 2
// RECORD_MIC=0 ใน .env (ส่งผ่าน environment จาก Python) = อัดเฉพาะเสียงระบบ ไม่เปิดไมค์เลย
private let kRecordMic = ProcessInfo.processInfo.environment["RECORD_MIC"] != "0"
// ไมค์มาทาง ScreenCaptureKit (macOS 15+, out-of-process) แทน AVAudioEngine ที่ค้างตอนหูฟัง BT สลับโหมด
// default ตั้งแต่ v2.0 (BT gate ผ่าน 2026-10-08: 60/60 วิ ไมค์อยู่, gap สูงสุด 0.024 วิ) — MIC_PATH=engine คืนทางเดิมได้ 1 รุ่น
private let kMicPathSCK = ProcessInfo.processInfo.environment["MIC_PATH"] != "engine"
// speechRatio (--mixdown): สัดส่วน frame 100ms ที่ RMS > -45 dBFS — app ใช้ตัดสินว่าไฟล์ "ว่าง"
// -45 เลือกจาก calibrate 338 ไฟล์ (plan/phase3-speech-calibration.md): -40 ทำให้ meeting เสียงเบาดูเหมือนว่าง
private let kSpeechFrameSeconds: Double = 0.1
private let kSpeechFrameRms: Float = 0.005623

private let levelsTimeFmt: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return f
}()

private func dbfs(_ rms: Float) -> Double {
    rms > 0 ? (Double(20 * log10(rms)) * 10).rounded() / 10 : -120
}

/// Calls body for each float32 chunk of an LPCM sample buffer (all buffers in the list — SCK
/// delivers mono as several chunks). Returns false when the buffer is not float32 LPCM.
@discardableResult
private func withFloatSamples(_ sb: CMSampleBuffer, _ body: (UnsafePointer<Float>, Int) -> Void) -> Bool {
    guard let fmt = CMSampleBufferGetFormatDescription(sb),
          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
          asbd.mFormatID == kAudioFormatLinearPCM,
          asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
          asbd.mBitsPerChannel == 32 else { return false }
    var needed = 0
    guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
        sb, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
        blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
        blockBufferOut: nil) == noErr, needed > 0 else { return false }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    let ablPtr = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
    var block: CMBlockBuffer?
    guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
        sb, bufferListSizeNeededOut: nil, bufferListOut: ablPtr, bufferListSize: needed,
        blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
        flags: 0, blockBufferOut: &block) == noErr else { return false }
    var any = false
    for buf in UnsafeMutableAudioBufferListPointer(ablPtr) {
        let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
        guard n > 0, let data = buf.mData else { continue }
        body(data.assumingMemoryBound(to: Float.self), n)
        any = true
    }
    return any
}

/// CMSampleBuffer → AVAudioPCMBuffer in the buffer's own format (handles chunked SCK data).
private func pcmBuffer(from sb: CMSampleBuffer) -> AVAudioPCMBuffer? {
    guard let fmtDesc = CMSampleBufferGetFormatDescription(sb),
          let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc),
          let avFmt = AVAudioFormat(streamDescription: asbdPtr) else { return nil }
    let n = CMSampleBufferGetNumSamples(sb)
    guard n > 0, let pcm = AVAudioPCMBuffer(pcmFormat: avFmt, frameCapacity: AVAudioFrameCount(n)) else { return nil }
    pcm.frameLength = AVAudioFrameCount(n)
    guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(n),
                                                       into: pcm.mutableAudioBufferList) == noErr else { return nil }
    return pcm
}

private func rms(_ p: UnsafePointer<Float>, _ n: Int) -> Float {
    var acc: Float = 0
    for i in 0..<n { acc += p[i] * p[i] }
    return (acc / Float(n)).squareRoot()
}

private func aacOutputSettings() -> [String: Any] {
    [AVFormatIDKey:          kAudioFormatMPEG4AAC,
     AVSampleRateKey:        kSampleRate,
     AVNumberOfChannelsKey:  kChannels,
     AVEncoderBitRateKey:    kBitrate]
}

// ─── Error types ──────────────────────────────────────────────
// ใช้ LocalizedError เพื่อให้ dispatch() catch เขียน token ที่ Python v2 อ่านได้
enum RecorderError: LocalizedError {
    case alreadyRecording
    case diskSpaceLow(mbFree: Int64)
    case screenRecordingPermissionDenied

    var errorDescription: String? {
        switch self {
        case .alreadyRecording:
            return "already_recording"
        case .diskSpaceLow(let mb):
            // machine-readable prefix + human detail for logs
            return "disk_space_low — \(mb)MB free, need 200MB"
        case .screenRecordingPermissionDenied:
            return "screen_recording_permission_denied"
        }
    }
}

// ─── Disk space guard ─────────────────────────────────────────
// ขีดต่ำสุด 200MB — ต่ำกว่านี้ไฟล์มีความเสี่ยงเสียหาย
private let kMinFreeBytes: Int64 = 200 * 1024 * 1024

/// Returns free-space in MB if below threshold, nil if sufficient.
private func freeMBIfLow(at path: String) -> Int64? {
    let dir = (path as NSString).deletingLastPathComponent.isEmpty
              ? "." : (path as NSString).deletingLastPathComponent
    guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: dir),
          let free  = attrs[.systemFreeSize] as? Int64 else { return nil }
    return free < kMinFreeBytes ? free / 1024 / 1024 : nil
}

// ─── CoreAudio helpers (shared by --list-devices + RecorderEngine) ────
/// Read a CFString property from a CoreAudio object.
func coreAudioCFString(_ id: AudioObjectID,
                       _ sel: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
    -> String? {
    var p = AudioObjectPropertyAddress(mSelector: sel, mScope: scope,
                                       mElement: kAudioObjectPropertyElementMain)
    var ref: Unmanaged<CFString>? = nil
    var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &p, 0, nil, &s, &ref) == noErr else { return nil }
    return ref?.takeRetainedValue() as String?
}

/// Returns all CoreAudio device IDs on the system.
func allAudioDeviceIDs() -> [AudioDeviceID] {
    var sz: UInt32 = 0
    var prop = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope:    kAudioObjectPropertyScopeGlobal,
        mElement:  kAudioObjectPropertyElementMain)
    let sysObj = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sysObj, &prop, 0, nil, &sz) == noErr else { return [] }
    let count = Int(sz) / MemoryLayout<AudioDeviceID>.size
    var ids = [AudioDeviceID](repeating: 0, count: count)
    guard AudioObjectGetPropertyData(sysObj, &prop, 0, nil, &sz, &ids) == noErr else { return [] }
    return ids
}

/// Resolves a device UID string to a CoreAudio AudioDeviceID, or nil if not found.
func audioDeviceID(forUID uid: String) -> AudioDeviceID? {
    for id in allAudioDeviceIDs() {
        if coreAudioCFString(id, kAudioDevicePropertyDeviceUID) == uid {
            return id
        }
    }
    return nil
}

// ─── PCM buffer → CMSampleBuffer ──────────────────────────────
// ใช้สำหรับแปลง AVAudioPCMBuffer จาก mic tap เป็น CMSampleBuffer
// เพื่อ append ให้ AVAssetWriterInput
private func makeSampleBuffer(from pcm: AVAudioPCMBuffer,
                               pts: CMTime) -> CMSampleBuffer? {
    var asbd = pcm.format.streamDescription.pointee

    var fmtDesc: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(
        allocator: kCFAllocatorDefault,
        asbd: &asbd,
        layoutSize: 0, layout: nil,
        magicCookieSize: 0, magicCookie: nil,
        extensions: nil,
        formatDescriptionOut: &fmtDesc
    ) == noErr, let fmt = fmtDesc else { return nil }

    var timing = CMSampleTimingInfo(
        duration:               CMTime(value: 1, timescale: CMTimeScale(asbd.mSampleRate)),
        presentationTimeStamp:  pts,
        decodeTimeStamp:        .invalid)

    var sb: CMSampleBuffer?
    guard CMSampleBufferCreate(
        allocator:              kCFAllocatorDefault,
        dataBuffer:             nil,
        dataReady:              false,
        makeDataReadyCallback:  nil,
        refcon:                 nil,
        formatDescription:      fmt,
        sampleCount:            CMItemCount(pcm.frameLength),
        sampleTimingEntryCount: 1,
        sampleTimingArray:      &timing,
        sampleSizeEntryCount:   0,
        sampleSizeArray:        nil,
        sampleBufferOut:        &sb
    ) == noErr, let result = sb else { return nil }

    guard CMSampleBufferSetDataBufferFromAudioBufferList(
        result,
        blockBufferAllocator:       kCFAllocatorDefault,
        blockBufferMemoryAllocator: kCFAllocatorDefault,
        flags:                      0,
        bufferList:                 pcm.audioBufferList
    ) == noErr else { return nil }

    return result
}

// ─── Re-timestamp a CMSampleBuffer ────────────────────────────
// SCK delivers CMSampleBuffers with absolute host-clock timestamps.
// We replace the PTS with a session-relative sample-count timestamp.
private func restamp(_ original: CMSampleBuffer,
                     pts: CMTime) -> CMSampleBuffer? {
    var timing = CMSampleTimingInfo(
        duration:               CMSampleBufferGetDuration(original),
        presentationTimeStamp:  pts,
        decodeTimeStamp:        .invalid)
    var copy: CMSampleBuffer?
    return CMSampleBufferCreateCopyWithNewTiming(
        allocator:                  kCFAllocatorDefault,
        sampleBuffer:               original,
        sampleTimingEntryCount:     1,
        sampleTimingArray:          &timing,
        sampleBufferOut:            &copy
    ) == noErr ? copy : nil
}

// ─── SCStream output/delegate ─────────────────────────────────
private class SCOutputDelegate: NSObject, SCStreamOutput, SCStreamDelegate {
    // unowned is safe: engine lives for the duration of the process
    unowned let engine: RecorderEngine

    init(engine: RecorderEngine) { self.engine = engine }

    func stream(_ stream: SCStream,
                didOutputSampleBuffer buffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        switch type {
        case .audio:      engine.appendSystemAudio(buffer)
        case .microphone: engine.appendMicSCK(buffer)
        default:          break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Dispatch to main so handleSCKStreamStop shares a queue with the wake observer
        DispatchQueue.main.async { [weak self] in
            self?.engine.handleSCKStreamStop(error)
        }
    }
}

// ─── Recorder engine ──────────────────────────────────────────
final class RecorderEngine {

    private(set) var isRecording = false

    // AVAssetWriter — two-track m4a:
    //   sysTrack  = system audio (ScreenCaptureKit)
    //   micTrack  = microphone (AVAudioEngine)
    // Both tracks play simultaneously on any standard player → effective mix.
    private var writer:   AVAssetWriter?
    private var sysTrack: AVAssetWriterInput?
    private var micTrack: AVAssetWriterInput?

    // SCK
    private var sckStream:   SCStream?
    private lazy var sckDelegate = SCOutputDelegate(engine: self)

    // AVAudioEngine (mic) — var so startMic() can replace it each session
    private var audioEngine    = AVAudioEngine()
    private var micConverter:  AVAudioConverter?
    private var micConfigObserver: NSObjectProtocol?
    private var micRestartPending = false
    // AVAudioEngine ค้างได้เป็นชั่วโมงตอนหูฟัง BT สลับ HFP/A2DP (2026-09-28/29) — ทุก call ไป engine
    // อยู่บน queue นี้เท่านั้น และ start/stop ห้ามรอมันแบบไม่มี timeout
    private let micQ = DispatchQueue(label: "io.teams-recorder.mic", qos: .userInteractive)

    // SCK stream recovery (sleep/wake, display change)
    // Both flags and the wake observer are only touched on the main queue
    private var sckRestartPending = false
    private var sckWakeObserver:   NSObjectProtocol?
    private let targetMicFmt = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate:   kSampleRate,
        channels:     AVAudioChannelCount(kChannels),
        interleaved:  false)!

    // Serial queue — all AVAssetWriterInput appends happen here
    // ป้องกัน data race ระหว่าง SCK callback กับ mic tap
    private let writeQ = DispatchQueue(label: "io.teams-recorder.write",
                                       qos: .userInteractive)

    // ตำแหน่งปัจจุบันของแต่ละ track (sample ที่ kSampleRate) — เลื่อนตาม timestamp ของ buffer เทียบ clockStart
    private var sysSamples: Int64 = 0
    private var micSamples: Int64 = 0
    private var clockStart: CMTime?

    // Live levels (levels.json) — accumulators touched on writeQ only; file written on levelsQ
    private let levelsQ = DispatchQueue(label: "io.teams-recorder.levels", qos: .utility)
    private var levelsTimer: DispatchSourceTimer?
    private var sysPeakRms: Float = 0
    private var micPeakRms: Float = 0
    private var lastMicBufferAt: Date?
    private var sysBuffers = 0
    private var sysDecoded = 0
    private var micMaxGap: Double = 0
    private var sckMicConverter: AVAudioConverter?
    private var micBuffers = 0

    private final class StopContext {
        let sema = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var emitted = false

        func markEmitted() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !emitted else { return false }
            emitted = true
            return true
        }
    }

    // MARK: – Start

    func start(path: String) throws {
        // ─ guard: throw (not return) so dispatch() never emits false STARTED
        guard !isRecording else {
            throw RecorderError.alreadyRecording
        }
        if let mbFree = freeMBIfLow(at: path) {
            throw RecorderError.diskSpaceLow(mbFree: mbFree)
        }

        // Ensure output directory exists
        let dir = (path as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            try FileManager.default.createDirectory(
                atPath: dir, withIntermediateDirectories: true)
        }

        let url = URL(fileURLWithPath: path)
        let w   = try AVAssetWriter(outputURL: url, fileType: .m4a)
        w.movieFragmentInterval = CMTime(seconds: kFragmentSeconds, preferredTimescale: 600)

        let sys = AVAssetWriterInput(mediaType: .audio,
                                      outputSettings: aacOutputSettings())
        sys.expectsMediaDataInRealTime = true

        let mic = AVAssetWriterInput(mediaType: .audio,
                                      outputSettings: aacOutputSettings())
        mic.expectsMediaDataInRealTime = true

        w.add(sys)
        w.add(mic)

        guard w.startWriting() else {
            throw w.error ?? NSError(
                domain: "RecorderError", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter failed to start"])
        }
        w.startSession(atSourceTime: .zero)

        writer    = w
        sysTrack  = sys
        micTrack  = mic
        sysSamples = 0
        micSamples = 0
        clockStart = nil
        isRecording = true
        startLevels()

        // Mic starts async on micQ — never blocks STARTED; silence fill covers it until it joins
        if kRecordMic && !kMicPathSCK { micQ.async { [weak self] in self?.startMic() } }

        // Start SCK (fatal if permission denied or display unavailable)
        do {
            try startSCK()
        } catch {
            // ── Rollback: SCK failed → undo everything so the session is clean ──
            // ถ้า SCK ล้มเหลว ต้อง rollback state ทั้งหมดก่อน throw ต่อ
            isRecording = false
            stopLevels()
            micQ.async { [weak self] in self?.stopMic() }
            let failedWriter = writer; writer = nil
            sysTrack = nil; micTrack = nil
            failedWriter?.cancelWriting()
            throw error
        }
    }

    // MARK: – Stop

    /// Synchronous: finalizes the file and emits the stop response first, then tears
    /// down capture. Every step is time-bounded so a stuck audio device can never
    /// cost the recording.
    func stop() {
        guard isRecording else { return }
        isRecording = false
        stopLevels()
        // ปิดไฟล์ก่อนปิดไมค์/SCK — 2026-09-28 stopMic() ค้างตอนหูฟัง BT สลับ แล้วไฟล์ไม่ได้ปิดเลย
        // Short grace so any in-flight buffers on writeQ can land
        let context = StopContext()
        writeQ.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.finishWriter(context)
        }
        if context.sema.wait(timeout: .now() + 10) == .timedOut {
            // ห้าม cancelWriting() — มันลบไฟล์ทิ้ง; fragment ที่เขียนไปแล้วยังเล่นได้
            writer = nil
            sysTrack = nil
            micTrack = nil
            emitStopResponse("STOPPED_ERROR: finishWriting_timeout", context: context)
        }
        teardownCapture()
    }

    /// Stops mic and SCK after the file is closed. Mic teardown runs on micQ, behind any
    /// still-running mic start or restart. If it does not finish in time the engine is
    /// unusable: exit so Python respawns a clean process.
    private func teardownCapture() {
        let micDone = DispatchSemaphore(value: 0)
        micQ.async { [weak self] in
            self?.stopMic()
            micDone.signal()
        }
        let micStopped = micDone.wait(timeout: .now() + kTeardownTimeoutSeconds) == .success
        stopSCK()
        if !micStopped {
            fputs("[recorder] audio teardown hung — exiting for respawn\n", stderr)
            exit(kExitTeardownHung)
        }
    }

    // MARK: – Mic (AVAudioEngine)

    private func startMic() {
        guard isRecording else { return }
        // Fresh engine each session: reset() alone leaves stale format state that
        // causes installTap to throw "format mismatch" on the second recording.
        audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode

        // ถ้าผู้ใช้ระบุ device UID ไว้ ให้ set ก่อน read format (format ขึ้นกับ device)
        if let uid = selectedDeviceUID {
            if !setAudioEngineInputDevice(uid: uid) {
                fputs("[recorder] device '\(uid)' not found or not an input — using default mic\n",
                      stderr)
            }
        }

        let hwFmt     = inputNode.outputFormat(forBus: 0)
        micConverter  = AVAudioConverter(from: hwFmt, to: targetMicFmt)

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: hwFmt) {
            [weak self] buffer, when in
            self?.handleMicBuffer(buffer, hostSeconds: when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : nil)
        }
        audioEngine.prepare()
        do {
            try audioEngine.start()
            micConfigObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: audioEngine,
                queue: nil
            ) { [weak self] _ in self?.micQ.async { self?.handleMicConfigChange() } }
        } catch {
            // Mic unavailable (permission denied, no input device) — continue with system audio
            fputs("[recorder] mic unavailable: \(error.localizedDescription) — system audio only\n",
                  stderr)
            audioEngine.inputNode.removeTap(onBus: 0)
        }
    }

    private func stopMic() {
        sckMicConverter = nil
        if let obs = micConfigObserver {
            NotificationCenter.default.removeObserver(obs)
            micConfigObserver = nil
        }
        micRestartPending = false
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        micConverter = nil
        // no reset() — startMic() replaces the engine entirely
    }

    private func handleMicConfigChange(retryCount: Int = 0) {
        guard isRecording, !micRestartPending else { return }
        micRestartPending = true
        if retryCount == 0 {
            fputs("[recorder] audio input device changed — restarting mic tap\n", stderr)
        }

        // Remove old observer (safe to call from inside the observer callback)
        if let obs = micConfigObserver {
            NotificationCenter.default.removeObserver(obs)
            micConfigObserver = nil
        }
        // Raw teardown — removeTap on an already-invalidated tap is a no-op
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        micConverter = nil

        // 0.5 s settle: macOS needs a moment to fully expose the new default device
        // Timestamps across the gap are handled by fillMicSilence(), not here
        micQ.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.isRecording else { return }

            self.startMic()  // fresh engine + re-installs tap + re-registers observer

            if self.micConfigObserver != nil {
                self.micRestartPending = false
            } else if retryCount < 3 {
                // startMic failed (device not ready) — retry with backoff
                let delay = Double(retryCount + 1)   // 1s, 2s, 3s
                fputs("[recorder] mic restart failed — retry \(retryCount+1)/3 in \(delay)s\n",
                      stderr)
                self.micRestartPending = false
                self.micQ.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.handleMicConfigChange(retryCount: retryCount + 1)
                }
            } else {
                // All retries exhausted — mic will be silent for remainder
                fputs("[recorder] mic restart failed after 3 retries — continuing without mic\n",
                      stderr)
                self.micRestartPending = false
            }
        }
    }

    /// Sets AVAudioEngine's input to the CoreAudio device with the given UID.
    /// Returns false if UID is not found or setting fails.
    private func setAudioEngineInputDevice(uid: String) -> Bool {
        guard let deviceID = audioDeviceID(forUID: uid) else { return false }
        guard let au = audioEngine.inputNode.audioUnit else { return false }
        var devID = deviceID
        return AudioUnitSetProperty(
            au,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &devID,
            UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }

    private func handleMicBuffer(_ inputBuf: AVAudioPCMBuffer, hostSeconds: Double?) {
        guard let converter = micConverter else { return }

        let ratio = kSampleRate / inputBuf.format.sampleRate
        let capacity = AVAudioFrameCount(Double(inputBuf.frameLength) * ratio) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetMicFmt,
                                                frameCapacity: capacity) else { return }
        var inputConsumed = false
        var convErr: NSError?
        converter.convert(to: converted, error: &convErr) { _, status in
            guard !inputConsumed else { status.pointee = .noDataNow; return nil }
            inputConsumed = true
            status.pointee = .haveData
            return inputBuf
        }
        guard convErr == nil, converted.frameLength > 0 else { return }

        // Capture frameLength before async dispatch (Swift 6 sendability)
        let frameLength = converted.frameLength

        writeQ.async { [weak self, converted] in
            guard let self, self.isRecording,
                  let track = self.micTrack, track.isReadyForMoreMediaData else { return }
            if let ch = converted.floatChannelData {
                self.micPeakRms = max(self.micPeakRms, rms(ch[0], Int(frameLength)))
            }
            self.lastMicBufferAt = Date()
            let target = hostSeconds.flatMap { self.clockSamples(hostSeconds: $0) }
            self.appendAligned(converted, target: target, track: track, position: &self.micSamples)
        }
    }

    // MARK: – SCK (system audio)

    /// Pure factory: fetches shareable content, configures, and starts a fresh SCStream.
    /// Does NOT mutate any engine state — the caller owns the returned stream and must
    /// assign sckStream / register the wake observer on the main queue.
    /// Safe to call on any queue; all blocking semaphore work is contained here.
    private func buildSCKStream() throws -> SCStream {
        // ─ 1. Fetch shareable content ─────────────────────────────────────────
        let contentSema = DispatchSemaphore(value: 0)
        var capturedContent: SCShareableContent?
        var capturedError:   Error?

        // ขอ content list จาก SCK — trigger permission prompt ถ้ายังไม่ grant
        SCShareableContent.getExcludingDesktopWindows(
            false, onScreenWindowsOnly: false
        ) { content, error in
            capturedContent = content
            capturedError   = error
            contentSema.signal()
        }
        // S2: ถ้า SCK callback ไม่ตอบภายใน 10s → TCC denial หรือ system hang
        if contentSema.wait(timeout: .now() + 10) == .timedOut {
            fputs("→ System Settings → Privacy & Security → Screen Recording → enable Terminal\n",
                  stderr)
            throw RecorderError.screenRecordingPermissionDenied
        }

        if let err = capturedError {
            let ns = err as NSError
            let denied = (ns.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain"
                          && ns.code == -3801)
                      || ns.localizedDescription.lowercased().contains("permission")
                      || ns.localizedDescription.lowercased().contains("tcc")
            if denied {
                fputs("→ System Settings → Privacy & Security → Screen Recording → enable Terminal\n",
                      stderr)
                throw RecorderError.screenRecordingPermissionDenied
            } else {
                throw err
            }
        }

        guard let content = capturedContent else {
            throw NSError(domain: "RecorderError", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "no shareable content returned"])
        }

        // ─ 2. Configure stream ─────────────────────────────────────────────────
        guard let display = content.displays.first else {
            throw NSError(domain: "RecorderError", code: 4,
                          userInfo: [NSLocalizedDescriptionKey:
                              "no display found — cannot capture system audio"])
        }

        let filter = SCContentFilter(
            display: display,
            excludingApplications: [],
            exceptingWindows: [])

        let cfg = SCStreamConfiguration()
        cfg.capturesAudio               = true
        cfg.excludesCurrentProcessAudio = false
        cfg.sampleRate                  = Int(kSampleRate)
        cfg.channelCount                = kChannels
        if kMicPathSCK && kRecordMic {
            cfg.captureMicrophone         = true
            cfg.microphoneCaptureDeviceID = selectedDeviceUID
        }
        // Video config — minimal overhead; we only use the audio output type
        cfg.width                       = 2
        cfg.height                      = 2
        cfg.minimumFrameInterval        = CMTime(value: 600, timescale: 1)  // ~1/600 fps
        cfg.queueDepth                  = 8

        let stream = SCStream(filter: filter,
                              configuration: cfg,
                              delegate: sckDelegate)

        // ส่ง audio buffers มาที่ writeQ โดยตรง (thread-safe กับ mic path)
        // ใช้ try (ไม่ใช่ try?) เพื่อ propagate error ขึ้นไปให้ caller rollback ได้
        try stream.addStreamOutput(sckDelegate, type: .audio,
                                   sampleHandlerQueue: writeQ)
        if kMicPathSCK && kRecordMic {
            try stream.addStreamOutput(sckDelegate, type: .microphone,
                                       sampleHandlerQueue: writeQ)
        }

        // ─ 3. Start capture ────────────────────────────────────────────────────
        var captureError: Error?
        let captureSema = DispatchSemaphore(value: 0)
        stream.startCapture { error in
            captureError = error
            captureSema.signal()
        }
        if captureSema.wait(timeout: .now() + 10) == .timedOut {
            throw NSError(domain: "RecorderError", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "startCapture timed out after 10s"])
        }
        if let err = captureError { throw err }

        return stream
    }

    /// Registers the NSWorkspace wake observer that guards against SCK dropping audio
    /// after sleep without firing didStopWithError. Safe to call from any queue
    /// (NSWorkspace observer registration is thread-safe); removes any existing observer
    /// first so it is safe to call at any time without leaking a token.
    private func registerSCKWakeObserver() {
        // Defensive removal: callers typically clear the observer before calling, but
        // remove defensively here so double-registration can never leak a token.
        if let existing = sckWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(existing)
            sckWakeObserver = nil
        }
        // Belt-and-suspenders: trigger a restart on wake even if didStopWithError
        // doesn't fire (some macOS versions reconnect the stream but audio is broken).
        // The sckRestartPending guard makes this a no-op if didStopWithError won the race.
        sckWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object:  nil,
            queue:   .main
        ) { [weak self] _ in
            guard let self, self.isRecording, !self.sckRestartPending else { return }
            fputs("[recorder] wake from sleep — triggering SCK restart\n", stderr)
            let err = NSError(domain: "com.teams-recorder", code: 0,
                              userInfo: [NSLocalizedDescriptionKey: "sleep/wake"])
            self.handleSCKStreamStop(err)
        }
    }

    /// Builds and installs a fresh SCK stream. Throws on any failure so start() can
    /// perform a clean rollback. Called on a background queue; assigns sckStream and
    /// sckWakeObserver once the stream is live (same threading model as the original).
    private func startSCK() throws {
        let stream = try buildSCKStream()
        sckStream = stream
        registerSCKWakeObserver()
    }

    private func stopSCK() {
        if let obs = sckWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            sckWakeObserver = nil
        }
        sckRestartPending = false
        guard let stream = sckStream else { return }
        let sema = DispatchSemaphore(value: 0)
        stream.stopCapture { _ in sema.signal() }
        _ = sema.wait(timeout: .now() + 10)  // timeout → proceed; file flush was already done
        sckStream = nil
    }

    // Called on main queue from SCOutputDelegate and the wake observer.
    // Restarts the SCK stream in-place without touching AVAssetWriter.
    // Mirrors handleMicConfigChange: advance the sample counter to cover the silent gap
    // so the resumed buffers land at the correct PTS.
    //
    // Threading model (enforced, not just aspirational):
    //   • All sckStream / sckWakeObserver / sckRestartPending reads+writes: main queue
    //   • Blocking work (stopCapture, buildSCKStream semaphores): background queue
    //   • Second isRecording gate on main before installing the new stream prevents
    //     a revived SCK stream after user stop.
    func handleSCKStreamStop(_ error: Error) {
        // ─ 1. Main queue: guard + capture state ───────────────────────────────
        guard isRecording, !sckRestartPending else { return }
        sckRestartPending = true
        let outageStart = Date()
        fputs("[recorder] SCStream stopped: \(error.localizedDescription) — restarting\n", stderr)

        // Remove old wake observer and capture the old stream before clearing sckStream.
        // oldStream may still be alive when called from the wake observer (didStopWithError
        // did not fire), so we need to stop it explicitly on the background queue.
        if let obs = sckWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            sckWakeObserver = nil
        }
        let oldStream = sckStream
        sckStream = nil

        // Short settle: give macOS time to expose the display after wake/reconnect.
        // Then dispatch ALL blocking work to a background queue.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.isRecording else { return }

            let gapFrames = Int64(Date().timeIntervalSince(outageStart) * kSampleRate)

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }

                // ─ 2. Background: stop old stream + build replacement ──────────
                // Explicitly stop old stream if still alive (always the wake-observer path)
                if let old = oldStream {
                    let stopSema = DispatchSemaphore(value: 0)
                    old.stopCapture { _ in stopSema.signal() }
                    _ = stopSema.wait(timeout: .now() + 5)
                }

                // Advance sysSamples to cover the outage so resumed buffers have correct PTS.
                // writeQ.sync is safe on a background queue (no main → writeQ → main path).
                _ = gapFrames

                // Build the replacement stream without touching any engine state
                let result = Result { try self.buildSCKStream() }

                // ─ 3. Main queue: second gate + install or discard ────────────
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }

                    switch result {
                    case .success(let newStream):
                        // Second gate: verify recording is still active and a concurrent
                        // stop() hasn't already called stopSCK().
                        guard self.isRecording, self.sckRestartPending else {
                            // Recording ended during the restart window — discard the stream.
                            newStream.stopCapture { _ in }
                            self.sckRestartPending = false
                            return
                        }
                        // Install on main: these writes now stay on the main queue.
                        self.sckStream = newStream
                        self.registerSCKWakeObserver()
                        self.sckRestartPending = false
                        fputs("[recorder] SCStream restarted successfully\n", stderr)

                    case .failure(let error):
                        // Undo the sample advance so any future restart re-measures the gap.
                        // writeQ.async avoids a sync-from-main deadlock risk.
                        self.sckRestartPending = false
                        fputs("[recorder] SCStream restart failed: \(error.localizedDescription)"
                              + " — system audio silent for remainder of recording\n", stderr)
                    }
                }
            }
        }
    }

    // Called from SCOutputDelegate on writeQ
    func appendSystemAudio(_ buffer: CMSampleBuffer) {
        guard isRecording,
              let track = sysTrack, track.isReadyForMoreMediaData else { return }
        sysBuffers += 1
        let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
        if clockStart == nil, pts.isValid { clockStart = pts }
        guard let pcm = pcmBuffer(from: buffer) else { return }
        sysDecoded += 1
        if let ch = pcm.floatChannelData { sysPeakRms = max(sysPeakRms, rms(ch[0], Int(pcm.frameLength))) }
        appendAligned(pcm, target: clockSamples(pts), track: track, position: &sysSamples)
        fillMicSilence()
    }

    // MARK: – Clock-anchored track positions

    private func clockSamples(_ pts: CMTime) -> Int64? {
        guard pts.isValid, let start = clockStart else { return nil }
        return Int64((CMTimeSubtract(pts, start).seconds * kSampleRate).rounded())
    }

    private func clockSamples(hostSeconds: Double) -> Int64? {
        guard let start = clockStart else { return nil }
        return Int64(((hostSeconds - start.seconds) * kSampleRate).rounded())
    }

    /// Appends silence to `track` from `position` up to `target` (chunks ≤ 10 s). Returns the new position.
    private func fillSilence(track: AVAssetWriterInput, from position: Int64, to target: Int64) -> Int64 {
        var pos = position
        while pos < target, track.isReadyForMoreMediaData {
            let n = min(target - pos, Int64(10 * kSampleRate))
            guard let silence = AVAudioPCMBuffer(pcmFormat: targetMicFmt, frameCapacity: AVAudioFrameCount(n)) else { break }
            silence.frameLength = AVAudioFrameCount(n)
            if let ch = silence.floatChannelData {
                for c in 0..<Int(targetMicFmt.channelCount) { ch[c].update(repeating: 0, count: Int(n)) }
            }
            guard let sb = makeSampleBuffer(from: silence, pts: CMTime(value: pos, timescale: CMTimeScale(kSampleRate))),
                  track.append(sb) else { break }
            pos += n
        }
        return pos
    }

    /// Appends PCM at the clock-derived target: a gap is filled with silence, a head that overlaps
    /// audio already written is trimmed. Without a target (no clock yet) the buffer is appended contiguously.
    private func appendAligned(_ pcm: AVAudioPCMBuffer, target: Int64?, track: AVAssetWriterInput, position: inout Int64) {
        var pcm = pcm
        if let target {
            if target > position + kAlignTolerance {
                position = fillSilence(track: track, from: position, to: target)
            } else if target < position - kAlignTolerance {
                let trim = Int(position - target)
                guard trim < Int(pcm.frameLength), let rest = trimmedHead(pcm, frames: trim) else { return }
                pcm = rest
            }
        }
        let n = Int64(pcm.frameLength)
        if let sb = makeSampleBuffer(from: pcm, pts: CMTime(value: position, timescale: CMTimeScale(kSampleRate))),
           track.append(sb) {
            position += n
        }
    }

    private func trimmedHead(_ pcm: AVAudioPCMBuffer, frames: Int) -> AVAudioPCMBuffer? {
        let remaining = Int(pcm.frameLength) - frames
        guard remaining > 0, let out = AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: AVAudioFrameCount(remaining)),
              let src = pcm.floatChannelData, let dst = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(remaining)
        for c in 0..<Int(pcm.format.channelCount) { dst[c].update(from: src[c] + frames, count: remaining) }
        return out
    }

    // Called from SCOutputDelegate on writeQ (MIC_PATH=sck) — same track, same clock as the engine path
    func appendMicSCK(_ buffer: CMSampleBuffer) {
        let now = Date()
        if let last = lastMicBufferAt { micMaxGap = max(micMaxGap, now.timeIntervalSince(last)) }
        lastMicBufferAt = now
        guard isRecording, let track = micTrack, track.isReadyForMoreMediaData else { return }
        let n = CMSampleBufferGetNumSamples(buffer)
        guard n > 0, let fmtDesc = CMSampleBufferGetFormatDescription(buffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc)?.pointee else { return }
        micBuffers += 1

        let target = clockSamples(CMSampleBufferGetPresentationTimeStamp(buffer))
        guard let src = pcmBuffer(from: buffer) else { return }
        if asbd.mSampleRate == kSampleRate && Int(asbd.mChannelsPerFrame) == kChannels {
            if let ch = src.floatChannelData { micPeakRms = max(micPeakRms, rms(ch[0], Int(src.frameLength))) }
            appendAligned(src, target: target, track: track, position: &micSamples)
            return
        }
        if sckMicConverter == nil { sckMicConverter = AVAudioConverter(from: src.format, to: targetMicFmt) }
        guard let converter = sckMicConverter else { return }
        let capacity = AVAudioFrameCount(Double(src.frameLength) * (kSampleRate / src.format.sampleRate)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetMicFmt, frameCapacity: capacity) else { return }
        var consumed = false
        var convErr: NSError?
        converter.convert(to: converted, error: &convErr) { _, status in
            guard !consumed else { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return src
        }
        guard convErr == nil, converted.frameLength > 0 else { return }
        if let ch = converted.floatChannelData { micPeakRms = max(micPeakRms, rms(ch[0], Int(converted.frameLength))) }
        appendAligned(converted, target: target, track: track, position: &micSamples)
    }

    // MARK: – Live levels (levels.json)

    private func startLevels() {
        sysPeakRms = 0; micPeakRms = 0; lastMicBufferAt = nil
        let t = DispatchSource.makeTimerSource(queue: levelsQ)
        t.schedule(deadline: .now() + kLevelsInterval, repeating: kLevelsInterval)
        t.setEventHandler { [weak self] in self?.writeLevels() }
        t.resume()
        levelsTimer = t
    }

    private func stopLevels() {
        levelsTimer?.cancel()
        levelsTimer = nil
        try? FileManager.default.removeItem(atPath: kAppSupportDir + "/levels.json")
    }

    private func writeLevels() {
        writeQ.async { [weak self] in
            guard let self, self.isRecording else { return }
            let sys = self.sysPeakRms, mic = self.micPeakRms, micAt = self.lastMicBufferAt
            let bufs = self.sysBuffers, decoded = self.sysDecoded, gap = self.micMaxGap
            let mbufs = self.micBuffers
            self.micBuffers = 0
            self.sysPeakRms = 0
            self.micPeakRms = 0
            self.sysBuffers = 0
            self.sysDecoded = 0
            self.micMaxGap = 0
            self.levelsQ.async {
                let alive = micAt.map { Date().timeIntervalSince($0) < kMicAliveWindow } ?? false
                let payload: [String: Any] = [
                    "ts":        levelsTimeFmt.string(from: Date()),
                    "sysRms":    dbfs(sys),
                    "micRms":    dbfs(mic),
                    "micAlive":  alive,
                    "micDevice": selectedDeviceUID ?? "default",
                    "micEnabled": kRecordMic,
                    "micPath":    kMicPathSCK ? "sck" : "engine",
                    "micMaxGap":  (gap * 1000).rounded() / 1000,
                    "micBuffers": mbufs,
                    "sysBuffers": bufs,
                    "sysDecoded": decoded,
                ]
                guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
                let url = URL(fileURLWithPath: kAppSupportDir + "/levels.json")
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Keeps the mic track within kMicMaxLag of the system-audio clock by appending
    /// silence while the mic delivers nothing (not started yet, stuck, or restarting).
    /// Without it AVAssetWriter stops writing fragments (seen after ~220 s) and a late
    /// mic would be stamped at the wrong time. Runs on writeQ.
    private func fillMicSilence() {
        // backstop เมื่อไมค์ไม่ส่งอะไรเลย (fragment ค้างหลัง ~220s) — เว้น 1 s ไว้ให้ buffer ไมค์ที่กลับมาไม่ทับของเดิม
        let margin = Int64(kMicMaxLag * kSampleRate)
        guard sysSamples - micSamples > 2 * margin, let track = micTrack else { return }
        micSamples = fillSilence(track: track, from: micSamples, to: sysSamples - margin)
    }

    // MARK: – Finish

    private func finishWriter(_ context: StopContext) {
        sysTrack?.markAsFinished()
        micTrack?.markAsFinished()
        sysTrack = nil
        micTrack = nil
        let w = writer
        writer = nil
        if let w {
            w.finishWriting { [weak self] in
                // Emit outcome token so Python can distinguish success from disk/AVFoundation errors.
                // Python renames as INCOMPLETE on STOPPED_ERROR instead of silently producing
                // a well-named but damaged file.
                if let err = w.error {
                    self?.emitStopResponse("STOPPED_ERROR: \(err.localizedDescription)",
                                           context: context)
                } else {
                    self?.emitStopResponse("STOPPED_OK", context: context)
                }
            }
        } else {
            emitStopResponse("STOPPED_OK", context: context)
        }
    }

    private func emitStopResponse(_ token: String, context: StopContext) {
        guard context.markEmitted() else { return }
        emit(token)
        context.sema.signal()
    }
}

// ─── CLI: --meeting-title ─────────────────────────────────────
// Calendar sourcing can be unavailable (org policy blocks Exchange sync/
// calendar publishing with titles). Fallback: read the meeting name straight
// off the Teams call toolbar via ScreenCaptureKit window capture + Vision OCR.
//
// วิธีทำงาน: New Teams เปิดได้หลาย window พร้อมกัน (Chat, Calendar, Meeting)
// เราจึง capture ทุก window ของ Teams แล้วดูว่า window ไหนมี call timer
// (HH:MM:SS) ปรากฏ — window นั้นคือ meeting ที่กำลัง live จริง ไม่ใช่ Chat/Calendar
//
// ต้อง capture ด้วย SCContentFilter(desktopIndependentWindow:) เท่านั้น — ห้ามใช้
// screencapture -R ตาม screen coordinate เพราะถ้า window ถูกบัง/ย้ายที่ จะได้ pixel
// ของ app อื่นมาแทน (พิสูจน์แล้วจากการทดสอบจริงว่า capture ผิด window ได้)
private let kMeetingTitleTimerPattern = try! NSRegularExpression(
    pattern: "^\\d{1,2}:\\d{2}(:\\d{2})?$")

/// One OCR'd text line + its vertical position (Vision normalized coords,
/// origin bottom-left — larger midY = higher up in the image).
private struct OCRLine {
    let text: String
    let midY: CGFloat
}

private func isTimerLine(_ text: String) -> Bool {
    kMeetingTitleTimerPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
}

private func meetingTitleHasTimer(_ lines: [OCRLine]) -> Bool {
    lines.contains { isTimerLine($0.text) }
}

@available(macOS 14.0, *)
private func fetchTeamsWindows() throws -> [SCWindow] {
    let sema = DispatchSemaphore(value: 0)
    var windows: [SCWindow] = []
    var capturedError: Error?
    SCShareableContent.getExcludingDesktopWindows(
        false, onScreenWindowsOnly: true
    ) { content, error in
        if let content {
            windows = content.windows.filter {
                let name = $0.owningApplication?.applicationName ?? ""
                let bid  = $0.owningApplication?.bundleIdentifier ?? ""
                return (bid.lowercased().contains("teams") || name.lowercased().contains("teams"))
                    && $0.frame.width > 400 && $0.frame.height > 400
            }
        }
        capturedError = error
        sema.signal()
    }
    if sema.wait(timeout: .now() + 10) == .timedOut {
        throw RecorderError.screenRecordingPermissionDenied
    }
    if let err = capturedError { throw err }
    return windows
}

@available(macOS 14.0, *)
private func captureTopStrip(of window: SCWindow) async throws -> CGImage? {
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let config = SCStreamConfiguration()
    config.width       = Int(window.frame.width) * 2
    config.height      = Int(window.frame.height) * 2
    config.showsCursor = false
    let full = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    let stripHeight = Int(CGFloat(full.height) * 0.14)  // toolbar band only — avoids OCR'ing video/chat content
    return full.cropping(to: CGRect(x: 0, y: 0, width: full.width, height: stripHeight))
}

private func recognizedLines(in image: CGImage) throws -> [OCRLine] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel      = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages  = ["en-US", "th-TH"]
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    return (request.results ?? []).compactMap { obs in
        guard let text = obs.topCandidates(1).first?.string else { return nil }
        return OCRLine(text: text, midY: obs.boundingBox.midY)
    }
}

// Meeting name comes from SCWindow.title, NOT from OCR.
//
// OCR ใช้แค่ "หา timer" (ตัวเลข อ่านแม่นทุกภาษา) เพื่อบอกว่า window ไหนคือ call จริง
// ส่วน "ชื่อ meeting" อ่านจาก window title ตรงๆ — แม่นยำ ไม่เพี้ยน และรองรับภาษาไทย
//
// พิสูจน์จากการทดสอบจริง (2026-09-01): meeting ชื่อ 'Test for Team Record ครับ'
//   window title → 'Test for Team Record ครับ | Microsoft Teams'   (ถูกต้อง 100%)
//   OCR อ่านได้  → 'Test for Team Record Ašu' / 'Test for Team Record nu'
//                  (ภาษาไทยเพี้ยน และเพี้ยนคนละแบบในแต่ละครั้ง)
// ทีมนี้ตั้งชื่อ meeting เป็นไทยเป็นปกติ → OCR ใช้อ่านชื่อไม่ได้เลย
private let kTeamsWindowSuffix = " | Microsoft Teams"
private let kTeamsPreJoinPrefix = "Meeting join | "

/// Strips Teams' window-title decoration to leave just the meeting name.
///   'Test for Team Record ครับ | Microsoft Teams'                → 'Test for Team Record ครับ'
///   'Meeting join | Test for Team Record ครับ | Microsoft Teams' → 'Test for Team Record ครับ'
func meetingNameFromWindowTitle(_ rawTitle: String?) -> String? {
    guard var t = rawTitle?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
    if t.hasSuffix(kTeamsWindowSuffix) { t = String(t.dropLast(kTeamsWindowSuffix.count)) }
    if t.hasPrefix(kTeamsPreJoinPrefix) { t = String(t.dropFirst(kTeamsPreJoinPrefix.count)) }
    t = t.trimmingCharacters(in: .whitespaces)
    // 'Microsoft Teams' alone, or an empty remainder, is not a meeting name
    guard !t.isEmpty, t != "Microsoft Teams" else { return nil }
    return t
}

/// True when the window is Teams' pre-join / green-room screen for a meeting.
/// หน้า pre-join เปิด UDP media socket แล้ว → watcher เริ่มอัดตั้งแต่ตอนนี้ ทั้งที่ยังไม่เข้า
/// call จริง จึงยังไม่มี toolbar/timer ให้จับ — แต่ชื่อ meeting อยู่ใน window title แล้ว
func isPreJoinWindow(_ rawTitle: String?) -> Bool {
    (rawTitle ?? "").hasPrefix(kTeamsPreJoinPrefix)
}

// Shared by the standalone `--meeting-title` CLI mode AND the in-process
// `title` stdin command (used while a recording is already in progress).
// MUST run in-process during an active recording — a second `recorder`
// process running `--meeting-title` concurrently is a DIFFERENT ScreenCaptureKit
// client and interrupts the first one's SCStream (confirmed by testing:
// "SCStream stopped: application connection being interrupted" on the
// already-recording process). The in-process path avoids this entirely —
// same client, no interruption.
//
// Result type distinguishes "not on macOS 14+" / "permission denied" from a
// plain "nothing found this time" so callers can log accordingly.
enum MeetingTitleResult {
    case found(String)
    case notFound
    case unsupportedOS
    case permissionDenied
    case lookupFailed(String)
}

/// One pass. Ranked, most-certain first:
///   1. a window whose toolbar shows a live call timer  → definitely the active call
///   2. a "Meeting join | …" pre-join window            → meeting is starting, name is known
/// ชื่อมาจาก window title เสมอ — OCR ใช้แค่ยืนยันว่า window ไหนคือ call ที่ live อยู่
@available(macOS 14.0, *)
private func captureMeetingTitleOnce() -> String? {
    let windows: [SCWindow]
    do {
        windows = try fetchTeamsWindows()
    } catch {
        return nil
    }
    guard !windows.isEmpty else { return nil }

    // ── 1. In-call window: confirmed by the timer in its toolbar ──
    let sema = DispatchSemaphore(value: 0)
    var found: String?
    Task {
        for window in windows {
            // ข้าม pre-join ในรอบนี้ — ยังไม่มี timer อยู่แล้ว ไม่ต้องเสียเวลา capture
            if isPreJoinWindow(window.title) { continue }
            guard let strip = try? await captureTopStrip(of: window) else { continue }
            guard let lines = try? recognizedLines(in: strip) else { continue }
            guard meetingTitleHasTimer(lines) else { continue }  // not the live call window
            if let name = meetingNameFromWindowTitle(window.title) {
                found = name
                break
            }
        }
        sema.signal()
    }
    _ = sema.wait(timeout: .now() + 8)
    if let found { return found }

    // ── 2. Pre-join window: no timer yet, but the name is already in the title ──
    for window in windows where isPreJoinWindow(window.title) {
        if let name = meetingNameFromWindowTitle(window.title) { return name }
    }
    return nil
}

/// `attempts` = 1 for the in-process `title` stdin command: Python re-asks
/// across poll cycles for the whole meeting, so a long blocking retry here would
/// just stall the stdin queue for no gain. The standalone `--meeting-title` CLI
/// has no such driver, so it retries a few times itself.
/// Python เป็นคน retry ให้ตลอด meeting (ดู CLAUDE.md) — ฝั่ง Swift จึงยิงรอบเดียวพอ
func captureMeetingTitle(attempts: Int = 4) -> MeetingTitleResult {
    guard #available(macOS 14.0, *) else { return .unsupportedOS }
    // SCScreenshotManager (single-shot capture) crashes with CGS_REQUIRE_INIT
    // in a bare process unless something touches NSApplication first — confirmed
    // via PoC. Idempotent, so safe to call on every invocation.
    _ = NSApplication.shared
    NSApplication.shared.setActivationPolicy(.accessory)

    do {
        _ = try fetchTeamsWindows()
    } catch RecorderError.screenRecordingPermissionDenied {
        return .permissionDenied
    } catch {
        return .lookupFailed(error.localizedDescription)
    }

    let kRetryDelay: TimeInterval = 1.5
    let total = max(1, attempts)
    for attempt in 1...total {
        if let title = captureMeetingTitleOnce() {
            return .found(title)
        }
        if attempt < total {
            Thread.sleep(forTimeInterval: kRetryDelay)
        }
    }
    return .notFound
}

// ─── CLI: --diagnose-title ────────────────────────────────────
// Diagnostic only — samples the Teams windows repeatedly and dumps exactly what
// OCR sees (window list, every OCR line, midY, timer match). ใช้ตอนหาสาเหตุว่า
// ทำไม OCR ไม่เจอชื่อ meeting — ดูได้ว่า toolbar ขึ้นตอนไหน / window ไหนถูกกรองออก
//
// ⚠️ ห้ามรันตอนกำลังอัดอยู่ — process แยกจะเป็นคนละ SCK client (ดู protocol section)
func runDiagnoseTitle() {
    guard #available(macOS 14.0, *) else {
        fputs("ERROR: meeting_title_requires_macos_14\n", stderr)
        exit(1)
    }
    _ = NSApplication.shared
    NSApplication.shared.setActivationPolicy(.accessory)

    let kSamples = 15
    let kInterval: TimeInterval = 2.0
    print("=== diagnose-title: \(kSamples) samples, \(kInterval)s apart ===")

    for sample in 1...kSamples {
        let stamp = String(format: "%5.1fs", Double(sample - 1) * kInterval)
        var allTeamsWindows: [SCWindow] = []
        let sema = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            if let content {
                allTeamsWindows = content.windows.filter {
                    let n = $0.owningApplication?.applicationName ?? ""
                    let b = $0.owningApplication?.bundleIdentifier ?? ""
                    return b.lowercased().contains("teams") || n.lowercased().contains("teams")
                }
            }
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 10)

        print("[\(stamp)] \(allTeamsWindows.count) Teams window(s):")
        for w in allTeamsWindows {
            let f = w.frame
            let passesSizeFilter = f.width > 400 && f.height > 400
            print("   • '\(w.title ?? "nil")' \(Int(f.width))x\(Int(f.height))"
                  + (passesSizeFilter ? "" : "  [FILTERED OUT: smaller than 400x400]"))
            print("       parsed name: '\(meetingNameFromWindowTitle(w.title) ?? "nil")'"
                  + (isPreJoinWindow(w.title) ? "  [pre-join screen]" : ""))
            guard passesSizeFilter else { continue }

            let capSema = DispatchSemaphore(value: 0)
            var lines: [OCRLine] = []
            Task {
                if let strip = try? await captureTopStrip(of: w),
                   let l = try? recognizedLines(in: strip) {
                    lines = l
                }
                capSema.signal()
            }
            _ = capSema.wait(timeout: .now() + 10)

            if lines.isEmpty {
                print("       (no OCR text)")
            } else {
                let timerFound = lines.contains { isTimerLine($0.text) }
                print("       timer present: \(timerFound ? "YES" : "NO")")
                for l in lines {
                    let mark = isTimerLine(l.text) ? " <-- TIMER" : ""
                    print(String(format: "       midY=%.3f  '%@'%@", l.midY, l.text, mark))
                }
                if timerFound {
                    print("       => IN-CALL window; name from title: "
                          + "'\(meetingNameFromWindowTitle(w.title) ?? "nil")'")
                }
            }
        }
        if sample < kSamples { Thread.sleep(forTimeInterval: kInterval) }
    }
    print("=== done ===")
    exit(0)
}

func runMeetingTitle() {
    switch captureMeetingTitle() {
    case .found(let title):
        emit(title)
        exit(0)
    case .notFound:
        fputs("ERROR: no_live_meeting_detected\n", stderr)
        exit(1)
    case .unsupportedOS:
        fputs("ERROR: meeting_title_requires_macos_14\n", stderr)
        exit(1)
    case .permissionDenied:
        fputs("ERROR: screen_recording_permission_denied\n", stderr)
        exit(1)
    case .lookupFailed(let reason):
        fputs("ERROR: teams_window_lookup_failed — \(reason)\n", stderr)
        exit(1)
    }
}

// ─── CLI: --check ─────────────────────────────────────────────
func runCheck() {
    let arch: String
    #if arch(arm64)
    arch = "arm64"
    #elseif arch(x86_64)
    arch = "x86_64"
    #else
    arch = "unknown"
    #endif
    let v = ProcessInfo.processInfo.operatingSystemVersion
    print("OK")
    print("arch: \(arch)")
    print("macos: \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
}

// ─── CLI: --list-devices ──────────────────────────────────────
func runListDevices() {
    func hasChannels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Bool {
        var p = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                           mScope: scope,
                                           mElement: kAudioObjectPropertyElementMain)
        var sz: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &p, 0, nil, &sz) == noErr, sz > 0 else {
            return false
        }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: Int(sz), alignment: 4)
        defer { buf.deallocate() }
        guard AudioObjectGetPropertyData(id, &p, 0, nil, &sz, buf) == noErr else { return false }
        let abl = buf.bindMemory(to: AudioBufferList.self, capacity: 1)
        return abl.pointee.mNumberBuffers > 0
    }

    let ids = allAudioDeviceIDs()
    guard !ids.isEmpty else {
        fputs("ERROR: cannot enumerate audio devices\n", stderr)
        return
    }

    for id in ids {
        let uid  = coreAudioCFString(id, kAudioDevicePropertyDeviceUID)         ?? "(no-uid)"
        let name = coreAudioCFString(id, kAudioDevicePropertyDeviceNameCFString) ?? "(no name)"
        var types: [String] = []
        if hasChannels(id, kAudioObjectPropertyScopeInput)  { types.append("input") }
        if hasChannels(id, kAudioObjectPropertyScopeOutput) { types.append("output") }
        print("\(uid)\t\(name) [\(types.joined(separator: "/"))]")
    }
}

// ─── CLI: --request-permission ────────────────────────────────
// NOTE: For a bare CLI binary, the permission dialog appears under the parent
// process name (e.g. "Terminal") rather than "recorder". This is expected macOS
// behaviour — the binary just needs *some* process in the Screen Recording list.
func runRequestPermission() {
    let sema = DispatchSemaphore(value: 0)
    var granted = false

    SCShareableContent.getExcludingDesktopWindows(
        false, onScreenWindowsOnly: false
    ) { _, error in
        if error == nil {
            granted = true
            print("OK: Screen Recording permission granted")
        } else {
            fputs("ERROR: Screen Recording permission not granted\n", stderr)
            fputs("→ System Settings → Privacy & Security → Screen Recording → enable Terminal\n",
                  stderr)
        }
        sema.signal()
    }

    if sema.wait(timeout: .now() + 10) == .timedOut {
        fputs("ERROR: Screen Recording permission check timed out after 10s\n", stderr)
        exit(1)
    }
    exit(granted ? 0 : 1)
}

// ─── Unbuffered stdout helper ─────────────────────────────────
// Swift print() + fflush() can still buffer through a pipe on newer macOS.
// Use raw POSIX write() directly to the file descriptor — always immediate.
private func emit(_ s: String) {
    let bytes = Array((s + "\n").utf8)
    bytes.withUnsafeBytes { ptr in
        _ = Darwin.write(STDOUT_FILENO, ptr.baseAddress!, ptr.count)
    }
}

// ─── stdin protocol ───────────────────────────────────────────
private let engine = RecorderEngine()

private func dispatch(_ line: String) {
    let cmd = line.trimmingCharacters(in: .whitespaces)
    if cmd.hasPrefix("start ") {
        let path = String(cmd.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else {
            fputs("ERROR: missing path — usage: start /path/to/output.m4a\n", stderr)
            return
        }
        do {
            try engine.start(path: path)
            emit("STARTED")
        } catch {
            // error.localizedDescription เป็น machine-readable token สำหรับ Python v2
            fputs("ERROR: \(error.localizedDescription)\n", stderr)
        }
    } else if cmd == "stop" {
        engine.stop()
        // STOPPED_OK / STOPPED_ERROR emitted by the per-stop StopContext path
    } else if cmd == "title" {
        // ต้องทำใน process นี้เท่านั้นตอนกำลังอัดอยู่ — spawn process แยกไปรัน
        // --meeting-title จะเป็นคนละ SCK client กัน ทำให้ SCStream ของการอัดที่กำลัง
        // ทำงานอยู่หลุด (พิสูจน์แล้วจากการทดสอบจริง — เห็น "application connection
        // being interrupted" ตอนมี process ที่สองมา capture พร้อมกัน)
        switch captureMeetingTitle(attempts: 1) {
        case .found(let title):
            emit("TITLE " + title)
        case .notFound, .unsupportedOS, .permissionDenied, .lookupFailed:
            emit("TITLE_NONE")
        }
    } else if !cmd.isEmpty {
        fputs("ERROR: unknown command '\(cmd)'\n", stderr)
    }
}

private func runStdinProtocol() {
    DispatchQueue.global(qos: .userInteractive).async {
        while let line = readLine(strippingNewline: true) {
            dispatch(line)
        }
        // stdin closed (Python process exited) — stop cleanly
        if engine.isRecording { engine.stop() }
        exit(0)
    }
}

// ─── Mixdown (--mixdown <file>) ──────────────────────────────
// NotebookLM (และ tool ส่วนใหญ่) อ่านแค่ audio track แรก → เสียงไมค์ (track 2) หายจาก transcript
// พิสูจน์แล้ว 2026-09-29 ด้วยไฟล์ทดสอบ 2 track — จึงรวมเป็น track เดียวหลังอัดเสร็จ

/// Replaces a multi-track recording with a single mixed mono track, in place.
/// When the mic track carries a delayed copy of the system audio (speakers + built-in mic),
/// the mic is ducked while the far end is loud, at the measured delay, before mixing.
/// The original is kept untouched unless the mixed file decodes to the same duration.
/// Exit 0 = mixed or already single-track, 1 = failed (original unchanged).
private let kTracksFolder = "Tracks"   // สำรองไฟล์หลาย track ก่อนรวม (v3.0) — แอปไม่ลบเอง
private let kBleedProbeWindows = 12
private let kBleedProbeSeconds = 10.0
private let kBleedMaxLagSeconds = 2.0
private let kBleedMinCorr: Float = 0.15
private let kDuckGain: Float = 0.15
private let kDuckThresholdRms: Float = 0.0056   // -45 dBFS
private let kDuckFrame = Int(kSampleRate / 100)  // 10 ms

private let mixPCMSettings: [String: Any] = [
    AVFormatIDKey:             kAudioFormatLinearPCM,
    AVSampleRateKey:           kSampleRate,
    AVNumberOfChannelsKey:     kChannels,
    AVLinearPCMBitDepthKey:    32,
    AVLinearPCMIsFloatKey:     true,
    AVLinearPCMIsBigEndianKey: false,
    AVLinearPCMIsNonInterleaved: false]

/// Reads one track (optionally a time range) as 16 kHz mono float samples via `body` per buffer.
private func readTrack(_ asset: AVAsset, _ track: AVAssetTrack, range: CMTimeRange?,
                       _ body: (UnsafePointer<Float>, Int) -> Void) throws {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: mixPCMSettings)
    reader.add(output)
    if let range { reader.timeRange = range }
    guard reader.startReading() else { throw reader.error ?? NSError(domain: "RecorderError", code: 2) }
    while let sb = output.copyNextSampleBuffer() { withFloatSamples(sb, body) }
    guard reader.status == .completed else { throw reader.error ?? NSError(domain: "RecorderError", code: 2) }
}

private func readTrackSamples(_ asset: AVAsset, _ track: AVAssetTrack, range: CMTimeRange) throws -> [Float] {
    var out: [Float] = []
    try readTrack(asset, track, range: range) { p, n in out.append(contentsOf: UnsafeBufferPointer(start: p, count: n)) }
    return out
}

/// 10 ms RMS envelope of a whole track (tiny: 360k values per hour).
private func rmsEnvelope(_ asset: AVAsset, _ track: AVAssetTrack) throws -> [Float] {
    var env: [Float] = []
    var acc: Float = 0, count = 0
    try readTrack(asset, track, range: nil) { p, n in
        for i in 0..<n {
            acc += p[i] * p[i]; count += 1
            if count == kDuckFrame { env.append((acc / Float(kDuckFrame)).squareRoot()); acc = 0; count = 0 }
        }
    }
    return env
}

/// Best lag (samples, positive = mic later than system) and normalized correlation, on 8× decimated audio.
private func bleedLag(sys: [Float], mic: [Float]) -> (lag: Int, corr: Float) {
    let d = 8
    func decimate(_ x: [Float]) -> [Float] {
        var out = [Float](); out.reserveCapacity(x.count / d)
        var i = 0
        while i + d <= x.count { var s: Float = 0; for k in 0..<d { s += x[i + k] }; out.append(s / Float(d)); i += d }
        let m = out.reduce(0, +) / Float(max(out.count, 1))
        return out.map { $0 - m }
    }
    let a = decimate(sys), b = decimate(mic)
    let maxLag = Int(kBleedMaxLagSeconds * kSampleRate) / d
    let na = (a.reduce(0) { $0 + $1 * $1 }).squareRoot()
    var best = (lag: 0, corr: Float(-1))
    guard na > 0, b.count >= a.count + 2 * maxLag else { return best }
    for lag in -maxLag...maxLag {
        let off = maxLag + lag
        var dot: Float = 0, nb: Float = 0
        for i in 0..<a.count { let v = b[off + i]; dot += a[i] * v; nb += v * v }
        let c = nb > 0 ? dot / (na * nb.squareRoot()) : 0
        if c > best.corr { best = (lag * d, c) }
    }
    return best
}

func runMixdown(path: String) -> Int32 {
    let url   = URL(fileURLWithPath: path)
    let asset = AVURLAsset(url: url)
    let sema  = DispatchSemaphore(value: 0)
    var tracks: [AVAssetTrack] = []
    var srcDuration = CMTime.zero
    Task {
        tracks      = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        srcDuration = (try? await asset.load(.duration)) ?? .zero
        sema.signal()
    }
    guard sema.wait(timeout: .now() + 30) == .success else {
        fputs("ERROR: mixdown_load_timeout\n", stderr); return 1
    }
    if tracks.count < 2 { return 0 }
    func failure(_ what: String) -> NSError {
        NSError(domain: "RecorderError", code: 2, userInfo: [NSLocalizedDescriptionKey: what])
    }

    let dir = url.deletingLastPathComponent()
    let tmp = dir.appendingPathComponent(".mixing-" + url.lastPathComponent)
    try? FileManager.default.removeItem(at: tmp)
    do {
        let sysTrack = tracks[0], micTrack = tracks[1]

        // ─ 1. envelope ของเสียงระบบ + วัดเสียงรั่ว (ลำโพง → ไมค์) จาก probe window ที่เสียงระบบดัง
        let env = try rmsEnvelope(asset, sysTrack)
        let probeFrames = Int(kBleedProbeSeconds * 100)
        let marginFrames = Int(kBleedMaxLagSeconds * 100)
        var candidates: [Int] = []
        if env.count > probeFrames + 2 * marginFrames {
            let stride = max((env.count - probeFrames - 2 * marginFrames) / (kBleedProbeWindows * 3), probeFrames)
            var f = marginFrames
            while f + probeFrames + marginFrames <= env.count && candidates.count < kBleedProbeWindows {
                let loud = env[f..<f + probeFrames].filter { $0 > kDuckThresholdRms }.count
                if loud > probeFrames / 4 { candidates.append(f) }
                f += stride
            }
        }
        var lags: [Int] = [], corrs: [Float] = []
        for f in candidates {
            let t0 = Double(f) / 100
            let sysRange = CMTimeRange(start: CMTime(seconds: t0, preferredTimescale: 1000),
                                       duration: CMTime(seconds: kBleedProbeSeconds, preferredTimescale: 1000))
            let micRange = CMTimeRange(start: CMTime(seconds: t0 - kBleedMaxLagSeconds, preferredTimescale: 1000),
                                       duration: CMTime(seconds: kBleedProbeSeconds + 2 * kBleedMaxLagSeconds, preferredTimescale: 1000))
            let sys = try readTrackSamples(asset, sysTrack, range: sysRange)
            let mic = try readTrackSamples(asset, micTrack, range: micRange)
            let r = bleedLag(sys: sys, mic: mic)
            if r.corr > 0 { lags.append(r.lag); corrs.append(r.corr) }
        }
        let sortedCorr = corrs.sorted(), sortedLag = lags.sorted()
        let bleedCorr = sortedCorr.isEmpty ? 0 : sortedCorr[sortedCorr.count / 2]
        let bleedLagSamples = sortedLag.isEmpty ? 0 : sortedLag[sortedLag.count / 2]
        let duck = bleedCorr >= kBleedMinCorr
        fputs("[mixdown] bleed probe windows=\(corrs.count) corr=\(bleedCorr) lag=\(bleedLagSamples) duck=\(duck)\n", stderr)

        // ─ 2. stream ทั้งสอง track, หรี่ไมค์ตอนเสียงระบบ (ที่ t - lag) ดัง, รวม, เขียน
        let reader = try AVAssetReader(asset: asset)
        let sysOut = AVAssetReaderTrackOutput(track: sysTrack, outputSettings: mixPCMSettings)
        let micOut = AVAssetReaderTrackOutput(track: micTrack, outputSettings: mixPCMSettings)
        reader.add(sysOut); reader.add(micOut)
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .m4a)
        let input  = AVAssetWriterInput(mediaType: .audio, outputSettings: aacOutputSettings())
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error ?? failure("could not start")
        }
        writer.startSession(atSourceTime: .zero)

        let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: kSampleRate,
                                   channels: AVAudioChannelCount(kChannels), interleaved: false)!
        var sysQ: [Float] = [], micQ: [Float] = []
        var sysDone = false, micDone = false
        var written: Int64 = 0
        var gain: Float = 1
        let frameLen = Int(kSampleRate * kSpeechFrameSeconds)
        var frameSumSq: Double = 0, frameCount = 0, loudFrames = 0, totalFrames = 0
        let chunk = Int(kSampleRate)
        let g = Float(kMixdownTrackGain)

        func pull(_ out: AVAssetReaderTrackOutput, into q: inout [Float], done: inout Bool) {
            guard !done, let sb = out.copyNextSampleBuffer() else { done = true; return }
            withFloatSamples(sb) { p, n in q.append(contentsOf: UnsafeBufferPointer(start: p, count: n)) }
        }
        func flush(_ count: Int) throws {
            guard count > 0, let buf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(count)),
                  let ch = buf.floatChannelData else { return }
            buf.frameLength = AVAudioFrameCount(count)
            var frame = 0
            for i in 0..<count {
                if i % kDuckFrame == 0 {
                    let idx = (Int(written) + i - bleedLagSamples) / kDuckFrame
                    let farLoud = duck && idx >= 0 && idx < env.count && env[idx] > kDuckThresholdRms
                    let target: Float = farLoud ? kDuckGain : 1
                    gain += (target - gain) * (target < gain ? 0.5 : 0.08)
                    frame += 1
                }
                let sv = i < sysQ.count ? sysQ[i] : 0
                let mv = i < micQ.count ? micQ[i] : 0
                let v = g * sv + g * gain * mv
                ch[0][i] = v
                frameSumSq += Double(v * v); frameCount += 1
                if frameCount == frameLen {
                    if (frameSumSq / Double(frameLen)).squareRoot() > Double(kSpeechFrameRms) { loudFrames += 1 }
                    totalFrames += 1; frameSumSq = 0; frameCount = 0
                }
            }
            _ = frame
            while !input.isReadyForMoreMediaData { usleep(2_000) }
            guard let sb = makeSampleBuffer(from: buf, pts: CMTime(value: written, timescale: CMTimeScale(kSampleRate))),
                  input.append(sb) else { throw writer.error ?? failure("append failed") }
            written += Int64(count)
            sysQ.removeFirst(min(count, sysQ.count))
            micQ.removeFirst(min(count, micQ.count))
        }

        while !(sysDone && micDone) {
            if sysQ.count < chunk { pull(sysOut, into: &sysQ, done: &sysDone) }
            if micQ.count < chunk { pull(micOut, into: &micQ, done: &micDone) }
            while sysQ.count >= chunk && micQ.count >= chunk { try flush(chunk) }
            if (sysDone || micDone) && (sysQ.count >= chunk || micQ.count >= chunk) && !(sysQ.count >= chunk && micQ.count >= chunk) {
                try flush(chunk)
            }
        }
        try flush(max(sysQ.count, micQ.count))
        guard reader.status == .completed else { throw reader.error ?? failure("read incomplete") }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout: .now() + 120) == .success, writer.status == .completed else {
            throw writer.error ?? failure("finish failed")
        }

        let mixed = AVURLAsset(url: tmp)
        var mixedDuration = CMTime.zero
        Task { mixedDuration = (try? await mixed.load(.duration)) ?? .zero; sema.signal() }
        _ = sema.wait(timeout: .now() + 30)
        guard abs(mixedDuration.seconds - srcDuration.seconds) <= 1.0 else {
            throw failure("duration mismatch \(mixedDuration.seconds) vs \(srcDuration.seconds)")
        }
        let tracksDir = url.deletingLastPathComponent().appendingPathComponent(kTracksFolder, isDirectory: true)
        let tracksURL = tracksDir.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.createDirectory(at: tracksDir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: tracksURL)
        try FileManager.default.moveItem(at: url, to: tracksURL)
        do {
            try FileManager.default.moveItem(at: tmp, to: url)
        } catch {
            try? FileManager.default.moveItem(at: tracksURL, to: url)
            throw error
        }
        let meta: [String: Any] = [
            "speechRatio": totalFrames > 0 ? Double(loudFrames) / Double(totalFrames) : 0,
            "durationSec": srcDuration.seconds,
            "mixedAt":     levelsTimeFmt.string(from: Date()),
            "bleedCorr":   Double(bleedCorr),
            "bleedLagMs":  Double(bleedLagSamples) / kSampleRate * 1000,
            "ducked":      duck,
            "tracks":      tracksURL.path,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: meta) {
            try? data.write(to: URL(fileURLWithPath: path + ".meta.json"), options: .atomic)
        }
        return 0
    } catch {
        try? FileManager.default.removeItem(at: tmp)
        fputs("ERROR: mixdown_failed — \(error.localizedDescription)\n", stderr)
        return 1
    }
}

// ─── Entry point ──────────────────────────────────────────────
// Set stdout AND stderr to unbuffered so Python readline() sees responses
// immediately. On macOS, both are block-buffered when connected to a pipe.
setbuf(stdout, nil)
setbuf(stderr, nil)

var argv = Array(CommandLine.arguments.dropFirst())

// ── Parse --device <UID> (applies to stdin protocol mode) ──────
// UID จาก recorder --list-devices — ใช้ override mic input device
// System audio (SCK) ยึด default display audio output ไม่ว่าจะ set device อะไร
var selectedDeviceUID: String? = nil
if let idx = argv.firstIndex(of: "--device"), idx + 1 < argv.count {
    selectedDeviceUID = argv[idx + 1]
    argv.remove(at: idx + 1)
    argv.remove(at: idx)
}

switch true {
case argv.contains("--check"):
    runCheck(); exit(0)
case argv.contains("--list-devices"):
    runListDevices(); exit(0)
case argv.contains("--request-permission"):
    runRequestPermission()      // calls exit() internally
    exit(1)                     // unreachable; satisfies compiler
case argv.contains("--meeting-title"):
    runMeetingTitle()           // calls exit() internally
    exit(1)                     // unreachable; satisfies compiler
case argv.contains("--mixdown"):
    guard let idx = argv.firstIndex(of: "--mixdown"), idx + 1 < argv.count else {
        fputs("ERROR: usage: recorder --mixdown /path/to/file.m4a\n", stderr); exit(1)
    }
    exit(runMixdown(path: argv[idx + 1]))
case argv.contains("--diagnose-title"):
    runDiagnoseTitle()          // calls exit() internally
    exit(1)                     // unreachable; satisfies compiler
default:
    runStdinProtocol()
    RunLoop.main.run()          // keep process alive while recording
}
