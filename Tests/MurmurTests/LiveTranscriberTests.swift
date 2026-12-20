import AVFoundation
import XCTest
@testable import murmur

final class LiveTranscriberTests: XCTestCase {
    private func tone(_ count: Int) -> [Float] {
        (0..<count).map { 0.2 * sin(Float($0) * 0.1) }
    }

    func testEndpointAcrossUnevenBuffersRejectsClicksAndSilence() {
        let detector = LivePhraseDetector()
        let silence = [Float](repeating: 0, count: 16_000)
        var phrases = [[Float]]()
        func push(_ samples: [Float]) {
            for i in stride(from: 0, to: samples.count, by: 457) {
                detector.consume(Array(samples[i..<min(samples.count, i + 457)]), rate: 16_000) {
                    phrases.append($0)
                }
            }
        }
        push(silence + tone(960) + silence)
        XCTAssertTrue(phrases.isEmpty)
        push(tone(12_800))
        push(Array(silence.prefix(3_200)))
        XCTAssertTrue(phrases.isEmpty)
        push(silence)
        XCTAssertEqual(phrases.count, 1)
        XCTAssertGreaterThan(phrases.first?.count ?? 0, 12_800)
    }

    func testContinuousSpeechIsBoundedAndResampled() {
        let detector = LivePhraseDetector()
        var lengths: [Int] = []
        let chunk = tone(4_800)
        for _ in 0..<112 {
            detector.consume(chunk, rate: 48_000) { lengths.append($0.count) }
        }
        XCTAssertEqual(lengths, [86_400, 86_400])
    }

    @MainActor
    func testRussianWhisperReplayBothTracksAndStop() async throws {
        let settings = AppSettings.shared
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: NSString(string: settings.whisperPath).expandingTildeInPath),
              fm.isReadableFile(atPath: NSString(string: settings.whisperModel).expandingTildeInPath),
              ["ru", "auto"].contains(settings.language) else {
            throw XCTSkip("Requires local whisper-cli and multilingual Whisper configured for ru or auto")
        }
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let fixture = dir.appendingPathComponent("speech.aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Milena", "-o", fixture.path, "Когда у нас следующая встреча?"]
        try say.run()
        say.waitUntilExit()
        guard say.terminationStatus == 0 else { throw XCTSkip("Russian voice Milena unavailable") }
        let samples = try TranscriptionPipeline.loadMono16k(fixture) + Array(repeating: Float.zero, count: 10_000)
        try fm.removeItem(at: fixture)
        let transcriber = LiveTranscriber()
        defer { transcriber.stop() }
        let done = expectation(description: "Both speaker tracks recognized")
        done.expectedFulfillmentCount = 2
        var tracks = Set<Bool>()
        transcriber.start(onText: { system, text in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(text.lowercased().contains("когда"), text)
            XCTAssertTrue(text.lowercased().contains("встреч"), text)
            XCTAssertTrue(tracks.insert(system).inserted)
            done.fulfill()
        }, onStatus: { _ in XCTAssertTrue(Thread.isMainThread) })
        transcriber.feedPCM(samples, isSystem: true)
        transcriber.feedPCM(samples, isSystem: false)
        await fulfillment(of: [done], timeout: 20)
        XCTAssertEqual(tracks, [true, false])
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: dir.path).isEmpty)
    }
    func testQueueKeepsThreeTurnsPerSpeakerInOrder() {
        var queue = LivePhraseQueue()
        XCTAssertFalse(queue.enqueue([1], system: true))
        XCTAssertFalse(queue.enqueue([2], system: false))
        XCTAssertFalse(queue.enqueue([3], system: true))
        XCTAssertFalse(queue.enqueue([4], system: true))
        XCTAssertTrue(queue.enqueue([5], system: true))
        XCTAssertEqual((0..<4).compactMap { _ in queue.dequeue()?.1.first }, [2, 3, 4, 5])
        XCTAssertNil(queue.dequeue())
    }

    private func testCLI(_ script: String) throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("fake-whisper")
        try ("#!/bin/sh\n" + script).write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    @MainActor
    func testWriterRejectsStaleAndPausedAudioThenAcceptsStereoAfterResume() async throws {
        let cli = try testCLI("cat >/dev/null\necho recognized")
        let live = LiveTranscriber.shared
        let writer = try AudioFileWriter(url: cli.deletingLastPathComponent().appendingPathComponent("test.aac"),
                                         sampleRate: 48_000, channels: 2, label: "system", startedAt: Date())
        defer { live.stop(); writer.close() }
        func speech() throws -> AVAudioPCMBuffer {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: writer.format, frameCapacity: 52_800))
            buffer.frameLength = 52_800
            buffer.zero()
            // Right channel only: copying just channel 0 would lose the phrase.
            let samples = tone(24_000)
            samples.withUnsafeBufferPointer {
                buffer.floatChannelData![1].update(from: $0.baseAddress!, count: $0.count)
            }
            return buffer
        }
        let stale = hostNow() - 1
        let done = expectation(description: "Only the resumed system turn reaches Whisper")
        var count = 0
        live.start(cli: cli.path, model: cli.path, language: "ru", onText: { system, _ in
            XCTAssertTrue(system)
            count += 1
            done.fulfill()
        }, onStatus: { _ in })
        live.capture(try speech(), isSystem: false, arrivalHostTime: stale)
        writer.setPaused(true, at: hostNow())
        let muted = try speech()
        writer.write(muted)
        XCTAssertGreaterThan(writer.writtenFrames, 0)
        XCTAssertTrue(UnsafeBufferPointer(start: muted.floatChannelData![1], count: 52_800).allSatisfy { $0 == 0 })
        writer.setPaused(false, at: hostNow())
        // No trusted capture stamp until the grace interval expires.
        try await Task.sleep(nanoseconds: 550_000_000)
        XCTAssertEqual(count, 0)
        writer.write(try speech(), arrivedAt: Date().addingTimeInterval(-3600))
        await fulfillment(of: [done], timeout: 3)
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testStopTerminatesRunningProcessWithoutLateCallbacks() async throws {
        let cli = try testCLI("cat >/dev/null\necho $$ > \"$0.pid\"\nexec /bin/sleep 10")
        let live = LiveTranscriber()
        defer { live.stop() }
        var events = [String]()
        live.start(cli: cli.path, model: cli.path, language: "ru",
                   onText: { _, text in events.append(text) }, onStatus: { events.append($0) })
        events.removeAll() // initial listening status
        live.feedPCM(tone(12_800) + Array(repeating: 0, count: 10_000), isSystem: true)
        let marker = cli.appendingPathExtension("pid")
        var child: Int32?
        for _ in 0..<150 {
            if let text = try? String(contentsOf: marker, encoding: .utf8),
               let id = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                child = id
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let pid = try XCTUnwrap(child)
        XCTAssertEqual(kill(pid, 0), 0)
        live.stop()
        for _ in 0..<100 {
            if kill(pid, 0) != 0 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotEqual(kill(pid, 0), 0)
        await Task.yield()
        XCTAssertTrue(events.isEmpty)
    }
}
