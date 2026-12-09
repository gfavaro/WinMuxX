import Common
import XCTest

final class GenerationTest: XCTestCase {
    func testCounterAdvancesAndOnlyCurrentIsCurrent() {
        var counter = GenerationCounter()
        XCTAssertEqual(counter.current, Generation.initial)
        XCTAssertTrue(counter.isCurrent(.initial))

        let first = counter.advance()
        XCTAssertEqual(first.raw, 1)
        XCTAssertTrue(counter.isCurrent(first))
        XCTAssertFalse(counter.isCurrent(.initial))

        let second = counter.advance()
        XCTAssertEqual(second.raw, 2)
        XCTAssertFalse(counter.isCurrent(first))
        XCTAssertTrue(counter.isCurrent(second))
    }

    func testCounterStartingAtAndWrappingAtMax() {
        var counter = GenerationCounter(startingAt: Generation(raw: .max))
        let wrapped = counter.advance()
        XCTAssertEqual(wrapped, Generation.initial)
        XCTAssertTrue(counter.isCurrent(wrapped))
    }

    func testGenerationOrderingAndLiteral() {
        let literal: Generation = 4
        XCTAssertEqual(literal.raw, 4)
        XCTAssertLessThan(Generation(raw: 1), literal)
        XCTAssertGreaterThan(Generation(raw: 5), literal)
        XCTAssertEqual(literal.description, "4")
    }
}
