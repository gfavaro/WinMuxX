@testable import AppBundle
import Common
import XCTest

@MainActor
final class ScratchpadCommandTest: XCTestCase {
    func testMenuAndBindingCommandsParse() throws {
        for action in ScratchpadCmdArgs.Action.allCases {
            let command = try XCTUnwrap(parseCommand("scratchpad \(action.rawValue)").cmdOrNil as? ScratchpadCommand)
            XCTAssertEqual(command.args.action.val.rawValue, action.rawValue)
        }
        XCTAssertNotNil(parseCommand("scratchpad").errorOrNil)
        XCTAssertNotNil(parseCommand("scratchpad invalid").errorOrNil)
        XCTAssertNotNil(parseCommand("scratchpad toggle --window-id 42").errorOrNil)
        XCTAssertNotNil(parseCommand("scratchpad return --window-id 42").errorOrNil)
    }
}
