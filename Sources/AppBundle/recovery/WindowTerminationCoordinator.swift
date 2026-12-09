import Foundation

@MainActor
final class WindowTerminationCoordinator {
    private var task: Task<Void, Never>?

    func run(_ cleanup: @escaping @MainActor () async -> Void) async {
        if let task { await task.value; return }
        let task = Task { @MainActor in await cleanup() }
        self.task = task
        await task.value
    }
}

/// Failures are retained for the next launch; a failed app must not stop other apps.
@MainActor
func restoreTerminationWindows<Window>(
    _ windows: [Window],
    restore: (Window) async throws -> Void,
    onFailure: (Window, Error) -> Void
) async -> [Window] {
    var failed: [Window] = []
    for window in windows {
        do { try await restore(window) }
        catch {
            failed.append(window)
            onFailure(window, error)
        }
    }
    return failed
}

/// Retry a failed pass once. The restore tracker prevents repeating completed
/// writes and preserves windows moved while tiling was disabled.
@MainActor
func retryFailedRestoration<Identity>(
    restore: () async -> [Identity],
    wait: () async throws -> Void
) async -> [Identity] {
    let first = await restore()
    guard !first.isEmpty, !Task.isCancelled else { return first }
    do { try await wait() } catch { return first }
    guard !Task.isCancelled else { return first }
    return await restore()
}
