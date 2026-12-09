import Common

struct MoveNodeToWorkspaceCommand: Command {
    let args: MoveNodeToWorkspaceCmdArgs
    var selectedWorkspaceId: WorkspaceId? = nil
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> Bool {
        guard let target = args.resolveTargetOrReportError(env, io) else { return false }
        guard let window = target.windowOrNil else { return io.err(noWindowIsFocused) }
        let subjectWs = window.nodeWorkspace
        let targetWorkspace: Workspace
        if let selectedWorkspaceId {
            guard let destination = runtime.workspaces.workspaceById[selectedWorkspaceId],
                  !destination.isArchived, destination.projectId == subjectWs?.projectId else {
                return io.err("The destination workspace is no longer available")
            }
            targetWorkspace = destination
        } else {
            switch args.target.val {
                case .relative(let nextPrev):
                    guard let subjectWs else { return io.err("Window \(window.windowId) doesn't belong to any workspace") }
                    let ws = getNextPrevWorkspace(
                        current: subjectWs,
                        isNext: nextPrev == .next,
                        wrapAround: args.wrapAround,
                        stdin: args.useStdin ? io.readStdin() : nil,
                    )
                        ?? createNextTransientBlankWorkspaceIfAllowed(
                            from: subjectWs,
                            isNext: nextPrev == .next,
                            wrapAround: args.wrapAround,
                            usesStdin: args.useStdin,
                        )
                    guard let ws else { return io.err("Can't resolve next or prev workspace") }
                    targetWorkspace = ws
                case .direct(let name):
                    guard let ws = resolveMoveTargetWorkspace(
                        named: name.raw,
                        sourceWorkspace: subjectWs ?? target.workspace,
                        sourceMonitor: window.nodeMonitor ?? target.workspace.workspaceMonitor,
                    ) else {
                        return io.err("Workspace '\(name.raw)' doesn't exist")
                    }
                    targetWorkspace = ws
            }
        }
        return moveWindowToWorkspace(window, targetWorkspace, io, focusFollowsWindow: args.focusFollowsWindow, failIfNoop: args.failIfNoop)
    }
}

@MainActor
private func resolveMoveTargetWorkspace(
    named workspaceName: String,
    sourceWorkspace: Workspace,
    sourceMonitor: Monitor,
) -> Workspace? {
    if let targetIndex = parsePositiveWorkspaceDisplayIndex(workspaceName) {
        if let workspace = scopedAutomaticDisplayWorkspaces(current: sourceWorkspace).first(where: { automaticWorkspaceDisplayIndex($0, focusedWorkspace: sourceWorkspace) == targetIndex }) {
            return workspace
        }
        if let workspace = Workspace.existing(byName: workspaceName),
           workspace.projectId == sourceWorkspace.projectId,
           !workspace.usesAutomaticDisplayName,
           isUserFacingWorkspace(workspace, focusedWorkspace: sourceWorkspace) {
            return workspace
        }
        return createAdjacentTransientBlankWorkspaceIfAllowed(named: workspaceName, from: sourceWorkspace)
    }

    let existedBefore = Workspace.existing(byName: workspaceName) != nil
    let workspace = Workspace.get(byName: workspaceName)
    if !existedBefore {
        workspace.assignProject(sourceWorkspace.projectId)
    }
    workspace.seedMonitorIfNeeded(sourceMonitor)
    return workspace
}

@MainActor
func moveWindowToWorkspace(_ window: Window, _ targetWorkspace: Workspace, _ io: CmdIo, focusFollowsWindow: Bool, failIfNoop: Bool, index: Int = INDEX_BIND_LAST) -> Bool {
    if window.nodeWorkspace == targetWorkspace {
        if !failIfNoop {
            io.err("Window '\(window.windowId)' already belongs to workspace '\(targetWorkspace.name)'. Tip: use --fail-if-noop to exit with non-zero code")
        }
        return !failIfNoop
    }
    if window.isFloating {
        window.bind(to: targetWorkspace, adaptiveWeight: WEIGHT_AUTO, index: index)
    } else {
        let binding = workspaceAppendBindingData(targetWorkspace: targetWorkspace, index: index)
        window.bind(to: binding.parent, adaptiveWeight: binding.adaptiveWeight, index: binding.index)
    }
    return focusFollowsWindow ? window.focusWindow() : true
}
