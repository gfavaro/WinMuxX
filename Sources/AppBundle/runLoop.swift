import Common
import Foundation
import os

extension Thread {
    /// Enqueues `body` on this thread's run loop. When the run loop has been
    /// closed by `runFinalRunLoopJob`, the closure is not performed and the
    /// returned job is already cancelled: callers must not wait on it.
    @discardableResult
    func runInLoopAsync(
        job: RunLoopJob = RunLoopJob(),
        autoCheckCancelled: Bool = true,
        _ body: @Sendable @escaping (RunLoopJob) -> (),
    ) -> RunLoopJob {
        _ = enqueueRunLoopAction(job: job, autoCheckCancelled: autoCheckCancelled, body)
        return job
    }

    /// Returns whether the action was accepted. A rejected action is never
    /// performed and its job is cancelled synchronously.
    private func enqueueRunLoopAction(
        job: RunLoopJob,
        autoCheckCancelled: Bool,
        _ body: @Sendable @escaping (RunLoopJob) -> (),
    ) -> Bool {
        let action = RunLoopAction(job: job, autoCheckCancelled: autoCheckCancelled, body)
        let accepted = RunLoopJobGate.enqueue(on: self) {
            action.perform(#selector(action.action), on: self, with: nil, waitUntilDone: false)
        }
        if !accepted {
            job.cancel()
        }
        return accepted
    }

    /// Closes this thread's run loop to new jobs and enqueues `body` as the
    /// final job. Jobs enqueued before this call run before `body` (the gate
    /// serializes the perform order); jobs attempted after it fail fast
    /// instead of being silently dropped when the run loop stops, which
    /// would leave their awaiters suspended forever. Closing an already
    /// closed run loop is a no-op.
    func runFinalRunLoopJob(_ body: @Sendable @escaping (RunLoopJob) -> ()) {
        let action = RunLoopAction(job: RunLoopJob(), autoCheckCancelled: true, body)
        _ = RunLoopJobGate.closeAndEnqueue(on: self) {
            action.perform(#selector(action.action), on: self, with: nil, waitUntilDone: false)
        }
    }

    func runInLoop<T>(_ body: @Sendable @escaping (RunLoopJob) throws -> T) async throws -> T { // todo try to convert to typed throws
        try checkCancellation()
        let job = RunLoopJob()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                // It's unsafe to implicitly cancel because cont.resume should be invoked exactly once
                let accepted = self.enqueueRunLoopAction(job: job, autoCheckCancelled: false) { job in
                    do {
                        try job.checkCancellation()
                        cont.resume(returning: try body(job))
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
                // A closed run loop drops the action without running it, so
                // the continuation would never resume. Only the rejected
                // case resumes here (its action will never run); accepted
                // jobs are resumed by the action exactly once, so a racing
                // cancellation cannot double-resume.
                if !accepted {
                    cont.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            job.cancel()
        }
    }
}

/// Tracks threads whose run loop has been closed to new jobs. Closed entries
/// hold threads weakly and are pruned lazily, so a dead thread's identifier
/// can never block a future thread that reuses it. The perform happens under
/// the lock so perform order matches gate-acquisition order: accepted jobs
/// always precede the final job, rejected jobs never perform.
private enum RunLoopJobGate {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var closedThreads: [ObjectIdentifier: WeakThreadRef] = [:]
    }

    // Written once in init, afterwards only read under the state lock.
    private final class WeakThreadRef {
        weak var thread: Thread?
        init(_ thread: Thread) { self.thread = thread }
    }

    private static let state = State()

    static func enqueue(on thread: Thread, perform: () -> Void) -> Bool {
        state.lock.lock()
        defer { state.lock.unlock() }
        prune()
        guard state.closedThreads[ObjectIdentifier(thread)] == nil else { return false }
        perform()
        return true
    }

    static func closeAndEnqueue(on thread: Thread, perform: () -> Void) -> Bool {
        state.lock.lock()
        defer { state.lock.unlock() }
        prune()
        let key = ObjectIdentifier(thread)
        guard state.closedThreads[key] == nil else { return false }
        state.closedThreads[key] = WeakThreadRef(thread)
        perform()
        return true
    }

    // Caller holds the state lock.
    private static func prune() {
        state.closedThreads = state.closedThreads.filter { $0.value.thread != nil }
    }
}

private final class RunLoopAction: NSObject, Sendable {
    private let _action: @Sendable (RunLoopJob) -> ()
    let job: RunLoopJob
    private let autoCheckCancelled: Bool
    private let readBudget: AXReadBudget?
    private let _refreshSessionEvent: RefreshSessionEvent?
    private let workMetrics = RuntimeWorkMetrics.shared
    private let workMetricsGeneration: UInt64?
    private let enqueuedAt: UInt64?
    init(job: RunLoopJob, autoCheckCancelled: Bool, _ action: @escaping @Sendable (RunLoopJob) -> ()) {
        self.job = job
        self.autoCheckCancelled = autoCheckCancelled
        readBudget = AXReadBudget.current
        workMetricsGeneration = RuntimeWorkMetrics.shared.generationIfRecording()
        enqueuedAt = workMetricsGeneration.map { _ in DispatchTime.now().uptimeNanoseconds }
        _action = action
        _refreshSessionEvent = refreshSessionEvent
    }
    @objc func action() {
        if autoCheckCancelled && job.isCancelled { return }
        if let workMetricsGeneration, let enqueuedAt {
            workMetrics.record(.runLoopQueueWait, failed: false,
                duration: Double(DispatchTime.now().uptimeNanoseconds - enqueuedAt) / 1_000_000_000,
                generation: workMetricsGeneration)
        }
        $refreshSessionEvent.withValue(_refreshSessionEvent) {
            AXReadBudget.$current.withValue(readBudget) {
                RunLoopJob.$current.withValue(job) { _action(job) }
            }
        }
    }
}

final class RunLoopJob: Sendable, WinMuxAny {
    @TaskLocal static var current: RunLoopJob?
    private let state = OSAllocatedUnfairLock(initialState: false)
    var isCancelled: Bool { state.withLock { $0 } }
    func cancel() {
        state.withLock { $0 = true }
    }

    static let cancelled: RunLoopJob = RunLoopJob().also { $0.cancel() }

    func checkCancellation() throws {
        if isCancelled {
            throw CancellationError()
        }
    }
}
