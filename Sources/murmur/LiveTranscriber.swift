import AVFoundation
import Foundation

/// A new run for each start, including resumes. No PCM or partial utterances survive a pause.
final class LiveTranscriber: @unchecked Sendable {
    static let shared = LiveTranscriber()
    private let lock = NSLock()
    private var current: LiveRun?

    private var active: LiveRun? {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    @MainActor
    func start(onText: @escaping (Bool, String) -> Void, onStatus: @escaping (String) -> Void) {
        let settings = AppSettings.shared
        let cli = NSString(string: settings.whisperPath).expandingTildeInPath
        let model = NSString(string: settings.whisperModel).expandingTildeInPath
        start(cli: cli, model: model, language: settings.language, onText: onText, onStatus: onStatus)
    }

    @MainActor
    func start(cli: String, model: String, language: String, onText: @escaping (Bool, String) -> Void,
               onStatus: @escaping (String) -> Void) {
        stop()
        guard FileManager.default.isExecutableFile(atPath: cli),
              FileManager.default.isReadableFile(atPath: model) else {
            onStatus(tr("Проверьте whisper-cli и модель в настройках", "Check whisper-cli and model in Settings"))
            return
        }
        let run = LiveRun(cli: cli, model: model, language: language,
                          onText: onText, onStatus: onStatus)
        lock.lock()
        current = run
        lock.unlock()
        onStatus(tr("Слушаю…", "Listening…"))
    }

    @MainActor
    func stop() {
        lock.lock()
        let old = current
        current = nil
        lock.unlock()
        old?.cancel()
    }

    // AudioFileWriter has already applied the pause gate and normalized to 48 kHz float PCM.
    func capture(_ buffer: AVAudioPCMBuffer, isSystem: Bool, arrivalHostTime: TimeInterval) {
        guard let run = active, arrivalHostTime >= run.started, buffer.format.sampleRate == 48_000,
              let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        let left = channels[0], right = channels[Int(buffer.format.channelCount) - 1]
        var mono = [Float](repeating: 0, count: count)
        for i in 0..<count { mono[i] = (left[i] + right[i]) * 0.5 }
        run.enqueue(mono, system: isSystem, rate: 48_000)
    }

    /// Replay seam. Supply mono 16 kHz PCM at recording speed, ending with 600 ms of silence.
    func feedPCM(_ samples: [Float], isSystem: Bool) {
        active?.enqueue(samples, system: isSystem, rate: 16_000)
    }
}

/// FIFO across tracks. A busy speaker cannot evict the other speaker’s pending turns.
struct LivePhraseQueue {
    private var items: [(Bool, [Float])] = []

    mutating func enqueue(_ phrase: [Float], system: Bool) -> Bool {
        let evict = items.filter { $0.0 == system }.count >= 3
        if evict, let index = items.firstIndex(where: { $0.0 == system }) {
            items.remove(at: index)
        }
        items.append((system, phrase))
        return evict
    }

    mutating func dequeue() -> (Bool, [Float])? {
        items.isEmpty ? nil : items.removeFirst()
    }
}

private final class LiveRun: @unchecked Sendable {
    let started = hostNow()
    private let cli: String, model: String, language: String
    private let onText: (Bool, String) -> Void
    private let onStatus: (String) -> Void
    private let ingest = DispatchQueue(label: "murmur.live.ingest", qos: .userInitiated)
    private let recognition = DispatchQueue(label: "murmur.live.whisper", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 128)
    private let mic = LivePhraseDetector(), remote = LivePhraseDetector()
    private var pending = LivePhraseQueue() // ingest only
    private var busy = false
    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?

    init(cli: String, model: String, language: String, onText: @escaping (Bool, String) -> Void,
         onStatus: @escaping (String) -> Void) {
        self.cli = cli
        self.model = model
        self.language = language
        self.onText = onText
        self.onStatus = onStatus
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let child = process
        lock.unlock()
        if let child, child.isRunning { child.terminate() }
    }

    private var stopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func enqueue(_ samples: [Float], system: Bool, rate: Int) {
        guard slots.wait(timeout: .now()) == .success else { return }
        ingest.async { [weak self] in
            guard let self else { return }
            defer { self.slots.signal() }
            guard !self.stopped else { return }
            let detector = system ? self.remote : self.mic
            detector.consume(samples, rate: rate) { phrase in
                if self.pending.enqueue(phrase, system: system) {
                    DispatchQueue.main.async {
                        guard !self.stopped else { return }
                        self.onStatus(tr("Распознавание отстаёт, пропущена реплика",
                                         "Live transcription lagging, skipped a turn"))
                    }
                }
                self.next()
            }
        }
    }

    private func next() {
        guard !busy, !stopped, let (system, phrase) = pending.dequeue() else { return }
        busy = true
        recognition.async { [weak self] in
            guard let self, !self.stopped else { return }
            let text = try? self.recognize(phrase)
            DispatchQueue.main.async {
                guard !self.stopped else { return }
                if let text {
                    if !TranscriptionPipeline.isHallucination(text) { self.onText(system, text) }
                } else {
                    self.onStatus(tr("Ошибка whisper-cli", "whisper-cli error"))
                }
            }
            self.ingest.async { self.busy = false; self.next() }
        }
    }

    /// stdin/stdout only. No audio files on disk and no listening network port.
    private func recognize(_ samples: [Float]) throws -> String {
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: cli)
        task.arguments = ["-m", model, "-l", language, "-f", "-", "-np", "-nt", "-otxt", "-of", "-",
                          "-sns", "-mc", "0", "-bs", "1", "-t", "4"]
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        // The child can be cancelled while the pipe is being written.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try task.run()
        lock.lock()
        process = task
        let abort = cancelled
        lock.unlock()
        defer {
            lock.lock()
            process = nil
            lock.unlock()
        }
        if abort && task.isRunning { task.terminate() }
        recognitionTimeout(task)
        do {
            try writer.write(contentsOf: Self.wav(samples))
            try writer.close()
        } catch {
            try? writer.close()
            if task.isRunning { task.terminate() }
            throw error
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw TranscriptionError.toolFailed("whisper-cli") }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func recognitionTimeout(_ task: Process) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { [weak task] in
            if let task, task.isRunning { task.terminate() }
        }
    }

    private static func wav(_ samples: [Float]) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func put<T: FixedWidthInteger>(_ x: T) {
            withUnsafeBytes(of: x.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: "RIFF".utf8); put(36 + bytes)
        data.append(contentsOf: "WAVEfmt ".utf8); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(16_000)); put(UInt32(32_000)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: "data".utf8); put(bytes)
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32767) }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

/// 30 ms frames with 180 ms preroll, an endpoint after 450 ms of silence and
/// a maximum turn length of 5.4 s so a long monologue still yields captions.
final class LivePhraseDetector {
    private var tail: [Float] = []
    private var phrase: [Float] = []
    private var voiced = 0, quiet = 0
    private var floorDB: Float = -65
    private let source = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    private lazy var converter = AVAudioConverter(from: source, to: target)

    private func resample(_ samples: [Float]) -> [Float] {
        guard let converter,
              let src = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
              let dst = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(samples.count / 3 + 128))
        else { return [] }
        src.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer {
            src.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count)
        }
        var sent = false
        converter.convert(to: dst, error: nil) { _, flag in
            if sent { flag.pointee = .noDataNow; return nil }
            sent = true
            flag.pointee = .haveData
            return src
        }
        return Array(UnsafeBufferPointer(start: dst.floatChannelData![0], count: Int(dst.frameLength)))
    }

    func consume(_ samples: [Float], rate: Int, emit: ([Float]) -> Void) {
        tail.append(contentsOf: rate == 48_000 ? resample(samples) : samples)
        var offset = 0
        while offset + 480 <= tail.count {
            let frame = tail[offset..<(offset + 480)]
            offset += 480
            let power = frame.reduce(Float.zero) { $0 + $1 * $1 } / 480
            let db = 10 * log10(max(power, 1e-10))
            let speech = db > min(-40, max(-55, floorDB + 10))
            if !speech { floorDB += 0.05 * (db - floorDB) }
            phrase.append(contentsOf: frame)
            if speech {
                voiced += 1
                quiet = 0
            } else if voiced == 0 {
                if phrase.count > 6 * 480 { phrase.removeFirst(480) }
                continue
            } else {
                quiet += 1
            }
            if quiet >= 15 || phrase.count >= 180 * 480 {
                if voiced >= 7 {
                    if phrase.count < 17_600 {
                        phrase.append(contentsOf: repeatElement(0, count: 17_600 - phrase.count))
                    }
                    emit(phrase)
                }
                phrase = []
                voiced = 0
                quiet = 0
            }
        }
        tail.removeFirst(offset)
    }
}
