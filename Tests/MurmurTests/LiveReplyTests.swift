import XCTest
@testable import murmur

final class LiveReplyTests: XCTestCase {
    func testMissingPunctuation() {
        XCTAssertTrue(LiveReply.question("Когда у нас созвон."))
        XCTAssertTrue(LiveReply.question("Релиз завтра?"))
        XCTAssertFalse(LiveReply.question("Спасибо, с этим понятно."))
    }
    func testOneShot() {
        XCTAssertEqual(LiveReply.clean("Подскажите сумму?"), "")
        XCTAssertEqual(LiveReply.clean("—"), "")
        XCTAssertEqual(LiveReply.clean("В пятницу.\nВторой вариант"), "В пятницу.")
    }
}
