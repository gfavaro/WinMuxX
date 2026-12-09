import Common

func lowestUnusedPositiveIndex(_ usedIndices: Set<Int>) -> Int {
    var candidate = 1
    while usedIndices.contains(candidate) {
        candidate += 1
    }
    return candidate
}

/// Skips names configuration assigns to another display, which could not show on `monitor`.
@MainActor
func nextAutomaticWorkspaceName(for monitor: Monitor) -> String {
    var candidate = 1
    while runtime.workspaces.workspaceIdByName[String(candidate)] != nil || isAssignedElsewhere(String(candidate), than: monitor) {
        candidate += 1
    }
    return String(candidate)
}

func parsePositiveWorkspaceDisplayIndex(_ workspaceName: String) -> Int? {
    guard let targetIndex = Int(workspaceName),
          targetIndex > 0,
          String(targetIndex) == workspaceName
    else {
        return nil
    }
    return targetIndex
}


extension Workspace {
    /// A named letter is a workspace identity, independent of numbered slots.
    @MainActor var explicitWorkspaceLetter: String? {
        guard !usesAutomaticDisplayName || isConfiguredPersistent,
              name.utf8.count == 1, let byte = name.lowercased().utf8.first,
              (97...122).contains(byte) else { return nil }
        return name.uppercased()
    }
}
