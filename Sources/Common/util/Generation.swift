import Foundation

/// A monotonic token identifying one incarnation of an asynchronous owner:
/// a captured generation is still current only if no newer one superseded it.
/// Distinct from a bare `UInt64` so counters from different owners cannot be
/// compared by accident. Event records and persisted/debug surfaces use `.raw`.
public struct Generation: Hashable, Comparable, Sendable, CustomStringConvertible, ExpressibleByIntegerLiteral {
    public let raw: UInt64

    public init(raw: UInt64) {
        self.raw = raw
    }
    // Integer literals keep test fixtures and legacy call sites terse; values
    // derived from a counter should still go through `GenerationCounter`.
    public init(integerLiteral value: UInt64) {
        self.raw = value
    }

    public static let initial = Generation(raw: 0)

    public var description: String { String(raw) }

    public static func < (lhs: Generation, rhs: Generation) -> Bool {
        lhs.raw < rhs.raw
    }
}

/// A `Generation` source: `advance()` mints the next token; only the counter's
/// `current` token is current. Wraps with `&+` at `UInt64.max`, matching the
/// hand-rolled counters this replaces.
public struct GenerationCounter: Sendable {
    public private(set) var current: Generation

    public init(startingAt initial: Generation = .initial) {
        current = initial
    }

    @discardableResult
    public mutating func advance() -> Generation {
        current = Generation(raw: current.raw &+ 1)
        return current
    }

    public func isCurrent(_ generation: Generation) -> Bool {
        generation == current
    }
}
