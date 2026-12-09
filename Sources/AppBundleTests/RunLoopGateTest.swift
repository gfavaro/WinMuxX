@testable import AppBundle
import Foundation
import XCTest

@MainActor
final class RunLoopGateTest: XCTestCase {
    private func makeRunLoopThread() -> Thread {
        let thread = Thread {
            // Poll the run loop in timed mode until the final job cancels
            // this thread; performed jobs are delivered between polls.
            while !Thread.current.isCancelled {
                _ = CFRunLoopRunInMode(.defaultMode, 0.05, true)
            }
        }
        thread.start()
        return thread
    }

    private func waitUntilFinished(_ thread: Thread, timeout: TimeInterval = 5) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !thread.isFinished && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(thread.isFinished)
    }

    func testJobsEnqueuedBeforeCloseRunInOrderAndLaterJobsFailFast() async throws {
        let thread = makeRunLoopThread()
        // Handshake: the run loop accepts and runs work.
        let answer = try await thread.runInLoop { _ in 42 }
        XCTAssertEqual(answer, 42)

        // Jobs enqueued before the final job run before it, in order.
        let order = ThreadSafeOrder()
        thread.runInLoopAsync { _ in order.append(1) }
        thread.runFinalRunLoopJob { _ in
            order.append(2)
            Thread.current.cancel()
        }
        await waitUntilFinished(thread)
        XCTAssertEqual(order.values, [1, 2])

        // After close, an awaited job fails fast instead of hanging on a
        // continuation that would never resume.
        do {
            _ = try await thread.runInLoop { _ in 7 }
            XCTFail("runInLoop on a closed run loop must throw, not hang")
        } catch is CancellationError {
            // expected
        }

        // Fire-and-forget jobs after close are dropped with a cancelled job.
        let dropped = thread.runInLoopAsync { _ in order.append(3) }
        XCTAssertTrue(dropped.isCancelled)
        XCTAssertEqual(order.values, [1, 2])
    }
}

private final class ThreadSafeOrder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int] = []
    func append(_ value: Int) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }
    var values: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
