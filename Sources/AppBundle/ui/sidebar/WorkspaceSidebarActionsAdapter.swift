import Foundation

@MainActor
func makeWorkspaceSidebarActionsAdapter(state: WorkspaceSidebarPanelState) -> WorkspaceSidebarActions {
    WorkspaceSidebarActions(
        send: { action in
            handleWorkspaceSidebarAction(action, state: state)
        },
        setDropTargets: { targets in
            WorkspaceSidebarPanel.updateVisibleDropTargets(targets)
        },
        hoverWorkspace: { name, isHovering in
            TrayMenuModel.shared.workspaceSidebarHoveredWorkspaceName = nextWorkspaceSidebarHoveredWorkspaceName(
                currentHoveredWorkspaceName: TrayMenuModel.shared.workspaceSidebarHoveredWorkspaceName,
                workspaceName: name,
                isHovering: isHovering,
            )
        },
        windowDragChanged: { windowId, pointer in
            updateSidebarWindowDrag(windowId, subject: .window, pointer: pointer)
        },
        windowDragEnded: { _, pointer in
            finishSidebarWindowDrag(pointer: pointer)
        },
        tabGroupDragChanged: { windowId, pointer in
            updateSidebarWindowDrag(windowId, subject: .group, pointer: pointer)
        },
        tabGroupDragEnded: { _, pointer in
            finishSidebarWindowDrag(pointer: pointer)
        },
        workspaceDragChanged: { name, pointer in
            updateSidebarWorkspaceReorder(name, pointer: pointer)
        },
        workspaceDragChangedWithTranslation: { name, pointer, translation in
            updateSidebarWorkspaceReorder(name, pointer: pointer, translation: translation)
        },
        workspaceDragEnded: { name, pointer in
            finishSidebarWorkspaceReorder(name, pointer: pointer)
        },
    )
}

@MainActor
func handleWorkspaceSidebarAction(
    _ action: WorkspaceSidebarAction,
    state: WorkspaceSidebarPanelState,
) {
    switch action {
        case .selectWorkspace(let name):
            focusWorkspaceFromSidebar(name, targetMonitorScopeId: state.targetMonitorScopeId)
        case .overrideWorkspaceInUse(let name):
            overrideWorkspaceInUseFromSidebar(name, targetMonitorScopeId: state.targetMonitorScopeId)
        case .moveWorkspaceToDisplay(let name, let displayUUID):
            moveWorkspaceToDisplayFromSidebar(name, displayUUID: displayUUID)
        case .selectWindow(let windowId):
            focusWindowFromSidebar(windowId)
        case .selectProject(let projectId):
            debugLog(.sidebarProject, "adapterSelectProject project=\(projectId.rawValue) targetScope=\(state.targetMonitorScopeId) modelActive=\(state.activeProjectId.rawValue)"
            )
            selectWorkspaceSidebarProject(projectId, state: state)
        case .createProject:
            createWorkspaceSidebarProject(state: state)
        case .renameProject(let projectId, let displayName):
            renameWorkspaceSidebarProject(projectId, displayName: displayName)
        case .setProjectColor(let projectId, let colorHex):
            if let project = workspaceSidebarProjectViewModel(projectId) {
                setWorkspaceSidebarProjectColor(project, colorHex: colorHex)
            }
        case .deleteProject(let projectId):
            if let project = workspaceSidebarProjectViewModel(projectId) {
                deleteWorkspaceSidebarProject(project, state: state)
            }
        case .selectMonitorScope(let scopeId):
            selectWorkspaceSidebarMonitorScope(scopeId, state: state)
        case .createWorkspace(let projectId, let monitorScopeId):
            createWorkspaceFromSidebarButton(projectId: projectId, monitorScopeId: monitorScopeId)
        case .renameWorkspace(let name, let displayName):
            renameWorkspaceFromSidebar(name, displayName: displayName)
        case .resetWorkspaceLabel(let name):
            resetWorkspaceLabelFromSidebar(name)
        case .changeWorkspaceNumber(let name):
            changeWorkspaceNumberFromSidebar(name)
        case .deleteWorkspace(let name):
            if let workspace = workspaceSidebarWorkspaceViewModel(name) {
                deleteWorkspaceFromSidebar(workspace)
            }
        case .moveWindow(let windowId, let workspaceName):
            moveWindowFromSidebar(windowId, toWorkspace: workspaceName)
        case .moveTabGroup(let windowId, let workspaceName):
            moveTabGroupFromSidebar(windowId, toWorkspace: workspaceName)
        case .moveWindowToNewWorkspace(let windowId, let projectId, let monitorScopeId):
            moveWindowToNewWorkspaceFromSidebar(windowId, projectId: projectId, monitorScopeId: monitorScopeId)
        case .moveTabGroupToNewWorkspace(let windowId, let projectId, let monitorScopeId):
            moveTabGroupToNewWorkspaceFromSidebar(windowId, projectId: projectId, monitorScopeId: monitorScopeId)
        case .previewWindowDrop(let windowId, let target):
            previewWorkspaceSidebarDrop(windowId, subject: .window, target: target)
        case .previewTabGroupDrop(let windowId, let target):
            previewWorkspaceSidebarDrop(windowId, subject: .group, target: target)
        case .clearDropPreview:
            clearWorkspaceSidebarDropPreview()
    }
}

@MainActor
private func workspaceSidebarProjectViewModel(_ id: WorkspaceProjectId) -> WorkspaceSidebarProjectViewModel? {
    TrayMenuModel.shared.workspaceSidebarProjects.first { $0.id == id }
}

@MainActor
private func workspaceSidebarWorkspaceViewModel(_ name: String) -> WorkspaceSidebarWorkspaceViewModel? {
    TrayMenuModel.shared.workspaceSidebarWorkspaces.first { $0.name == name }
}
