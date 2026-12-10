import AppKit
import Common
import QuartzCore
import PrivateApi

/// Finite, retargetable layout motion. No clock runs when all windows have landed.
struct WindowMotionFrame {
    var start: CGRect
    var target: CGRect

    func frame(progress: Double) -> CGRect {
        frame(easedProgress: windowMotionEasedProgress(progress))
    }

    func frame(elapsed: Double, baselineDuration: Double) -> CGRect {
        frame(
            easedProgress: windowMotionSpringProgress(
                elapsed: elapsed,
                rate: windowMotionSpringRate(baselineDuration: baselineDuration),
            )
        )
    }

    private func frame(easedProgress: Double) -> CGRect {
        let eased = min(1, max(0, easedProgress))
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * eased }
        return CGRect(x: mix(start.minX, target.minX), y: mix(start.minY, target.minY),
                      width: mix(start.width, target.width), height: mix(start.height, target.height))
    }
}

@MainActor
final class WindowMotion: NSObject {
    private struct Playback {
        let session = UUID()
        weak var window: MacWindow?
        let motion: WindowMotionFrame
        let baselineDuration: Double
        let duration: Double
        let displayID: CGDirectDisplayID
        let deadline: Double
        var elapsed = 0.0
    }
    private var jobs: [UInt32: Playback] = [:]
    private var frames: [UInt32: CGRect] = [:]
    private var targets: [UInt32: CGRect] = [:]
    private var landed = WindowMotionRestingFrames()
    private var displayPolicy = WindowMotionDisplayPolicy()
    private struct DisplayClockState {
        let clock: WindowMotionClock
        var lastTick: Double?
        var deadlineTask: Task<Void, Never>?
        var deadlineCounter = GenerationCounter()
    }
    private var displayClocks: [CGDirectDisplayID: DisplayClockState] = [:]

    func snapOnNextLayout(_ id: UInt32) {
        cancel(id)
        displayPolicy.snapOnNextLayout(id)
    }

    func isAnimating(_ id: UInt32) -> Bool { jobs[id] != nil }

    func screensChanged() {
        landed.removeAll()
        displayPolicy.screensChanged(windowIds: Set(MacWindow.allWindowsMap.keys))
        for id in Array(jobs.keys) { cancel(id) }
        for app in MacApp.allAppsMap.values { app.cancelPendingFrameWrites() }
        for window in MacWindow.allWindows {
            window.lastAppliedLayoutPhysicalRect = nil
            window.suspendMinimumObservationForMotion()
            window.forgetProvisionalMinimumEvidence()
        }
    }

    func screensSettled() { displayPolicy.screensSettled() }

    /// Between a display change and its settled refresh; sizes refused then are not evidence.
    var screensChanging: Bool { displayPolicy.isChanging }

    func forget(_ id: UInt32) {
        cancel(id)
        landed.forget(id)
        displayPolicy.forget(id)
    }

    func noteLanded(_ id: UInt32, asked: CGRect, got: CGRect) {
        landed.record(id, asked: windowMotionNativeTarget(asked), got: got)
    }

    func cancel(_ id: UInt32) {
        let oldDisplay = jobs[id]?.displayID
        jobs.removeValue(forKey: id)
        frames.removeValue(forKey: id)
        targets.removeValue(forKey: id)
        if let oldDisplay { retireClockIfIdle(oldDisplay) }
    }

    func cancelAll() {
        for id in Array(jobs.keys) { cancel(id) }
        for app in MacApp.allAppsMap.values { app.cancelPendingFrameWrites() }
    }

    func finishAll() {
        for (id, playback) in jobs {
            if let window = playback.window, MacWindow.allWindowsMap[id] === window {
                let target = playback.motion.target
                window.setAxFrame(target.origin, target.size)
            }
        }
        jobs.removeAll(); frames.removeAll(); targets.removeAll()
        for (_, clock) in displayClocks { clock.deadlineTask?.cancel(); clock.clock.invalidate() }
        displayClocks.removeAll()
    }

    func apply(_ window: Window, target: CGRect) async throws {
        let target = windowMotionNativeTarget(target)
        runtime.events.record(.layoutFrameTarget, source: .model, generation: 0, windowID: window.windowId,
                              workspaceID: window.nodeWorkspace?.id,
                              intendedFrame: Rect(topLeftX: target.minX, topLeftY: target.minY, width: target.width, height: target.height))
        let snap = displayPolicy.shouldSnap(window.windowId)
        guard let window = window as? MacWindow else {
            window.setAxFrame(target.origin, target.size)
            return
        }
        let id = window.windowId
        if window.isHiddenInCorner {
            cancel(id)
            _ = try await window.restoreFromCorner(to: target)
            return
        }
        if window.nodeWorkspace?.scrollingState.gestureMotionActive == true {
            cancel(id)
            window.setScrollingGestureFrame(target)
            return
        }
        if snap {
            cancel(id)
            try await window.setAxFrameBlocking(target.origin, target.size)
            return
        }
        // AX move/resize events reassert the same tile while we are travelling.
        // They must not restart the clock indefinitely.
        if !snap, targets[id] == target, config.animations.enabled, config.animations.durationMs > 0,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        let cachedStart = window.lastKnownActualRect.map {
            CGRect(x: $0.topLeftX, y: $0.topLeftY, width: $0.width, height: $0.height)
        }
        // AX geometry events invalidate the cache after every layout. Read native
        // bounds once at departure, rather than skipping motion when that cache is cold.
        let nativeStart = runtime.windowServer.frame(id)
        // Travel directly from the actual window position to the tile. An ongoing
        // glide keeps its latest frame when retargeted, without a synthetic waypoint.
        let start = windowMotionDeparture(inFlight: frames[id],
                                          nativeFrame: nativeStart,
                                          cachedFrame: cachedStart)
        if !snap, let start, landed.matches(id, asked: target, actual: start) {
            cancel(id)
            return
        }
        cancel(id)
        guard !snap, config.animations.enabled, config.animations.durationMs > 0,
              TrayMenuModel.shared.isEnabled, !WindowBorderController.shared.isMissionControlActive,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !isUnitTest, let start, start != target, !window.isHiddenInCorner else {
            window.setAxFrame(target.origin, target.size)
            return
        }
        WindowRecoveryController.shared.recordBeforeMutation(window, originalRect: window.lastKnownActualRect)
        window.suspendMinimumObservationForMotion()
        let motion = WindowMotionFrame(start: start, target: target)
        let baselineDuration = Double(config.animations.durationMs) / 1000
        let duration = windowMotionDuration(baseline: baselineDuration, from: start, to: target)
        let displayID = window.nodeMonitor?.displayUUID.flatMap { uuid in NSScreen.screens.first(where: { $0.displayUUID == uuid })?.displayId }
            ?? NSScreen.screens.first(where: { $0.frame.intersects(target) })?.displayId
            ?? NSScreen.screens.first?.displayId ?? CGDirectDisplayID(0)
        targets[id] = target
        // Safety net only: playback normally finishes by remaining distance.
        // Give the distance-aware duration generous room before forcing.
        let deadline = ProcessInfo.processInfo.systemUptime + duration * 3 + 1
        jobs[id] = Playback(window: window, motion: motion, baselineDuration: baselineDuration,
                            duration: duration, displayID: displayID, deadline: deadline)
        startClockIfNeeded(displayID, target: target)
        scheduleDeadline(for: displayID)
    }

    private func startClockIfNeeded(_ displayID: CGDirectDisplayID, target: CGRect) {
        guard displayClocks[displayID] == nil else { return }
        let screen = NSScreen.screens.first(where: { $0.displayId == displayID })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(target) })
            ?? NSScreen.main
        guard let screen else { finishAll(); return }
        let clock = WindowMotionClock(screen: screen) { [weak self] timestamp, duration in
            self?.tick(displayID: displayID, timestamp: timestamp, duration: duration)
        }
        displayClocks[displayID] = DisplayClockState(clock: clock)
    }

    private func tick(displayID: CGDirectDisplayID, timestamp: Double, duration: Double) {
        guard var clock = displayClocks[displayID] else { return }
        let dt = windowMotionFrameDelta(previous: clock.lastTick, current: timestamp, fallback: duration)
        clock.lastTick = timestamp
        displayClocks[displayID] = clock
        for (id, var playback) in Array(jobs) where playback.displayID == displayID {
            guard let window = playback.window, MacWindow.allWindowsMap[id] === window else { cancel(id); continue }
            guard TrayMenuModel.shared.isEnabled, !window.isHiddenInCorner,
                  currentlyManipulatedWithMouseWindowId != id,
                  !WindowRecoveryController.shared.suppressAutomaticFrameWrites,
                  !WindowBorderController.shared.isMissionControlActive else {
                window.lastAppliedLayoutPhysicalRect = nil
                cancel(id)
                continue
            }
            playback.elapsed += dt
            let raw = playback.motion.frame(elapsed: playback.elapsed, baselineDuration: playback.baselineDuration)
            // Finish by remaining distance, not by the nominal duration. The
            // spring is only partly settled at `duration`; ending there would
            // teleport the last stretch and read as a snap.
            if windowMotionFrameIsSettled(
                rawFrame: raw,
                target: playback.motion.target,
                elapsed: playback.elapsed,
                duration: playback.duration,
            ) || !config.animations.enabled || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let target = playback.motion.target
                window.setAxFrame(target.origin, target.size)
                jobs.removeValue(forKey: id)
                frames[id] = nil
                targets[id] = nil
                continue
            }
            jobs[id] = playback
            let frame = CGRect(x: raw.minX.rounded(), y: raw.minY.rounded(),
                               width: raw.width.rounded(), height: raw.height.rounded())
            if frames[id] == frame { continue }
            frames[id] = frame
            // Intermediate frames bypass minimum-size learning; only the final tile is observed.
            window.macApp.setAnimatedAxFrame(id, frame, session: playback.session)
        }
        retireClockIfIdle(displayID)
    }

    private func scheduleDeadline(for displayID: CGDirectDisplayID) {
        guard var clock = displayClocks[displayID] else { return }
        clock.deadlineTask?.cancel()
        let generation = clock.deadlineCounter.advance()
        let earliest = jobs.values.filter { $0.displayID == displayID }.map(\.deadline).min()
        guard let earliest else {
            displayClocks[displayID] = clock
            retireClockIfIdle(displayID)
            return
        }
        clock.deadlineTask = runtime.task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, earliest - ProcessInfo.processInfo.systemUptime))) }
            catch { return }
            guard let self, self.displayClocks[displayID]?.deadlineCounter.isCurrent(generation) == true else { return }
            self.finishExpired(displayID)
        }
        displayClocks[displayID] = clock
    }

    private func finishExpired(_ displayID: CGDirectDisplayID) {
        let now = ProcessInfo.processInfo.systemUptime
        for (id, playback) in Array(jobs) where playback.displayID == displayID && playback.deadline <= now {
            guard let window = playback.window, MacWindow.allWindowsMap[id] === window else { cancel(id); continue }
            window.setAxFrame(playback.motion.target.origin, playback.motion.target.size)
            jobs[id] = nil
            frames[id] = nil
            targets[id] = nil
        }
        scheduleDeadline(for: displayID)
        retireClockIfIdle(displayID)
    }

    private func retireClockIfIdle(_ displayID: CGDirectDisplayID) {
        guard !jobs.values.contains(where: { $0.displayID == displayID }),
              let clock = displayClocks.removeValue(forKey: displayID) else { return }
        clock.deadlineTask?.cancel()
        clock.clock.invalidate()
    }
}

/// A critically damped spring step from rest. Unlike a fixed-duration ease,
/// the shape is tied to elapsed time, so long moves keep their momentum and
/// short adjustments still settle quickly. The caller derives the spring
/// rate from the configured baseline and the actual travel distance.
func windowMotionSpringProgress(elapsed: Double, rate: Double) -> Double {
    let t = max(0, elapsed)
    let x = rate * t
    return 1 - exp(-x) * (1 + x)
}

/// Baseline configured duration -> spring rate. The baseline is the time by
/// which the spring should be well settled (~99%), not a hard finish line:
/// playback ends by remaining distance (see `windowMotionFrameIsSettled`)
/// so the last pixels are still traversed by the spring curve itself.
func windowMotionSpringRate(baselineDuration: Double) -> Double {
    guard baselineDuration > 0 else { return 0 }
    // At t = baseline, a critically damped spring is ~99% settled. Use the
    // root of 1 - e^-x(1+x) = 0.99 (x ≈ 6.64) rounded to a stable constant.
    return 6.6 / baselineDuration
}

/// A glide is settled when every edge is within a pixel of the target and
/// the move has run at least the nominal duration. Ending on distance —
/// rather than elapsed time — removes the visible snap at landing.
func windowMotionFrameIsSettled(rawFrame: CGRect, target: CGRect, elapsed: Double, duration: Double) -> Bool {
    guard elapsed >= duration else { return false }
    let settled = windowMotionNativeTarget(rawFrame)
    return abs(settled.minX - target.minX) <= 1
        && abs(settled.minY - target.minY) <= 1
        && abs(settled.width - target.width) <= 1
        && abs(settled.height - target.height) <= 1
}

/// Distance-aware duration for one glide. Short moves stay near the baseline;
/// long moves gain time sub-linearly, long enough to read as travel without
/// feeling laggy.
func windowMotionDuration(baseline: Double, from start: CGRect, to target: CGRect) -> Double {
    guard baseline > 0 else { return 0 }
    let centerDistance = hypot(target.midX - start.midX, target.midY - start.midY)
    let sizeDistance = hypot(target.width - start.width, target.height - start.height)
    let travel = max(centerDistance, sizeDistance)
    let extra = max(0, (travel - 240) / 2400)
    return baseline * (1 + min(extra, 1.35))
}

/// Compatibility curve used by tests/callers that only have normalized
/// progress. The live player uses the time-based spring above.
func windowMotionEasedProgress(_ progress: Double) -> Double {
    let t = min(1, max(0, progress))
    if t == 0 { return 0 }
    if t == 1 { return 1 }
    return 1 - pow(2.0, -10 * t)
}

/// AX clients commonly quantize geometry to whole points. Quantize the edges
/// once, before comparing targets, so fractional tiles cannot restart motion.
func windowMotionNativeTarget(_ frame: CGRect) -> CGRect {
    let x = frame.minX.rounded()
    let y = frame.minY.rounded()
    return CGRect(x: x, y: y, width: frame.maxX.rounded() - x, height: frame.maxY.rounded() - y)
}

/// A single refresh clock for all moving windows; invalidated immediately at rest.
@MainActor
private final class WindowMotionClock: NSObject {
    private var link: CADisplayLink?
    private let frame: (Double, Double) -> Void

    init(screen: NSScreen, frame: @escaping (Double, Double) -> Void) {
        self.frame = frame
        super.init()
        let link = screen.displayLink(target: self, selector: #selector(displayFrame))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func displayFrame(_ link: CADisplayLink) { frame(link.timestamp, link.duration) }

    func invalidate() {
        link?.invalidate()
        link = nil
    }
}

/// Advance on refresh ticks without jumping through a long main-thread stall.
func windowMotionFrameDelta(previous: Double?, current: Double, fallback: Double) -> Double {
    min(1.0 / 30, max(0, previous.map { current - $0 } ?? fallback))
}

/// Preserve the current animation frame, otherwise prefer authoritative native
/// geometry. A window on another display still departs from that display.
func windowMotionDeparture(inFlight: CGRect?, nativeFrame: CGRect?, cachedFrame: CGRect?) -> CGRect? {
    inFlight ?? nativeFrame ?? cachedFrame
}

/// Hidden windows retain their pending snap until their first settled layout.
struct WindowMotionDisplayPolicy {
    private var pending = Set<UInt32>()
    private var changing = false

    mutating func snapOnNextLayout(_ id: UInt32) { pending.insert(id) }

    mutating func screensChanged(windowIds: Set<UInt32>) {
        pending.formUnion(windowIds)
        changing = true
    }

    mutating func screensSettled() { changing = false }

    var isChanging: Bool { changing }

    mutating func forget(_ id: UInt32) { pending.remove(id) }

    mutating func shouldSnap(_ id: UInt32) -> Bool {
        if changing { return true }
        return pending.remove(id) != nil
    }
}

/// Quantized or refused sizes can settle away from the requested frame.
struct WindowMotionRestingFrames {
    private var values: [UInt32: (asked: CGRect, got: CGRect)] = [:]
    mutating func record(_ id: UInt32, asked: CGRect, got: CGRect) { values[id] = (asked, got) }
    mutating func forget(_ id: UInt32) { values[id] = nil }
    mutating func removeAll() { values.removeAll() }
    func matches(_ id: UInt32, asked: CGRect, actual: CGRect) -> Bool {
        guard let value = values[id], value.asked == asked else { return false }
        return abs(value.got.minX - actual.minX) <= 1 && abs(value.got.minY - actual.minY) <= 1 &&
            abs(value.got.width - actual.width) <= 1 && abs(value.got.height - actual.height) <= 1
    }
}
