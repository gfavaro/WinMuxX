@testable import AppBundle
import Common
import XCTest

@MainActor
final class WorkspaceSidebarCrossProjectSearchTest: XCTestCase {
    // A search with no matches on the current page used to dead-end at
    // "No matches" even when another project had matches. The empty page now
    // offers "Show in <Project>", backed by this lookup.
    func testFirstOtherProjectWithMatchesInSidebarOrder() {
        let alpha = WorkspaceSidebarProjectViewModel(id: "alpha", displayName: "Alpha", colorHex: nil)
        let beta = WorkspaceSidebarProjectViewModel(id: "beta", displayName: "Beta", colorHex: nil)
        let gamma = WorkspaceSidebarProjectViewModel(id: "gamma", displayName: "Gamma", colorHex: nil)
        let projects = [alpha, beta, gamma]
        let match = makeWorkspace(named: "match")
        let filtered: [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]] = [
            "alpha": [], "beta": [match], "gamma": [match],
        ]
        XCTAssertEqual(
            workspaceSidebarFirstProjectWithSearchMatches(
                filteredWorkspacesByProject: filtered, projects: projects, excluding: "alpha")?.displayName,
            "Beta")
        // Excluding the project that has the first match falls through to the next.
        XCTAssertEqual(
            workspaceSidebarFirstProjectWithSearchMatches(
                filteredWorkspacesByProject: filtered, projects: projects, excluding: "beta")?.displayName,
            "Gamma")
    }

    func testNoOtherProjectWithMatchesReturnsNil() {
        let alpha = WorkspaceSidebarProjectViewModel(id: "alpha", displayName: "Alpha", colorHex: nil)
        let beta = WorkspaceSidebarProjectViewModel(id: "beta", displayName: "Beta", colorHex: nil)
        let filtered: [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]] = ["alpha": [], "beta": []]
        XCTAssertNil(workspaceSidebarFirstProjectWithSearchMatches(
            filteredWorkspacesByProject: filtered, projects: [alpha, beta], excluding: "alpha"))
        // Matches only in the excluded project: still nil.
        let onlyExcluded: [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]] = [
            "alpha": [makeWorkspace(named: "match")], "beta": [],
        ]
        XCTAssertNil(workspaceSidebarFirstProjectWithSearchMatches(
            filteredWorkspacesByProject: onlyExcluded, projects: [alpha, beta], excluding: "alpha"))
    }

    private func makeWorkspace(named name: String) -> WorkspaceSidebarWorkspaceViewModel {
        WorkspaceSidebarWorkspaceViewModel(
            name: name, projectId: workspaceProjectDefaultId, displayName: name,
            sidebarLabel: "", isGeneratedName: false,
            monitorScopeId: workspaceSidebarDefaultScopeId, monitorName: nil,
            isFocused: false, isVisible: true, items: [])
    }
}
