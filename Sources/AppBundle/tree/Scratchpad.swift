import AppKit
import Common

/// Session state only. The window stays in its home workspace's tree.
@MainActor
final class Scratchpad {
    private final class Entry {
        weak var window: MacWindow?
        weak var destination: Workspace?
        var display: CGPoint?
        var previousFocus: FrozenFocus?
        var summonSize: CGSize

        init(_ window: MacWindow, size: CGSize) {
            self.window = window
            self.summonSize = size
        }
    }

    private var entries: [Entry] = []
    private var operating = false
    private var operationCounter = GenerationCounter()
    private weak var parkingWindow: MacWindow?
    var isEmpty: Bool { !entries.contains { $0.window?.nodeWorkspace != nil } }

    private func entry(for window: Window) -> Entry? {
        entries.first { $0.window === window }
    }

    func canTileHere(_ workspace: Workspace) -> Bool { shown(on: workspace) != nil }

    private func shown(on workspace: Workspace) -> Entry? {
        entries.first { entry in
            entry.window.map { presentedWorkspace(for: $0) === workspace } ?? false
        }
    }

    func canStash(_ window: Window) -> Bool {
        guard config.scratchpadEnabled, !contains(window), let home = window.nodeWorkspace,
              home.isVisible, !window.isFullscreen, window.nearestWindowTabGroup == nil,
              !window.isHiddenInCorner, !window.isConcealedByScrolling else { return false }
        return window.isFloating || (window.parent is TilingContainer && home.arrangement != .tabbed)
    }

    func contains(_ window: Window) -> Bool {
        config.scratchpadEnabled && (parkingWindow === window || entry(for: window) != nil)
    }

    func presentedWorkspace(for window: Window) -> Workspace? {
        guard config.scratchpadEnabled, let entry = entry(for: window),
              let destination = entry.destination, let monitor = destination.visibleMonitor,
              entry.display == monitor.rect.topLeftCorner else { return nil }
        return destination
    }

    private func prune() {
        entries.removeAll { $0.window?.nodeWorkspace == nil || $0.window?.isFloating != true }
    }

    func reconcile() async throws {
        if operating {
            // A perform/summon is mid-flight: wait briefly for it instead of
            // silently dropping this reconcile (callers treat completion as done).
            var attempts = 0
            while operating, attempts < 500 {
                try checkCancellation()
                try await Task.sleep(for: .milliseconds(10))
                attempts += 1
            }
            if operating { return }
        }
        guard config.scratchpadEnabled else { release(); return }
        operating = true
        let token = operationCounter.advance()
        defer { operating = false }
        prune()
        for entry in entries {
            guard operationCounter.isCurrent(token) else { return }
            guard let window = entry.window, presentedWorkspace(for: window) == nil else { continue }
            if entry.destination != nil {
                guard try await hide(entry, window: window) else { continue }
                rotate(entry)
            } else {
                try await park(window)
            }
        }
    }

    func release() {
        // Invalidate any in-flight operation: its next generation check aborts
        // instead of resurrecting presentation the release just cleared.
        operationCounter.advance()
        operating = false
        entries.removeAll()
        parkingWindow = nil
    }

    private func rotate(_ entry: Entry) {
        entries.removeAll { $0 === entry }
        entries.append(entry)
    }

    func perform(_ action: ScratchpadCmdArgs.Action, target: Window?, io: CmdIo) async throws -> Bool {
        guard !operating else { return io.err("A scratchpad action is already in progress.") }
        operating = true
        let token = operationCounter.advance()
        defer { operating = false }
        prune()
        let workspace = focus.workspace
        switch action {
            case .stash:
                if let target, let entry = entry(for: target) {
                    guard shown(on: workspace) === entry else { return io.err("Show this scratchpad window first.") }
                    return try await tile(entry, on: workspace, io: io)
                }
                guard let window = target as? MacWindow, let home = window.nodeWorkspace,
                      let parent = window.parent, canStash(window) else {
                    return io.err("Choose a visible floating or tiled window outside a tab group.")
                }
                guard let frame = try await window.getAxRect(),
                      WindowRecoveryController.shared.prepareScratchpadParking(window, frame: frame) else {
                    return io.err("Could not save a recovery frame for this window.")
                }
                // AX move notifications can trigger layout while confirmation is suspended.
                // Reserve presentation now, but keep the existing tree until parking succeeds.
                parkingWindow = window
                var committed = false
                defer {
                    parkingWindow = nil
                    if !committed { scheduleRefreshSession(.resetManipulatedWithMouse) }
                }
                try await park(window)
                guard try await window.waitForConfirmedNativeParking() else {
                    return io.err("Could not confirm scratchpad parking.")
                }
                guard operationCounter.isCurrent(token),
                      window.parent === parent, window.nodeWorkspace === home,
                      config.scratchpadEnabled, parkingWindow === window, home.isVisible else {
                    return io.err("The window or workspace changed during parking.")
                }
                let wasFocused = focus.windowOrNil === window
                let size = window.isFloating ? frame.size : (window.lastFloatingSize ?? frame.size)
                if !window.isFloating { window.bindAsFloatingWindow(to: home) }
                entries.append(Entry(window, size: size))
                committed = true
                if wasFocused, focus.workspace === home {
                    _ = setFocus(to: home.toLiveFocus(excluding: window))
                }
            case .toggle:
                guard let entry = shown(on: workspace) ?? entries.first, let window = entry.window else {
                    return io.err("Scratchpad is empty.")
                }
                if entry.destination != nil {
                    let hideOnly = presentedWorkspace(for: window) === workspace
                    guard try await hide(entry, window: window) else {
                        return io.err("Could not confirm scratchpad parking.")
                    }
                    if hideOnly { rotate(entry); return true }
                }
                guard try await summon(entry, window: window, on: workspace, token: token) else {
                    return io.err("Could not reveal the scratchpad window.")
                }
            case .return:
                guard let entry = shown(on: workspace) ?? entries.first, let window = entry.window else {
                    return io.err("Scratchpad is empty.")
                }
                if entry.destination != nil {
                    guard try await hide(entry, window: window) else {
                        return io.err("Could not park the window before returning it.")
                    }
                }
                entries.removeAll { $0 === entry }
            case .tileHere:
                guard let entry = shown(on: workspace) else { return io.err("Show a scratchpad window first.") }
                return try await tile(entry, on: workspace, io: io)
        }
        return true
    }

    /// Palette selection reveals the requested entry without changing its place in the queue.
    func reveal(_ window: MacWindow, on workspace: Workspace) async throws -> Bool {
        guard config.scratchpadEnabled, !operating, let entry = entry(for: window),
              workspace.isVisible else { return false }
        operating = true
        let token = operationCounter.advance()
        defer { operating = false }
        if let current = presentedWorkspace(for: window) {
            if current === workspace { return window.focusWindow() }
        }
        if let other = shown(on: workspace), let otherWindow = other.window,
           try await !hide(other, window: otherWindow) { return false }
        guard operationCounter.isCurrent(token) else { return false }
        if entry.destination != nil, try await !hide(entry, window: window) { return false }
        guard operationCounter.isCurrent(token) else { return false }
        return try await summon(entry, window: window, on: workspace, token: token)
    }

    private func tile(_ entry: Entry, on workspace: Workspace, io: CmdIo) async throws -> Bool {
        guard let window = entry.window, presentedWorkspace(for: window) === workspace,
              !window.isHiddenInCorner else { return io.err("Show a scratchpad window first.") }
        window.lastFloatingSize = entry.summonSize
        try await window.relayoutWindow(on: workspace, forceTile: true)
        entries.removeAll { $0 === entry }
        _ = window.focusWindow()
        return true
    }

    private func summon(_ entry: Entry, window: MacWindow, on workspace: Workspace, token: Generation) async throws -> Bool {
        guard let monitor = workspace.visibleMonitor else { return false }
        let area = monitor.visibleRectPaddedByOuterGaps
        let width = min(entry.summonSize.width, area.width)
        let height = min(entry.summonSize.height, area.height)
        let rect = CGRect(x: area.minX + (area.width - width) / 2,
                          y: area.minY + (area.height - height) / 2, width: width, height: height)
        entry.previousFocus = captureRequestedFocus()
        entry.destination = workspace
        entry.display = monitor.rect.topLeftCorner
        let bounds = CGRect(origin: area.topLeftCorner, size: area.size)
        do {
            if try await window.restoreFromCorner(to: rect, fittingWithin: bounds),
               operationCounter.isCurrent(token),
               presentedWorkspace(for: window) === workspace {
                if focus.workspace === workspace { _ = window.focusWindow() }
                return true
            }
        } catch {
            // Cancellation/release mid-restore can leave the window between
            // parked and summoned: re-park so it is never logically homeless.
            clearPresentation(entry)
            try? await park(window)
            throw error
        }
        clearPresentation(entry)
        try await park(window)
        return false
    }

    private func hide(_ entry: Entry, window: MacWindow) async throws -> Bool {
        let frame = window.isHiddenInCorner ? nil : try await window.getAxRect()
        try await park(window)
        guard try await window.waitForConfirmedNativeParking() else { return false }
        entry.summonSize = frame?.size ?? entry.summonSize
        let previous = entry.previousFocus?.liveOrNil
        let destination = entry.destination
        clearPresentation(entry)
        if let destination, focus.workspace === destination, focus.windowOrNil === window {
            if let previous, previous.workspace === destination, previous.windowOrNil !== window {
                _ = setFocus(to: previous)
            } else {
                _ = setFocus(to: destination.toLiveFocus(excluding: window))
            }
        }
        return true
    }

    private func clearPresentation(_ entry: Entry) {
        entry.destination = nil
        entry.display = nil
        entry.previousFocus = nil
    }

    private func park(_ window: MacWindow) async throws {
        guard let monitor = window.nodeMonitor else { return }
        let corner = optimalWorkspaceHideCorner(for: monitor.rect, displays: monitors.map(\.rect))
        try await window.hideInCorner(corner)
    }
}
