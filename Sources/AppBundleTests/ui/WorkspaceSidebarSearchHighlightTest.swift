@testable import AppBundle
import Foundation
import XCTest

final class WorkspaceSidebarSearchHighlightTest: XCTestCase {
    private func runs(_ text: String, _ terms: [String]) -> [(String, Bool)] {
        workspaceSidebarSearchHighlightRuns(text, terms: terms).map { ($0.text, $0.isHighlighted) }
    }

    func testNoTermsOrNoMatchIsOnePlainRun() {
        XCTAssertEqual(runs("Remote", []).map { [$0.0, "\($0.1)"] }, [["Remote", "false"]])
        XCTAssertEqual(runs("Remote", ["zzz"]).map { [$0.0, "\($0.1)"] }, [["Remote", "false"]])
        XCTAssertEqual(runs("", ["x"]).count, 0)
    }

    func testCaseInsensitiveMatchSplitsRuns() {
        XCTAssertEqual(runs("My Remote FS", ["remote"]).map { [$0.0, "\($0.1)"] },
            [["My ", "false"], ["Remote", "true"], [" FS", "false"]])
    }

    func testMultipleTermsAndRepeatedMatches() {
        XCTAssertEqual(runs("foo bar foo", ["foo", "bar"]).map { [$0.0, "\($0.1)"] },
            [["foo", "true"], [" ", "false"], ["bar", "true"], [" ", "false"], ["foo", "true"]])
    }

    func testOverlappingMatchesMerge() {
        XCTAssertEqual(runs("abcdef", ["bcd", "cde"]).map { [$0.0, "\($0.1)"] },
            [["a", "false"], ["bcde", "true"], ["f", "false"]])
    }

    func testMatchAtBoundaries() {
        XCTAssertEqual(runs("remote", ["remote"]).map { [$0.0, "\($0.1)"] }, [["remote", "true"]])
        XCTAssertEqual(runs("remote", ["rem", "ote"]).map { [$0.0, "\($0.1)"] }, [["remote", "true"]])
    }

    func testSearchTermsSplitAndLowercase() {
        XCTAssertEqual(workspaceSidebarSearchTerms("  Foo\tBAR  baz "), ["foo", "bar", "baz"])
        XCTAssertEqual(workspaceSidebarSearchTerms("   "), [])
    }
}
