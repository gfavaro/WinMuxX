@testable import AppBundle
import XCTest

/// Pair the legacy workspace fixture replacement even when a test throws.
/// This provides cleanup, not parallel isolation.
@MainActor
class WorkspaceTestCase: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        invalidateAutomaticDisplayIndicesCache()
        setUpWorkspacesForTests()
    }

    override func tearDown() async throws {
        invalidateAutomaticDisplayIndicesCache()
        setUpWorkspacesForTests()
        try await super.tearDown()
    }
}
