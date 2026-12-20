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
        transcriber.start(onText: { _, _ in XCTFail("Stale callback after stop") }, onStatus: { _ in })
        transcriber.feedPCM(samples, isSystem: true)
        try await Task.sleep(nanoseconds: 80_000_000)
        transcriber.stop()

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
}
