import Foundation

func workspaceSidebarFilteredWorkspacesByProject(
    _ workspacesByProject: [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]],
    projects: [WorkspaceSidebarProjectViewModel],
    query: String,
) -> [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]] {
    let terms = workspaceSidebarSearchTerms(query)
    guard !terms.isEmpty else { return workspacesByProject }
    let projectNamesById = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.displayName) })

    return workspacesByProject.mapValues { workspaces in
        workspaces.compactMap { workspace in
            workspaceSidebarFilteredWorkspace(
                workspace,
                projectName: projectNamesById[workspace.projectId],
                terms: terms,
            )
        }
    }
}

/// Whitespace-only queries do not filter, so they never produce an empty result.
func workspaceSidebarShowsNoSearchMatches(query: String, pageWorkspaces: [WorkspaceSidebarWorkspaceViewModel]) -> Bool {
    pageWorkspaces.isEmpty && !workspaceSidebarSearchTerms(query).isEmpty
}

/// The first project (in sidebar order) other than `excludedProjectId` that
/// has search matches, so an empty page can offer to jump to where the
/// matches actually are instead of dead-ending at "No matches".
func workspaceSidebarFirstProjectWithSearchMatches(
    filteredWorkspacesByProject: [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]],
    projects: [WorkspaceSidebarProjectViewModel],
    excluding excludedProjectId: WorkspaceProjectId,
) -> WorkspaceSidebarProjectViewModel? {
    projects.first { $0.id != excludedProjectId && !(filteredWorkspacesByProject[$0.id] ?? []).isEmpty }
}

private func workspaceSidebarFilteredWorkspace(
    _ workspace: WorkspaceSidebarWorkspaceViewModel,
    projectName: String?,
    terms: [String],
) -> WorkspaceSidebarWorkspaceViewModel? {
    let matchingItems = workspace.items.compactMap { item in
        workspaceSidebarSearchResultItem(item, workspace: workspace, projectName: projectName, terms: terms)
    }
    if !matchingItems.isEmpty {
        return WorkspaceSidebarWorkspaceViewModel(
            name: workspace.name,
            projectId: workspace.projectId,
            displayName: workspace.displayName,
            sidebarLabel: workspace.sidebarLabel,
            isGeneratedName: workspace.isGeneratedName,
            monitorScopeId: workspace.monitorScopeId,
            monitorName: workspace.monitorName,
            isFocused: workspace.isFocused,
            isVisible: workspace.isVisible,
            items: matchingItems,
        )
    }
    if workspaceSidebarWorkspaceMatchesSearch(workspace, projectName: projectName, terms: terms) {
        return workspace
    }
    return nil
}

func workspaceSidebarSearchTerms(_ query: String) -> [String] {
    query
        .split(whereSeparator: { $0.isWhitespace })
        .map { String($0).localizedLowercase }
        .filter { !$0.isEmpty }
}

/// Splits `text` into plain and highlighted runs for the given search terms
/// (case-insensitive; overlapping matches merged). With no terms or no match,
/// the whole string is one plain run. Used to bold the matched parts of
/// workspace and window titles while a sidebar search is active.
func workspaceSidebarSearchHighlightRuns(_ text: String, terms: [String]) -> [(text: String, isHighlighted: Bool)] {
    guard !text.isEmpty, !terms.isEmpty else { return text.isEmpty ? [] : [(text, false)] }
    let nsText = text as NSString
    var ranges: [NSRange] = []
    for term in terms where !term.isEmpty {
        var searchRange = NSRange(location: 0, length: nsText.length)
        while searchRange.location < nsText.length {
            let found = nsText.range(of: term, options: [.caseInsensitive], range: searchRange)
            guard found.location != NSNotFound else { break }
            ranges.append(found)
            let nextLocation = found.location + max(found.length, 1)
            guard nextLocation <= nsText.length else { break }
            searchRange = NSRange(location: nextLocation, length: nsText.length - nextLocation)
        }
    }
    guard !ranges.isEmpty else { return [(text, false)] }
    ranges.sort { $0.location < $1.location }
    var merged: [NSRange] = []
    for range in ranges {
        if let last = merged.last, range.location <= last.location + last.length {
            let end = max(last.location + last.length, range.location + range.length)
            merged[merged.count - 1] = NSRange(location: last.location, length: end - last.location)
        } else {
            merged.append(range)
        }
    }
    var runs: [(text: String, isHighlighted: Bool)] = []
    var cursor = 0
    for range in merged {
        if range.location > cursor {
            runs.append((nsText.substring(with: NSRange(location: cursor, length: range.location - cursor)), false))
        }
        runs.append((nsText.substring(with: range), true))
        cursor = range.location + range.length
    }
    if cursor < nsText.length {
        runs.append((nsText.substring(with: NSRange(location: cursor, length: nsText.length - cursor)), false))
    }
    return runs
}

private func workspaceSidebarSearchResultItem(
    _ item: WorkspaceSidebarItemViewModel,
    workspace: WorkspaceSidebarWorkspaceViewModel,
    projectName: String?,
    terms: [String],
) -> WorkspaceSidebarItemViewModel? {
    switch item.kind {
        case .window(let window):
            if workspaceSidebarSearchTextMatches(
                [
                    window.title,
                    window.appName,
                    window.appBundleId,
                    window.appBundlePath,
                    workspace.displayName,
                    workspace.name,
                    projectName,
                ],
                terms: terms,
            ) {
                return item
            }
            return nil
        case .tabGroup(let group):
            let matchingTabs = group.tabs.filter { tab in
                workspaceSidebarSearchTextMatches(
                    [tab.title, tab.appName, tab.appBundleId, tab.appBundlePath, workspace.displayName, workspace.name, projectName],
                    terms: terms,
                )
            }
            guard !matchingTabs.isEmpty || workspaceSidebarSearchTextMatches(
                [
                    group.title,
                    workspace.displayName,
                    workspace.name,
                    projectName,
                ],
                terms: terms,
            ) else {
                return nil
            }
            return WorkspaceSidebarItemViewModel(kind: .tabGroup(WorkspaceSidebarTabGroupViewModel(
                representativeWindowId: group.representativeWindowId,
                workspaceName: group.workspaceName,
                title: group.title,
                windowCount: group.windowCount,
                isFocused: group.isFocused,
                tabs: group.tabs,
                searchVisibleTabs: matchingTabs,
            )))
    }
}

private func workspaceSidebarWorkspaceMatchesSearch(
    _ workspace: WorkspaceSidebarWorkspaceViewModel,
    projectName: String?,
    terms: [String],
) -> Bool {
    workspaceSidebarSearchTextMatches(
        [
            workspace.displayName,
            workspace.sidebarLabel,
            workspace.name,
            workspace.monitorName,
            projectName,
        ],
        terms: terms,
    )
}

private func workspaceSidebarSearchTextMatches(_ values: [String?], terms: [String]) -> Bool {
    let searchableText = values
        .compactMap { $0?.localizedLowercase }
        .joined(separator: " ")
    return terms.allSatisfy { searchableText.contains($0) }
}
