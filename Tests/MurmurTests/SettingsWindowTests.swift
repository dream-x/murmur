import XCTest
@testable import murmur

final class IgnoreListTests: XCTestCase {
    func testSplitsOnCommas() {
        XCTAssertEqual(AppSettings.parseIgnoreList("com.pais.handy, com.apple.replayd ,,"), ["com.pais.handy", "com.apple.replayd"])
    }

    /// The settings field wraps, so a list may come with line breaks in it.
    func testSplitsOnLineBreaks() {
        XCTAssertEqual(AppSettings.parseIgnoreList("com.pais.handy,\ncom.apple.replayd\ncom.openai.codex\n"),
                       ["com.pais.handy", "com.apple.replayd", "com.openai.codex"])
    }
}
