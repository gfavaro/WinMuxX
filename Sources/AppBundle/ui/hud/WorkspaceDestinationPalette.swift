import Common

extension SwitcherPalettePanel {
    func showWindowDestinations(for window: Window) async {
        guard let source = window.nodeWorkspace else { return }
        let workspaces = orderedUserFacingWorkspaces(in: source.projectId, focusedWorkspace: source)
            .filter { $0 !== source }
        await showWorkspaceDestinations(workspaces, source: source, searchLabel: "Send window to workspace") { [weak window] destination in
            guard let window else { return }
            // Bind to the owning runtime and re-check the source inside the
            // session body: the light session suspends (focus observation)
            // before running it, and the outer guard alone expires there.
            runtime.task {
                guard Window.get(byId: window.windowId) === window, window.nodeWorkspace === source,
                      let token: RunSessionGuard = .isServerEnabled else { return }
                await runUnattendedLightSession(.menuBarButton, token, shouldSchedulePostRefresh: true) {
                    guard Window.get(byId: window.windowId) === window, window.nodeWorkspace === source else {
                        MessageModel.shared.message = Message(description: "Window no longer available",
                                                              body: "It moved or closed before the palette selection ran.")
                        return
                    }
                    let args = MoveNodeToWorkspaceCmdArgs(rawArgs: []).copy(\.windowId, window.windowId)
                        .copy(\.failIfNoop, true)
                    let command = MoveNodeToWorkspaceCommand(args: args, selectedWorkspaceId: destination.id)
                    let result = try await [command].runCmdSeq(.defaultEnv, .emptyStdin)
                    if result.exitCode != 0 {
                        MessageModel.shared.message = Message(description: "Could not send window",
                                                              body: result.stderr.joined(separator: "\n"))
                    }
                }
            }
        }
    }

    func showWorkspaceNavigation() async {
        let source = focus.workspace
        let workspaces = orderedUserFacingWorkspaces(in: source.projectId, focusedWorkspace: source)
        await showWorkspaceDestinations(workspaces, source: source, searchLabel: "Go to workspace") { workspace in
            runtime.task {
                guard let token: RunSessionGuard = .isServerEnabled else { return }
                await runUnattendedLightSession(.menuBarButton, token, shouldSchedulePostRefresh: true) {
                    guard runtime.workspaces.workspaceById[workspace.id] === workspace,
                          !workspace.isArchived, workspace.projectId == source.projectId,
                          activateWorkspaceForUser(workspace, on: source.workspaceMonitor) else {
                        MessageModel.shared.message = Message(description: "Could not go to workspace",
                                                              body: "The selected workspace is no longer available.")
                        return
                    }
                }
            }
        }
    }

    private func showWorkspaceDestinations(
        _ workspaces: [Workspace], source: Workspace, searchLabel: String, select: @escaping (Workspace) -> Void,
    ) async {
        let workspaces = workspacesInShortcutOrder(workspaces)
        let destinations = workspaces.enumerated().map { index, workspace in
            makeWorkspaceDestinationItem(workspace, index: index, source: source)
        }
        dismiss()
        await show(destinations: destinations, workspaceSearchLabel: searchLabel) { [weak self] index in
            self?.dismiss()
            guard workspaces.indices.contains(Int(index)) else { return }
            select(workspaces[Int(index)])
        }
    }
}

@MainActor
func makeWorkspaceDestinationItem(_ workspace: Workspace, index: Int, source: Workspace) -> SwitcherPaletteItem {
    let number = automaticWorkspaceDisplayIndex(workspace, focusedWorkspace: source)
        ?? parsePositiveWorkspaceDisplayIndex(workspace.name)
    let shortcut = workspaceNavigationShortcut(workspace)
    let display = workspaceMonitorForUserActivation(workspace, on: source.workspaceMonitor).name
    let details = [display, shortcut.map { displayBindingNotation($0.notation) }].compactMap { $0 }
    let aliases = [number.map(String.init) ?? "", shortcut?.key ?? "", display].joined(separator: " ")
    return SwitcherPaletteItem(
        id: UInt32(index), title: workspaceTitle(workspaceDisplayName(workspace.name)), appName: "", icon: nil,
        workspaceName: workspace.name, isFocused: workspace === source,
        actionHint: details.joined(separator: " · "), searchAliases: aliases,
    )
}
