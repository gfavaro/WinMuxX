import Foundation
import TOMLKit

func settingsQuotedString(_ value: String) -> String {
    // JSON string quoting, as JSONEncoder with .withoutEscapingSlashes produces;
    // TOML basic strings accept the same escapes for the characters that need them.
    var result = "\""
    for scalar in value.unicodeScalars {
        switch scalar {
        case "\"": result += "\\\""
        case "\\": result += "\\\\"
        case "\n": result += "\\n"
        case "\r": result += "\\r"
        case "\t": result += "\\t"
        default:
            if scalar.value < 0x20 {
                result += String(format: "\\u%04x", scalar.value)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
    }
    return result + "\""
}

/// Array-table boundaries come from the existing quote-aware statement scanner.
/// Text outside the edited entry is never reconstructed from the parsed projection.
struct SettingsRuleDocument {
    struct Entry: Equatable {
        let range: Range<Int>
        let text: String
    }
    let text: String
    let entries: [Entry]

    init(_ text: String) {
        self.text = text
        let lines = text.components(separatedBy: "\n")
        let statements = settingsTomlStatements(lines)
        entries = statements.compactMap { statement in
            guard statement.arrayHeaderPath == ["on-window-detected"] else { return nil }
            let end = statements.first { next in
                guard next.start > statement.start else { return false }
                if next.arrayHeaderPath != nil { return true }
                guard let path = next.headerPath else { return false }
                return path.first != "on-window-detected"
            }?.start ?? lines.count
            let range = statement.start..<end
            return Entry(range: range, text: lines[range].joined(separator: "\n"))
        }
    }

    func adding(_ block: String, in current: String) throws -> String {
        let latest = SettingsRuleDocument(current)
        guard entries.map(\.text) == latest.entries.map(\.text) else { throw ConfigFileStore.Conflict() }
        var result = current
        if latest.entries.isEmpty, let value = try TOMLTable(string: current)["on-window-detected"] {
            // An explicit empty array is the ordinary empty state. Replace only that
            // assignment when adding the first array-table, retaining its comments.
            guard value.array?.isEmpty == true else { throw ConfigFileStore.Conflict() }
            result = removeSettingsConfigValue(in: current, section: nil, key: "on-window-detected")
        }
        return result + "\n\n" + block
    }

    func replacing(_ index: Int, with replacement: String?, in current: String) throws -> String {
        let latest = SettingsRuleDocument(current)
        guard entries.map(\.text) == latest.entries.map(\.text), latest.entries.indices.contains(index) else {
            throw ConfigFileStore.Conflict()
        }
        var lines = current.components(separatedBy: "\n")
        lines.replaceSubrange(latest.entries[index].range, with: replacement.map { $0.components(separatedBy: "\n") } ?? [])
        return lines.joined(separator: "\n")
    }

    func moving(_ index: Int, by offset: Int, in current: String) throws -> String {
        let latest = SettingsRuleDocument(current)
        let destination = index + offset
        guard entries.map(\.text) == latest.entries.map(\.text), entries.indices.contains(index),
              entries.indices.contains(destination), abs(offset) == 1 else { throw ConfigFileStore.Conflict() }
        var lines = current.components(separatedBy: "\n")
        // Replace from the end so earlier ranges remain stable.
        for i in [index, destination].sorted(by: >) {
            let other = i == index ? destination : index
            lines.replaceSubrange(latest.entries[i].range, with: entries[other].text.components(separatedBy: "\n"))
        }
        return lines.joined(separator: "\n")
    }

    static func editing(_ block: String, edits: [SettingsConfigEdit]) throws -> String {
        let lines = block.components(separatedBy: "\n")
        let statements = settingsTomlStatements(lines)
        guard statements.first?.arrayHeaderPath == ["on-window-detected"] else { throw ConfigFileStore.Conflict() }
        var local = lines
        local[0] = "# Rule"
        for statement in statements {
            guard let header = statement.headerPath, header.first == "on-window-detected" else { continue }
            let path = header.dropFirst()
            guard path == ["if"] else { throw ConfigFileStore.Conflict() }
            guard local[statement.start].trimmingCharacters(in: .whitespaces).hasPrefix("[on-window-detected.if]") else { throw ConfigFileStore.Conflict() }
            local[statement.start] = local[statement.start].replacingOccurrences(of: "[on-window-detected.if]", with: "[if]")
        }
        var result = applyingSettingsConfigEdits(edits, to: local.joined(separator: "\n")).components(separatedBy: "\n")
        for statement in settingsTomlStatements(result) where statement.headerPath == ["if"] {
            result[statement.start] = result[statement.start].replacingOccurrences(of: "[if]", with: "[on-window-detected.if]")
        }
        // The original header (including its comment) remains in place.
        guard let marker = result.firstIndex(of: "# Rule") else { throw ConfigFileStore.Conflict() }
        result.remove(at: marker)
        result.insert(lines[0], at: 0)
        return result.joined(separator: "\n")
    }
}
