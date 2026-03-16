import XCTest
@testable import SelfAudition

final class SelfAuditionTests: XCTestCase {
    func testLineMatcherReturnsHighScoreForNearMatch() {
        let expected = "I didn't call you because I was scared"
        let transcript = "I didnt call you because I was scared"

        let score = LineMatcher.score(expected: expected, transcript: transcript)

        XCTAssertGreaterThan(score, 0.75)
    }

    func testParserReadsMinimalHeaderCSVScript() throws {
        let csv = """
        character,text,cue,pre_delay_ms,post_delay_ms
        SAM,Hello there,auto,0,100
        READER,Hi Sam,auto,0,0
        """

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("sample-script.csv")
        try csv.write(to: tempURL, atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let script = try ScriptParser().parse(url: tempURL)

        XCTAssertEqual(script.lines.count, 2)
        XCTAssertEqual(script.characters, ["SAM", "READER"])
        XCTAssertEqual(script.lines[0].character, "SAM")
    }

    func testParserReadsHeaderlessCSVScript() throws {
        let csv = """
        Sam,Hello there
        Reader,Hi Sam
        """

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("headerless-script.csv")
        try csv.write(to: tempURL, atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let script = try ScriptParser().parse(url: tempURL)

        XCTAssertEqual(script.lines.count, 2)
        XCTAssertEqual(script.characters, ["SAM", "READER"])
        XCTAssertEqual(script.lines[0].text, "Hello there")
    }
}
