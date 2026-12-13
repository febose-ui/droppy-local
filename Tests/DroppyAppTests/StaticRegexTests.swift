import XCTest
@testable import DroppyApp

final class StaticRegexTests: XCTestCase {
    private func assertMatch(_ regex: NSRegularExpression, _ positive: String, _ negative: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(StaticRegexes.matches(regex, positive), "expected positive match: \(positive)", file: file, line: line)
        XCTAssertFalse(StaticRegexes.matches(regex, negative), "expected negative non-match: \(negative)", file: file, line: line)
    }

    func testEveryStaticRegexCompilesAndHasPositiveAndNegativeSample() {
        assertMatch(StaticRegexes.noteTagStrip, "ship #release soon", "no tag here")
        assertMatch(StaticRegexes.noteTagCapture, "ship #release soon", "no tag here")
        assertMatch(StaticRegexes.checklistLine, "- [x] Finish migration", "plain row")
        assertMatch(StaticRegexes.emailAddress, "write ops@example.com", "not an address")
        assertMatch(StaticRegexes.jsonWebToken, "aaaaaaaaaa.bbbbbbbbbb.ccccc", "short.token")
        assertMatch(StaticRegexes.secretPrefix, "token sk-testabcdef", "ordinary words")
        assertMatch(StaticRegexes.classCodeSuffix, "Geography (11R/Geog-A/S)", "Geography")
        assertMatch(StaticRegexes.gitCommitHash, "[main 1a2b3c4] Fix checkout", "[main] no hash")
        assertMatch(StaticRegexes.shellPrefix, "/bin/zsh -lc echo hi", "echo hi")
        assertMatch(StaticRegexes.agentSubcommand, "swift:test", "Not A Command")
        assertMatch(StaticRegexes.trailingPathComponent, "/tmp/work/file.txt", "file.txt")
        assertMatch(StaticRegexes.noteInDuration, "call in 2h", "call later")
        assertMatch(StaticRegexes.noteRelativeWord, "call tomorrow", "call eventually")
        assertMatch(StaticRegexes.noteWeekday, "due next monday", "due someday")
        assertMatch(StaticRegexes.noteDayMonth, "due 20 nov", "due month end")
        assertMatch(StaticRegexes.noteMonthDay, "due nov 20", "due month end")
        assertMatch(StaticRegexes.noteAMPMTime, "at 5:30pm", "at half five")
        assertMatch(StaticRegexes.noteMilitaryTime, "at 17:30", "at 25:99")
        assertMatch(StaticRegexes.noteAtHour, "at 7", "at 7pm")
        assertMatch(StaticRegexes.noteNoonMidnight, "at noon", "at night")
        assertMatch(StaticRegexes.codeFence, "```\ncode\n```", "plain text")
        assertMatch(StaticRegexes.markdownNoise, "`code`", "plain")
        assertMatch(StaticRegexes.repeatedWhitespace, "two  spaces", "")
        assertMatch(StaticRegexes.xmlTag, "<note>hello</note>", "<note>hello")
        assertMatch(StaticRegexes.imageAttachment, "[Image screenshot]", "[ordinary]")
        assertMatch(StaticRegexes.htmlScriptTag, "<script>alert(1)</script>", "<p>safe</p>")
        assertMatch(StaticRegexes.htmlRemoteImage, #"<img src="https://example.com/x.png">"#, #"<img src="local.png">"#)
    }

    @MainActor
    func testGitCommitRegexTableCoversBothAgentReaders() {
        let cases: [(String, Bool)] = [
            ("git commit", true),
            ("git commit -m initial", true),
            ("git -C /tmp/repo commit", true),
            ("echo hi && git commit --amend", true),
            ("echo hi; git -C /tmp/repo commit -m x", true),
            ("git commit-tree HEAD", false),
            ("echo git commit", false),
            ("printf 'git commit'", false),
            ("git committed", false),
        ]
        for (command, expected) in cases {
            XCTAssertEqual(StaticRegexes.matches(StaticRegexes.gitCommitCommand, command), expected, command)
            XCTAssertEqual(LapBuilder.isCommit(command), expected, "LapBuilder \(command)")
            XCTAssertEqual(AgentHub.isCommit(command), expected, "AgentHub \(command)")
        }
    }
}
