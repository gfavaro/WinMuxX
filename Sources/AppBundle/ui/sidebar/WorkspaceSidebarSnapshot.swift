import CoreGraphics

struct WorkspaceSidebarSnapshot: Equatable {
    var workspaces: [WorkspaceSidebarWorkspaceViewModel]
    var projects: [WorkspaceSidebarProjectViewModel]
    var activeProjectId: WorkspaceProjectId
    var monitorScopes: [WorkspaceSidebarMonitorScopeViewModel]
    var selectedMonitorScopeId: String
    var targetMonitorScopeId: String
    var focusedMonitorScopeId: String
    var visibleWidth: CGFloat
    var hoveredWorkspaceName: String?
    var dropPreview: WorkspaceSidebarDropPreviewViewModel?
    var configuration: WorkspaceSidebarConfiguration
    var reorderPreview: WorkspaceSidebarReorderPreview? = nil
    var reorderDrag: WorkspaceSidebarReorderDragState? = nil

    static let empty = WorkspaceSidebarSnapshot(
        workspaces: [],
        projects: [],
        activeProjectId: workspaceProjectDefaultId,
        monitorScopes: [],
        selectedMonitorScopeId: workspaceSidebarDefaultScopeId,
        targetMonitorScopeId: workspaceSidebarDefaultScopeId,
        focusedMonitorScopeId: "",
        visibleWidth: 0,
        hoveredWorkspaceName: nil,
        dropPreview: nil,
        configuration: .empty,
    )
}

struct WorkspaceSidebarConfiguration: Equatable {
    var collapsedWidth: CGFloat
    var expandedWidth: CGFloat
    var topPadding: CGFloat
    var showMonitorSelector: Bool
    var showsClock: Bool
    var showsSeconds: Bool
    var showsDate: Bool
    var showsWeekday: Bool
    var showsStatusPills: Bool
    var theme: AppAppearance = .system
    var appearance: WorkspaceSidebarAppearance = .system
    var background: WorkspaceSidebarBackground = .sidebar
    var position: WorkspaceSidebarPosition = .left
    var heightMode: WorkspaceSidebarHeightMode? = nil
    var alwaysExpanded = false
    var menuBarBackground = false
    var frostedTint: WorkspaceSidebarFrostedTint = .automatic
    var chromeStyle: ChromeStyle
    var solidChromeColor: ChromeSolidColor
    var solidChromeCustomColor: String

    /// A flat rail, solid or made opaque by Reduce Transparency, can continue into the windows beside it
    /// without a seam; glass and the transparent rail cannot.
    func isFlat(reduceTransparency: Bool) -> Bool {
        chromeStyle == .solid || (appearance == .system && reduceTransparency)
    }

    func transparentExpansionProgress(visibleWidth: CGFloat) -> CGFloat {
        max(0, min(1, (visibleWidth - collapsedWidth) / max(1, expandedWidth - collapsedWidth)))
    }

    func usesWallpaperContrast(visibleWidth: CGFloat, reduceTransparency: Bool) -> Bool {
        appearance == .system
            && !reduceTransparency
            && frostedTint == .automatic
            && visibleWidth > 0
    }

    static let empty = WorkspaceSidebarConfiguration(
        collapsedWidth: 0,
        expandedWidth: 0,
        topPadding: 12,
        showMonitorSelector: false,
        showsClock: false,
        showsSeconds: false,
        showsDate: false,
        showsWeekday: false,
        showsStatusPills: false,
        chromeStyle: .liquidGlass,
        solidChromeColor: .midnight,
        solidChromeCustomColor: "#191B20",
    )
}

enum WorkspaceSidebarAction: Equatable {
    case selectWorkspace(String)
    case overrideWorkspaceInUse(String)
    case moveWorkspaceToDisplay(String, displayUUID: String?)
    case selectWindow(UInt32)
    case selectProject(WorkspaceProjectId)
    case createProject
    case renameProject(WorkspaceProjectId, displayName: String)
    case setProjectColor(WorkspaceProjectId, colorHex: String?)
    case deleteProject(WorkspaceProjectId)
    case selectMonitorScope(String)
    case createWorkspace(projectId: WorkspaceProjectId, monitorScopeId: String)
    case renameWorkspace(String, displayName: String)
    case resetWorkspaceLabel(String)
    case changeWorkspaceNumber(String)
    case deleteWorkspace(String)
    case moveWindow(UInt32, toWorkspace: String)
    case moveTabGroup(UInt32, toWorkspace: String)
    case moveWindowToNewWorkspace(UInt32, projectId: WorkspaceProjectId, monitorScopeId: String)
    case moveTabGroupToNewWorkspace(UInt32, projectId: WorkspaceProjectId, monitorScopeId: String)
    case previewWindowDrop(UInt32, target: WorkspaceSidebarDropTargetKind)
    case previewTabGroupDrop(UInt32, target: WorkspaceSidebarDropTargetKind)
    case clearDropPreview
}

struct WorkspaceSidebarActions {
    var send: @MainActor (WorkspaceSidebarAction) -> Void
    var setDropTargets: @MainActor ([WorkspaceSidebarDropTargetFrame]) -> Void
    var hoverWorkspace: @MainActor (String, Bool) -> Void
    var windowDragChanged: @MainActor (UInt32, CGPoint) -> Void
    var windowDragEnded: @MainActor (UInt32, CGPoint) -> Void
    var tabGroupDragChanged: @MainActor (UInt32, CGPoint) -> Void
    var tabGroupDragEnded: @MainActor (UInt32, CGPoint) -> Void
    var workspaceDragChanged: @MainActor (String, CGPoint) -> Void
    var workspaceDragChangedWithTranslation: @MainActor (String, CGPoint, CGSize) -> Void
    var workspaceDragEnded: @MainActor (String, CGPoint) -> Void

    init(
        send: @escaping @MainActor (WorkspaceSidebarAction) -> Void = { _ in },
        setDropTargets: @escaping @MainActor ([WorkspaceSidebarDropTargetFrame]) -> Void = { _ in },
        hoverWorkspace: @escaping @MainActor (String, Bool) -> Void = { _, _ in },
        windowDragChanged: @escaping @MainActor (UInt32, CGPoint) -> Void = { _, _ in },
        windowDragEnded: @escaping @MainActor (UInt32, CGPoint) -> Void = { _, _ in },
        tabGroupDragChanged: @escaping @MainActor (UInt32, CGPoint) -> Void = { _, _ in },
        tabGroupDragEnded: @escaping @MainActor (UInt32, CGPoint) -> Void = { _, _ in },
        workspaceDragChanged: @escaping @MainActor (String, CGPoint) -> Void = { _, _ in },
        workspaceDragChangedWithTranslation: @escaping @MainActor (String, CGPoint, CGSize) -> Void = { _, _, _ in },
        workspaceDragEnded: @escaping @MainActor (String, CGPoint) -> Void = { _, _ in }
    ) {
        self.send = send
        self.setDropTargets = setDropTargets
        self.hoverWorkspace = hoverWorkspace
        self.windowDragChanged = windowDragChanged
        self.windowDragEnded = windowDragEnded
        self.tabGroupDragChanged = tabGroupDragChanged
        self.tabGroupDragEnded = tabGroupDragEnded
        self.workspaceDragChanged = workspaceDragChanged
        self.workspaceDragChangedWithTranslation = workspaceDragChangedWithTranslation
        self.workspaceDragEnded = workspaceDragEnded
    }
}
