import AppKit
import Common
import SwiftUI

extension WorkspaceSidebarView {
    /// One-time coach mark for the invisible auto-hide edge.
    func showSidebarEdgeHintIfNeeded() {
        guard config.workspaceSidebar.autoHide,
              !UserDefaults.standard.bool(forKey: "sidebar.edgeHint.shown.v1") else { return }
        UserDefaults.standard.set(true, forKey: "sidebar.edgeHint.shown.v1")
        NoticePanel.shared.show(title: "Sidebar",
                                body: "Hover the screen edge to open workspaces. Drag headers to reorder them.",
                                seconds: 5)
    }

    func beginProjectRename(_ project: WorkspaceSidebarProjectViewModel) {
        debugLog(.sidebarRename, "beginProjectRename project=\(project.id.rawValue) displayName=\(project.displayName) active=\(snapshot.activeProjectId.rawValue) visibleWidth=\(snapshot.visibleWidth)")
        finishSidebarSearch(clearText: false)
        if project.id != snapshot.activeProjectId {
            browseMode = .split(otherProjectId: project.id)
        }
        renamingProjectId = project.id
        renamingProjectText = project.displayName
        isProjectMenuOpen = false
        currentPanel()?.prepareForInlineTextEditing()
    }

    func finishProjectRename(cancelled: Bool = false) {
        guard let projectId = renamingProjectId else { return }
        let displayName = renamingProjectText.trimmingCharacters(in: .whitespacesAndNewlines)
        debugLog(.sidebarRename, "finishProjectRename project=\(projectId.rawValue) cancelled=\(cancelled) raw=\(renamingProjectText) trimmed=\(displayName)")
        guard !cancelled else {
            renamingProjectId = nil
            renamingProjectText = ""
            currentPanel()?.endInlineTextEditing()
            return
        }
        guard !displayName.isEmpty else {
            NoticePanel.shared.show(title: "Name can't be empty", body: "Type a name, or press Escape to cancel.", seconds: 2.5)
            return
        }
        renamingProjectId = nil
        renamingProjectText = ""
        currentPanel()?.endInlineTextEditing()
        actions.send(.renameProject(projectId, displayName: displayName))
    }

    func beginWorkspaceRename(_ workspace: WorkspaceSidebarWorkspaceViewModel) {
        debugLog(.sidebarRename, "beginWorkspaceRename workspace=\(workspace.name) displayName=\(workspace.displayName) targetScope=\(snapshot.targetMonitorScopeId) activeProject=\(snapshot.activeProjectId.rawValue) visibleWidth=\(snapshot.visibleWidth)")
        finishSidebarSearch(clearText: false)
        finishProjectRename(cancelled: true)
        renamingWorkspaceName = workspace.name
        renamingWorkspaceText = workspace.displayName
        currentPanel()?.prepareForInlineTextEditing()
    }

    func finishWorkspaceRename(cancelled: Bool = false) {
        guard let workspaceName = renamingWorkspaceName else { return }
        let displayName = renamingWorkspaceText.trimmingCharacters(in: .whitespacesAndNewlines)
        debugLog(.sidebarRename, "finishWorkspaceRename workspace=\(workspaceName) cancelled=\(cancelled) raw=\(renamingWorkspaceText) trimmed=\(displayName) targetScope=\(snapshot.targetMonitorScopeId)")
        guard !cancelled else {
            renamingWorkspaceName = nil
            renamingWorkspaceText = ""
            currentPanel()?.endInlineTextEditing()
            return
        }
        // Clearing the field removes the label (back to the positional name).
        guard !displayName.isEmpty else {
            renamingWorkspaceName = nil
            renamingWorkspaceText = ""
            currentPanel()?.endInlineTextEditing()
            actions.send(.resetWorkspaceLabel(workspaceName))
            return
        }
        renamingWorkspaceName = nil
        renamingWorkspaceText = ""
        currentPanel()?.endInlineTextEditing()
        actions.send(.renameWorkspace(workspaceName, displayName: displayName))
    }

    func currentPanel() -> WorkspaceSidebarPanel? {
        WorkspaceSidebarPanel.panel(for: snapshot.targetMonitorScopeId)
    }

    func setQuickSettingsVisible(_ visible: Bool) {
        guard visible != showsQuickSettings || visible else { return }
        showsQuickSettings = visible
        if visible {
            currentPanel()?.beginInlineTextEditing(
                locksExpansion: true,
                cancelsOnPointerExit: false,
                activatesWindow: false,
                onCancel: { showsQuickSettings = false },
                onKeyDown: { key in
                    if case .cancel = key {
                        showsQuickSettings = false
                        currentPanel()?.endInlineTextEditing()
                    }
                },
            )
        } else {
            currentPanel()?.endInlineTextEditing()
        }
    }

    func beginSidebarSearchIfNeeded(panel: WorkspaceSidebarPanel? = nil) {
        guard !showsQuickSettings, renamingProjectId == nil, renamingWorkspaceName == nil, !isSearchEditing else { return }
        guard snapshot.visibleWidth > snapshot.configuration.collapsedWidth + 0.5 || isSidebarExpanding else { return }
        let editingPanel = panel ?? currentPanel() ?? WorkspaceSidebarPanel.shared
        adoptCommandSidebarSearchIfNeeded(panel: editingPanel)
    }

    func adoptCommandSidebarSearchIfNeeded(panel editingPanel: WorkspaceSidebarPanel) {
        guard !showsQuickSettings, renamingProjectId == nil, renamingWorkspaceName == nil else { return }
        let startsEditing = !isSearchEditing || searchEditingPanel !== editingPanel
        if startsEditing {
            isSearchEditing = true
            searchEditingPanel = editingPanel
            selectFirstSearchTarget()
        }
        let locksExpansion = editingPanel.commandExpansionLocksCollapse || editingPanel.shouldLockNextSidebarSearchExpansion
        searchUsesNativeEditor = searchUsesNativeEditor || locksExpansion
        editingPanel.shouldLockNextSidebarSearchExpansion = false
        if startsEditing {
            editingPanel.beginInlineTextEditing(
                locksExpansion: locksExpansion,
                cancelsOnPointerExit: false,
                activatesWindow: searchUsesNativeEditor,
                onCancel: {
                    finishSidebarSearch(clearText: true)
                },
                onKeyDown: { key in
                    handleSidebarSearchKey(key)
                },
            )
        }
        let bufferedKeys = editingPanel.bufferedCommandSidebarSearchKeys
        editingPanel.bufferedCommandSidebarSearchKeys = []
        for key in bufferedKeys {
            handleSidebarSearchKey(key)
        }
    }

    func finishSidebarSearch(clearText: Bool) {
        let panel = searchEditingPanel
        if isSearchEditing {
            isSearchEditing = false
            (panel ?? currentPanel() ?? WorkspaceSidebarPanel.shared).endInlineTextEditing()
            searchEditingPanel = nil
        }
        if clearText {
            searchText = ""
        }
        selectedSearchTarget = nil
        searchUsesNativeEditor = false
    }

    func handleSidebarSearchKey(_ key: WorkspaceSidebarInlineTextKey) {
        // Only buffered keys and the first hover-search keystroke use this path.
        // Once the native editor is focused, AppKit handles text editing.
        if case .text = key { searchUsesNativeEditor = true }
        switch key {
            case .text(let inserted):
                searchText += inserted
                selectFirstSearchTarget()
            case .deleteBackward:
                if !searchText.isEmpty {
                    searchText.removeLast()
                }
                selectFirstSearchTarget()
            case .deleteWordBackward:
                searchText.deleteLastWord()
                selectFirstSearchTarget()
            case .deleteToBeginningOfLine:
                searchText = ""
                selectFirstSearchTarget()
            case .deleteForward:
                break
            case .commit:
                activateSelectedSearchTarget()
            case .cancel:
                if showsQuickSettings {
                    showsQuickSettings = false
                } else if !searchText.isEmpty {
                    // First Escape clears the query; a second one closes.
                    searchText = ""
                    selectFirstSearchTarget()
                } else {
                    let panel = searchEditingPanel ?? WorkspaceSidebarPanel.shared
                    finishSidebarSearch(clearText: true)
                    closeWorkspaceSidebarFromCommand(panel)
                }
            case .moveUp:
                moveSearchSelection(delta: -1)
            case .moveDown:
                moveSearchSelection(delta: 1)
            case .home:
                selectedSearchTarget = currentSearchSelections().first
            case .end:
                selectedSearchTarget = currentSearchSelections().last
            case .pageUp:
                moveSearchSelection(delta: -10)
            case .pageDown:
                moveSearchSelection(delta: 10)
            case .ignored:
                break
        }
    }

    func sidebarSearchEditorReady(on panel: WorkspaceSidebarPanel) {
        searchUsesNativeEditor = true
        if !isSearchEditing {
            adoptCommandSidebarSearchIfNeeded(panel: panel)
        }
        searchEditingPanel = panel
        panel.removeInlineTextEditingKeyEventTap()
    }

    func selectFirstSearchTarget() {
        selectedSearchTarget = searchText.isEmpty
            ? workspaceSidebarInitialNavigationSelection(workspaces: currentFilteredProjectWorkspaces())
            : currentSearchSelections().first
    }

    func moveSearchSelection(delta: Int) {
        selectedSearchTarget = workspaceSidebarSelectionAfterMoving(selectedSearchTarget,
            selections: currentSearchSelections(), delta: delta)
    }

    func activateSelectedSearchTarget() {
        guard let selectedSearchTarget else { return }
        let panel = searchEditingPanel ?? WorkspaceSidebarPanel.shared
        switch selectedSearchTarget {
            case .workspace(let workspaceName):
                actions.send(.selectWorkspace(workspaceName))
            case .window(let windowId):
                actions.send(.selectWindow(windowId))
        }
        finishSidebarSearch(clearText: true)
        closeWorkspaceSidebarFromCommand(panel)
    }

    func currentSearchSelections() -> [WorkspaceSidebarSearchSelection] {
        let workspaces = currentFilteredProjectWorkspaces()
        return workspaceSidebarSearchSelections(workspaces: workspaces, includeWorkspaceHeaders: searchText.isEmpty)
    }

    /// First other project with matches for the current search, for the
    /// empty-page "Show in …" jump. Nil when not searching or when no other
    /// project matches.
    func searchMatchProjectOutside(_ projectId: WorkspaceProjectId) -> WorkspaceSidebarProjectViewModel? {
        guard !searchText.isEmpty else { return nil }
        let visibleWorkspacesByProject = workspaceSidebarVisibleWorkspacesByProject(
            workspaces: snapshot.workspaces,
            selectedScopeId: snapshot.selectedMonitorScopeId,
            focusedMonitorScopeId: snapshot.focusedMonitorScopeId,
            browsedProjectId: browsedProjectId,
        )
        let filteredWorkspacesByProject = workspaceSidebarFilteredWorkspacesByProject(
            visibleWorkspacesByProject,
            projects: snapshot.projects,
            query: searchText,
        )
        return workspaceSidebarFirstProjectWithSearchMatches(
            filteredWorkspacesByProject: filteredWorkspacesByProject,
            projects: snapshot.projects,
            excluding: projectId,
        )
    }

    func currentFilteredProjectWorkspaces() -> [WorkspaceSidebarWorkspaceViewModel] {
        let visibleWorkspacesByProject = workspaceSidebarVisibleWorkspacesByProject(
            workspaces: snapshot.workspaces,
            selectedScopeId: snapshot.selectedMonitorScopeId,
            focusedMonitorScopeId: snapshot.focusedMonitorScopeId,
            browsedProjectId: browsedProjectId,
        )
        let filteredWorkspacesByProject = workspaceSidebarFilteredWorkspacesByProject(
            visibleWorkspacesByProject,
            projects: snapshot.projects,
            query: searchText,
        )
        let projectId: WorkspaceProjectId
        if let index = projectPagerDisplayIndex, snapshot.projects.indices.contains(index) {
            projectId = snapshot.projects[index].id
        } else {
            projectId = snapshot.activeProjectId
        }
        return filteredWorkspacesByProject[projectId] ?? []
    }
}
