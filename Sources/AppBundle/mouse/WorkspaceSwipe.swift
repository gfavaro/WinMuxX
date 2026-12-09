import AppKit
import Common

/// Native services stay at the application boundary; each controller owns its interaction state.
@MainActor
struct WorkspaceSwipeDependencies {
    let monitors: () -> [Monitor]
    let pointer: () -> CGPoint
    let canNavigate: () -> Bool
    let reversed: () -> Bool
    let navigate: (@escaping @MainActor () -> Bool) async throws -> Bool
    let navigationFailed: (any Error) -> Void
    /// While WinMuxX cannot switch, whether a macOS swipe is still WinMuxX's to keep
    /// (a drag) rather than macOS's to act on.
    var keepsSwipe: () -> Bool = { false }

    static var live: Self {
        Self(monitors: { sortedMonitors }, pointer: { mouseLocation },
             canNavigate: {
                 workspaceSwipeGestureEnabled && isWinMuxRuntimeReady && TrayMenuModel.shared.isEnabled &&
                     !WindowBorderController.shared.isMissionControlActive &&
                     !isMouseManipulationActive && !isLeftMouseButtonDown && !isWorkspaceSidebarDragInProgress()
             }, reversed: { false }, navigate: { activate in
                 guard let token: RunSessionGuard = .isServerEnabled else { return false }
                 return try await runLightSession(.globalObserver("workspaceSwipe"), token, shouldSchedulePostRefresh: false, body: activate)
             }, navigationFailed: { error in
                 if TrayMenuModel.shared.isEnabled { scheduleRefreshSession(.globalObserver("workspaceSwipeInterrupted")) }
                 if !(error is CancellationError) { debugLog(.focus, "workspaceSwipe navigation failed: \(error)") }
             }, keepsSwipe: {
                 isWinMuxRuntimeReady && TrayMenuModel.shared.isEnabled && !WindowBorderController.shared.isMissionControlActive &&
                     (isMouseManipulationActive || isLeftMouseButtonDown || isWorkspaceSidebarDragInProgress())
             })
    }
}

@MainActor
final class WorkspaceSwipeController {
    static let shared = WorkspaceSwipeController()
    private let dependencies: WorkspaceSwipeDependencies

    init(dependencies: WorkspaceSwipeDependencies = .live) { self.dependencies = dependencies }

    private struct Gesture {
        let displayPoint: CGPoint
        let source: Workspace
        let target: Workspace
    }
    /// A macOS swipe begun while the previous switch was still landing. It waits, then
    /// continues from the workspace that switch reached, as macOS chains quick swipes.
    private struct FollowUp {
        let displayPoint: CGPoint
        let incomingFromBelow: Bool
        var progress: Double
        var timestamp: Double
        /// Set when the fingers lift: whether the swipe completes.
        var commit: Bool?
    }
    private var followUps: [FollowUp] = []
    private var gesture: Gesture?
    private(set) var pending: Task<Void, Never>?
    private var generation = 0

    func reset() {
        cancelGesture()
        generation += 1
        pending?.cancel()
        pending = nil
        followUps.removeAll()
    }

    func cancelGesture() { gesture = nil }

    var canNavigate: Bool { dependencies.canNavigate() }

    /// Whether a macOS swipe may start here, before its direction is known.
    func dockSwipeMayStart() -> DockSwipeStart {
        canNavigate ? .started : dependencies.keepsSwipe() ? .ignored : .unavailable
    }

    /// macOS recognized a three-finger swipe toward the workspace below (`incomingFromBelow`) or
    /// the one above. Past the first or last workspace it is kept and does nothing, so the
    /// end of the list does not open Mission Control or App Exposé.
    func beginDockSwipe(incomingFromBelow: Bool, progress: Double, timestamp: Double) -> DockSwipeStart {
        guard canNavigate else { return dockSwipeMayStart() }
        let point = dependencies.pointer()
        guard let monitor = dependencies.monitors().first(where: { $0.rect.contains(point) }) else { return .unavailable }
        if pending != nil {
            followUps.append(FollowUp(displayPoint: monitor.rect.topLeftCorner, incomingFromBelow: incomingFromBelow,
                                      progress: progress, timestamp: timestamp))
            return .started
        }
        let isNext = incomingFromBelow != dependencies.reversed()
        guard workspaceSwipeTarget(on: monitor, isNext: isNext) != nil else { return .ignored }
        let request = WorkspaceSwipeRequest(displayPoint: monitor.rect.topLeftCorner, isNext: isNext,
                                                       progress: progress, incomingFromBelow: incomingFromBelow)
        return begin(request, timestamp: timestamp) ? .started : .ignored
    }

    func updateDockSwipe(_ progress: Double, timestamp: Double) {
        if let last = followUps.indices.last, followUps[last].commit == nil {
            followUps[last].progress = progress
            followUps[last].timestamp = timestamp
            return
        }
        guard canNavigate else { return cancelGesture() }
        update()
    }

    func endDockSwipe(commit: Bool, timestamp: Double) {
        if let last = followUps.indices.last, followUps[last].commit == nil {
            followUps[last].commit = commit
            return
        }
        finish(commit: commit && canNavigate, timestamp: timestamp)
    }

    /// The previous switch landed: the next waiting swipe starts from where it arrived,
    /// tracking the fingers if they are still down, or completing as it was released.
    private func resumeFollowUp() {
        while !followUps.isEmpty {
            let next = followUps.removeFirst()
            guard next.commit != false, canNavigate,
                  let monitor = dependencies.monitors().first(where: { $0.rect.topLeftCorner == next.displayPoint }) else { continue }
            let request = WorkspaceSwipeRequest(displayPoint: next.displayPoint,
                isNext: next.incomingFromBelow != dependencies.reversed(), progress: next.progress, incomingFromBelow: next.incomingFromBelow)
            guard workspaceSwipeTarget(on: monitor, isNext: request.isNext) != nil,
                  begin(request, timestamp: next.timestamp) else { continue }
            if next.commit == true { finish(commit: true, timestamp: next.timestamp) }
            return
        }
    }

    private func begin(_ request: WorkspaceSwipeRequest, timestamp: Double) -> Bool {
        guard pending == nil,
              let monitor = dependencies.monitors().first(where: { $0.rect.topLeftCorner == request.displayPoint }),
              let target = workspaceSwipeTarget(on: monitor, isNext: request.isNext) else { return false }
        gesture = Gesture(displayPoint: request.displayPoint, source: monitor.activeWorkspace, target: target)
        return true
    }

    /// A swipe whose display has switched workspace meanwhile is dropped.
    private func update() {
        guard let gesture, let monitor = dependencies.monitors().first(where: { $0.rect.topLeftCorner == gesture.displayPoint }),
              monitor.activeWorkspace === gesture.source else { cancelGesture(); return }
    }

    private func finish(commit: Bool, timestamp: Double) {
        guard let gesture else { return }
        self.gesture = nil
        guard commit, let monitor = dependencies.monitors().first(where: { $0.rect.topLeftCorner == gesture.displayPoint }),
              monitor.activeWorkspace === gesture.source, gestureIsValid(gesture, on: monitor) else { return }
        let released = CACurrentMediaTime()
        let currentGeneration = generation
        pending = Task { @MainActor in
            defer {
                if generation == currentGeneration {
                    pending = nil
                    resumeFollowUp()
                }
            }
            guard generation == currentGeneration else { return }
            guard !Task.isCancelled, canNavigate else { return }
            do {
                let activated = try await dependencies.navigate { [self] in
                    guard !Task.isCancelled, self.generation == currentGeneration, self.canNavigate,
                          let monitor = dependencies.monitors().first(where: { $0.rect.topLeftCorner == gesture.displayPoint }),
                          monitor.activeWorkspace === gesture.source, self.gestureIsValid(gesture, on: monitor) else { return false }
                    return activateWorkspaceForUser(gesture.target, on: monitor)
                }
                guard generation == currentGeneration else { return }
                if activated, monitor.activeWorkspace === gesture.target {
                    WorkspaceMotionDiagnostics.record("Swipe release to layout ready", milliseconds: (CACurrentMediaTime() - released) * 1000)
                }
            } catch {
                guard generation == currentGeneration else { return }
                dependencies.navigationFailed(error)
            }
        }
    }

    private func gestureIsValid(_ gesture: Gesture, on monitor: Monitor) -> Bool {
        Workspace.existing(byName: gesture.target.name) === gesture.target &&
            !gesture.target.isArchived && gesture.target.projectId == gesture.source.projectId &&
            workspaceMonitorForUserActivation(gesture.target, on: monitor).rect.topLeftCorner == monitor.rect.topLeftCorner
    }
}

@MainActor
func workspaceSwipeTarget(on monitor: Monitor, isNext: Bool) -> Workspace? {
    let current = monitor.activeWorkspace
    let workspaces = workspacesInShortcutOrder(orderedUserFacingWorkspaces(in: current.projectId, focusedWorkspace: current))
        .filter { $0 === current || workspaceIsAvailableForMonitor($0, monitor: monitor) }
    guard let index = workspaces.firstIndex(of: current) else { return nil }
    return workspaces.getOrNil(atIndex: index + (isNext ? 1 : -1))
}
