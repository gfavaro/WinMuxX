import AppKit
import Common
import HotKey
import TOMLKit

struct SequenceBinding: Equatable, Sendable {
    /// Ordered keys pressed in succession (e.g. `g-w-1` -> [g, w, 1]).
    let path: [Key]
    let commands: [any Command]
    let descriptionWithKeyNotation: String

    var prefix: Key { path[0] }
    var key: Key { path[path.count - 1] }

    static func == (lhs: SequenceBinding, rhs: SequenceBinding) -> Bool {
        lhs.path == rhs.path &&
            lhs.descriptionWithKeyNotation == rhs.descriptionWithKeyNotation &&
            lhs.commands.count == rhs.commands.count &&
            zip(lhs.commands, rhs.commands).allSatisfy { $0.equals($1) }
    }
}

/// Try to parse a binding as a sequence (e.g. `esc-h` or `g-w-1`).
/// Returns `.success` only if every segment before the last is NOT a
/// modifier but IS a known key name (like `esc` or `g`).
func tryParseSequenceBinding(
    _ raw: String,
    _ backtrace: TomlBacktrace,
    _ mapping: [String: Key]
) -> ParsedToml<[Key]> {
    let rawKeys = raw.split(separator: "-").map(String.init)
    guard rawKeys.count >= 2 else {
        return .failure(.semantic(backtrace, "Sequence bindings require at least two keys separated by '-'"))
    }

    // If the first part is a known modifier, this is a chord binding, not a sequence
    if modifiersMap[rawKeys[0]] != nil {
        return .failure(.semantic(backtrace, "'\(raw)' is a chord binding, not a sequence"))
    }

    var path: [Key] = []
    for (segment, name) in rawKeys.enumerated() {
        guard let key = mapping[name] else {
            let what = segment == 0 ? "prefix key" : "key"
            return .failure(.semantic(backtrace, "Can't parse the \(what) '\(name)' in '\(raw)' binding"))
        }
        path.append(key)
    }
    return .success(path)
}
