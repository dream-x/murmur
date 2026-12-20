import XCTest
@testable import murmur

final class LivePipelineTests: XCTestCase {
    // Opt in explicitly because this calls a real Codex account with synthetic dialogue.
    @MainActor
    func testSyntheticCall() async throws {
        guard ProcessInfo.processInfo.environment["MURMUR_TEST_CODEX"] == "1" else {
            throw XCTSkip("Set MURMUR_TEST_CODEX=1 to run local speech → Codex")
        }
        let audio = LiveTranscriber()
        let name = "MurmurTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { preferences.removePersistentDomain(forName: name) }
        let panel = LivePanel(preferences: preferences)
        panel.automatic = true
        panel.model = "gpt-6.2-sol"
        defer { audio.stop(); panel.reset() }
        func synth(_ text: String) throws -> [Float] {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".aiff")
            defer { try? FileManager.default.removeItem(at:path) }
            let p = Process()
            p.executableURL = URL(fileURLWithPath:"/usr/bin/say")
            p.arguments = ["-v","Milena","-o",path.path,text]
            try p.run()
            p.waitUntilExit()
            return try TranscriptionPipeline.loadMono16k(path)
        }
        let dialogue = try ["Следующая встреча в пятницу в три часа дня.", "Когда у нас следующая встреча?"].map(synth)
        audio.start(onText:{ system,text in
            print("Synthetic:",system,text)
            panel.hear(system,text)
        },onStatus:{_ in})
        var ended = Date()
        for (index,speech) in dialogue.enumerated() {
            let samples = speech + [Float](repeating:0,count:12_800)
            for i in stride(from:0,to:samples.count,by:800) {
                audio.feedPCM(Array(samples[i..<min(i+800,samples.count)]),isSystem:index==1)
                if i < speech.count { ended = Date() }
                try await Task.sleep(nanoseconds:50_000_000)
            }
        }
        for _ in 0..<250 {
            if !panel.answer.isEmpty { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        print("Synthetic reply:",panel.answer,"model:",panel.elapsed,"after speech file:",Date().timeIntervalSince(ended))
        XCTAssertTrue(panel.answer.lowercased().contains("пятниц"))
        XCTAssertFalse(panel.answer.contains("?"))
        panel.reset(reuseProcess: true)
        panel.hear(false, "Перенесли встречу на пятницу.")
        panel.hear(true, "Когда в итоге встреча?")
        for _ in 0..<220 {
            if !panel.busy { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        XCTAssertTrue(panel.answer.lowercased().contains("пятниц"), panel.elapsed)
        panel.hear(true, "Спасибо, с этим понятно.")
        XCTAssertFalse(panel.busy)
        XCTAssertTrue(panel.answer.isEmpty)
    }
}
