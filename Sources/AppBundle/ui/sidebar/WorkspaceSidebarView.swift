import AppKit
import Common
import SwiftUI

struct WorkspaceSidebarView: View {
    @Environment(\.colorSchemeContrast) var sidebarContrast
    @Environment(\.workspaceSidebarWallpaperSample) private var wallpaperSample
    @Environment(\.workspaceSidebarPreviewAccessibility) var previewAccessibility
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme
    var solidColorScheme: ColorScheme {
        workspaceSidebarSolidColorScheme(snapshot.configuration.resolvedSolidChromeColor)
    }
    var sidebarColors: WorkspaceSidebarPalette {
        WorkspaceSidebarPalette(appearance: snapshot.configuration.appearance, increasedContrast: sidebarContrast == .increased || previewAccessibility.increasedContrast, colorScheme: snapshot.configuration.appearance == .custom ? solidColorScheme : snapshot.configuration.theme.colorScheme(system: colorScheme))
    }
    let snapshot: WorkspaceSidebarSnapshot
    let actions: WorkspaceSidebarActions
    @State var projectSwipeTranslation: CGFloat = 0
    @State var projectSwipeStartProjectId: WorkspaceProjectId? = nil
    @State var projectSwipeDidCrossBreakPoint = false
    @State var projectPagerWidth: CGFloat = 0
    @State var browseMode: WorkspaceSidebarBrowseMode = .activeProject
    @State var isProjectMenuOpen = false
    @State var isSidebarCollapsing = false
    @State var isSidebarExpanding = false
    @State var renamingProjectId: WorkspaceProjectId? = nil
    @State var renamingProjectText = ""
    @State var renamingWorkspaceName: String? = nil
    @State var renamingWorkspaceText = ""
    @State var searchText = ""
    @State var isSearchEditing = false
    @State var searchUsesNativeEditor = false
    @State var searchEditingPanel: WorkspaceSidebarPanel? = nil
    @State var selectedSearchTarget: WorkspaceSidebarSearchSelection? = nil
    @State var lastProjectEdgeDragDirection: Int? = nil
    @State var lastProjectEdgeDragSwitchAt: Date = .distantPast
    @State var showsPinnedActiveWorkspaceForBrowsedProject = true
    @State var showsQuickSettings = false

    init(snapshot: WorkspaceSidebarSnapshot, actions: WorkspaceSidebarActions = WorkspaceSidebarActions()) {
        self.snapshot = snapshot
        self.actions = actions
    }

    var sidebarAlignment: Alignment { snapshot.configuration.position == .left ? .leading : .trailing }

    var body: some View {
        let collapsedWidth = snapshot.configuration.collapsedWidth
        let expandedWidth = snapshot.configuration.expandedWidth
        let expansionProgress = max(
            0,
            min(1, (snapshot.visibleWidth - collapsedWidth) / max(expandedWidth - collapsedWidth, 1)),
        )
        
        ZStack(alignment: sidebarAlignment) {
            sidebarContent(expansionProgress: expansionProgress)
                .frame(width: max(snapshot.visibleWidth, 0), alignment: .leading)
                .mask(alignment: sidebarAlignment) {
                    Rectangle()
                        .frame(width: max(snapshot.visibleWidth, 0))
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sidebarAlignment)
        .background(Color.clear)
        .background(WorkspaceSidebarMaterialGeometry(configuration: snapshot.configuration, wallpaperTone: wallpaperSample?.tone, contentColorScheme: colorScheme, visibleWidth: snapshot.visibleWidth)
            .allowsHitTesting(false))
        .overlay {
            if snapshot.configuration.heightMode == .centered {
                centeredContentMeasurement
            }
        }
        .transaction { transaction in
            if reduceMotion { transaction.animation = nil }
        }
        .environment(\.workspaceSidebarAppearance, snapshot.configuration.appearance)
        .modifier(WorkspaceSidebarColorScheme(appearance: snapshot.configuration.appearance, solidColorScheme: solidColorScheme, theme: snapshot.configuration.theme))
        .onChange(of: snapshot.visibleWidth) { _, visibleWidth in
            if visibleWidth <= collapsedWidth + 0.5 {
                resetTransientSidebarState()
                finishSidebarSearch(clearText: true)
            } else if visibleWidth >= collapsedWidth + 8 {
                isSidebarCollapsing = false
            }
            if visibleWidth >= expandedWidth - 0.5 {
                isSidebarExpanding = false
                beginSidebarSearchIfNeeded()
            }
        }
        .onChange(of: snapshot.activeProjectId) { _, projectId in
            debugLog(.sidebarProject, "snapshotActiveProjectChanged active=\(projectId.rawValue) visibleWidth=\(snapshot.visibleWidth) projects=\(snapshot.projects.map(\.id.rawValue))"
            )
            browseMode = .activeProject
            showsPinnedActiveWorkspaceForBrowsedProject = true
            finishProjectRename(cancelled: true)
            finishSidebarSearch(clearText: true)
            resetProjectSwipeWithoutAnimation()
        }
        .onChange(of: searchText) {
            selectFirstSearchTarget()
        }
        .onAppear {
            showSidebarEdgeHintIfNeeded()
        }
        .onChange(of: browseMode) { _, mode in
            guard snapshot.visibleWidth > collapsedWidth + 0.5,
                  let panel = WorkspaceSidebarPanel.panel(for: snapshot.targetMonitorScopeId)
            else { return }
            let targetWidth = mode.isSplit ? expandedWidth * 2 : expandedWidth
            debugLog(.sidebarHover, "browseProjectWidthChange panel=\(snapshot.targetMonitorScopeId) project=\(mode.otherProjectId?.rawValue ?? "nil") snapshotWidth=\(snapshot.visibleWidth) target=\(targetWidth) frame=\(panel.frame) mouse=\(NSEvent.mouseLocation)")
            panel.cancelExpansionWork()
            panel.state.isExpanded = true
            panel.splitBrowseCollapseSuppressedUntil = mode.isSplit ? Date().addingTimeInterval(0.65) : .distantPast
            isSidebarCollapsing = false
            isSidebarExpanding = false
            panel.animateVisibleSidebarWidth(targetWidth, animation: MotionToken.panel)
        }
        .onChange(of: snapshot.projects) {
            if let browsedProjectId, !snapshot.projects.contains(where: { $0.id == browsedProjectId }) {
                browseMode = .activeProject
            }
            if let renamingProjectId, !snapshot.projects.contains(where: { $0.id == renamingProjectId }) {
                finishProjectRename(cancelled: true)
            }
            if let renamingWorkspaceName, !snapshot.workspaces.contains(where: { $0.name == renamingWorkspaceName }) {
                finishWorkspaceRename(cancelled: true)
            }
            isProjectMenuOpen = false
            resetProjectSwipeWithoutAnimation()
        }
        .onReceive(NotificationCenter.default.publisher(for: workspaceSidebarWillCollapseNotification)) { notification in
            guard notificationPanel(from: notification)?.monitorScopeId == snapshot.targetMonitorScopeId else { return }
            guard snapshot.visibleWidth > collapsedWidth + 0.5 else {
                isSidebarCollapsing = false
                return
            }
            finishSidebarSearch(clearText: true)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.08)) {
                isProjectMenuOpen = false
                isSidebarCollapsing = true
                isSidebarExpanding = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: workspaceSidebarWillExpandNotification)) { notification in
            guard notificationPanel(from: notification)?.monitorScopeId == snapshot.targetMonitorScopeId else { return }
            isSidebarCollapsing = false
            isSidebarExpanding = true
            let panel = notificationPanel(from: notification)
            let generation = panel?.hoverRevealGeneration
            // Posted just before expandSidebar marks the panel expanded; check once it has.
            DispatchQueue.main.async {
                guard let panel, !panel.isRetired, panel.state.isExpanded,
                      panel.hoverRevealGeneration == generation else { return }
                beginSidebarSearchIfNeeded(panel: panel)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: workspaceSidebarCommandSearchKeyNotification)) { notification in
            guard let panel = notificationPanel(from: notification),
                  panel.monitorScopeId == snapshot.targetMonitorScopeId
            else { return }
            adoptCommandSidebarSearchIfNeeded(panel: panel)
        }
        .onReceive(NotificationCenter.default.publisher(for: workspaceSidebarDismissProjectMenusNotification)) { _ in
            if isProjectMenuOpen {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.10)) {
                    isProjectMenuOpen = false
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: workspaceSidebarDragPointerChangedNotification)) { notification in
            guard let pointer = workspaceSidebarDragPointer(from: notification) else { return }
            handleProjectEdgeDrag(pointer: pointer, expansionProgress: expansionProgress)
        }
        .onReceive(NotificationCenter.default.publisher(for: workspaceSidebarDragPointerEndedNotification)) { _ in
            resetProjectEdgeDrag()
        }
    }

}

extension WorkspaceSidebarView {
    var browsedProjectId: WorkspaceProjectId? {
        browseMode.otherProjectId
    }
}

private func workspaceSidebarDragPointer(from notification: Notification) -> CGPoint? {
    (notification.userInfo?[workspaceSidebarDragPointerUserInfoKey] as? NSValue)?.pointValue
}

private func notificationPanel(from notification: Notification) -> WorkspaceSidebarPanel? {
    notification.object as? WorkspaceSidebarPanel
}

struct WorkspaceSidebarContainerView: View {
    let state: WorkspaceSidebarPanelState
    let actions: WorkspaceSidebarActions

    var body: some View {
        let snapshot = workspaceSidebarSnapshot(shared: TrayMenuModel.shared, panel: state)
        Group {
            if state.contentLoaded {
                WorkspaceSidebarView(
                    snapshot: snapshot,
                    actions: actions
                )
            } else {
                Color.clear
            }
        }
        .modifier(WorkspaceSidebarWallpaperContrast(
            snapshot: snapshot,
            refreshGeneration: TrayMenuModel.shared.wallpaperRefreshGeneration
        ))
    }
}
extension WorkspaceSidebarView {
    @ViewBuilder
    func projectPageSlot(
        index: Int,
        project: WorkspaceSidebarProjectViewModel,
        displayIndex: Int,
        pageWidth: CGFloat,
        expansionProgress: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        topPadding: CGFloat,
        visibleWorkspacesByProject: [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]],
        swipeDirection: Int?,
    ) -> some View {
        if shouldRenderWorkspaceSidebarProjectPage(
            index: index,
            displayIndex: displayIndex,
            swipeDirection: swipeDirection,
            projectCount: snapshot.projects.count,
        ) {
            workspacePage(
                projectId: project.id,
                workspaces: visibleWorkspacesByProject[project.id] ?? [],
                expansionProgress: expansionProgress,
                leadingInset: leadingInset,
                trailingInset: trailingInset,
                topPadding: topPadding,
                isInteractive: index == displayIndex,
                showsPinnedActiveWorkspace: showsPinnedActiveWorkspaceForBrowsedProject,
                showsCreateWorkspace: browsedProjectId == nil,
                allowsActivation: allowsWorkspaceActivation(projectId: project.id),
            )
                    .frame(width: pageWidth, alignment: .topLeading)
                    .allowsHitTesting(index == displayIndex)
        } else {
            Color.clear
                .frame(width: pageWidth, alignment: .topLeading)
                .allowsHitTesting(false)
        }
    }

    func workspacePage(
        projectId: WorkspaceProjectId,
        workspaces: [WorkspaceSidebarWorkspaceViewModel],
        expansionProgress: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        topPadding: CGFloat,
        isInteractive: Bool,
        showsPinnedActiveWorkspace: Bool = true,
        showsCreateWorkspace: Bool = true,
        allowsActivation: Bool? = nil,
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                workspacePageContent(projectId: projectId, workspaces: workspaces, expansionProgress: expansionProgress,
                                 leadingInset: leadingInset, trailingInset: trailingInset, topPadding: topPadding,
                                 showsPinnedActiveWorkspace: showsPinnedActiveWorkspace, showsCreateWorkspace: showsCreateWorkspace,
                                 allowsActivation: allowsActivation)
            }
            .onChange(of: selectedSearchTarget) { _, target in
                guard isInteractive, let target,
                    workspaceSidebarSearchSelections(workspaces: workspaces, includeWorkspaceHeaders: true).contains(target) else { return }
                proxy.scrollTo(target, anchor: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    func workspacePageContent(
        projectId: WorkspaceProjectId, workspaces: [WorkspaceSidebarWorkspaceViewModel], expansionProgress: CGFloat,
        leadingInset: CGFloat, trailingInset: CGFloat, topPadding: CGFloat,
        showsPinnedActiveWorkspace: Bool = true, showsCreateWorkspace: Bool = true,
        allowsActivation: Bool? = nil, measuring: Bool = false
    ) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                let pinned = showsPinnedActiveWorkspace
                    ? pinnedActiveWorkspace(
                    displayedProjectId: projectId,
                    pageWorkspaces: workspaces
                )
                    : nil
                if let pinned {
                    workspaceSection(
                        workspace: pinned,
                        expansionProgress: expansionProgress,
                        emitsDropTarget: !measuring,
                        allowsWorkspaceActivation: false,
                        isPinnedActiveWorkspace: true,
                        projectContextLabel: projectName(snapshot.activeProjectId),
                        projectContextColor: projectColor(snapshot.activeProjectId)
                    )
                }
                if expansionProgress >= workspaceSidebarRowsRevealProgress,
                   workspaceSidebarShowsNoSearchMatches(query: searchText, pageWorkspaces: workspaces) {
                    HStack(spacing: 6) {
                        Text("No matches for \u{201C}\(searchText)\u{201D}")
                            .font(.system(size: 12))
                            .foregroundStyle(sidebarColors.text(opacity: 0.55))
                        Button("Clear") { finishSidebarSearch(clearText: true) }
                            .buttonStyle(.link)
                            .font(.system(size: 12))
                        if let otherProject = searchMatchProjectOutside(projectId) {
                            Button("Show in \(otherProject.displayName)") {
                                actions.send(.selectProject(otherProject.id))
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 12))
                        }
                        Spacer()
                    }
                    .padding(.horizontal, workspaceSidebarRowHorizontalPadding)
                    .padding(.vertical, 4)
                }
                ForEach(Array(workspaces.filter { $0.id != pinned?.id }.enumerated()), id: \.element.id) { index, workspace in
                    workspaceSection(
                        workspace: workspace,
                        expansionProgress: expansionProgress,
                        emitsDropTarget: !measuring,
                        allowsWorkspaceActivation: allowsActivation ?? allowsWorkspaceActivation(projectId: projectId),
                        isPinnedActiveWorkspace: false,
                        reorderNeighborOffset: reorderNeighborOffset(for: workspace, visibleIndex: index, pageWorkspaces: workspaces, pinned: pinned),
                        reorderNeighborDelay: reorderNeighborDelay(for: workspace, visibleIndex: index, pageWorkspaces: workspaces),
                        reorderLandingResidual: reorderLandingResidual(for: workspace, pageWorkspaces: workspaces),
                        reorderLandingGapHeight: reorderLandingGapHeight(for: workspace),
                        projectContextLabel: browsedProjectId != nil && projectId != snapshot.activeProjectId ? projectName(projectId) : nil,
                        projectContextColor: browsedProjectId != nil && projectId != snapshot.activeProjectId ? projectColor(projectId) : nil
                    )
                }
                if showsCreateWorkspace && !workspaceSidebarShowsCreateWorkspace(selectedScopeId: snapshot.selectedMonitorScopeId) {
                    Text("Showing this display only \u{2014} switch scope above to add workspaces.")
                        .font(.caption)
                        .foregroundStyle(sidebarColors.text(opacity: 0.55))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                if showsCreateWorkspace && workspaceSidebarShowsCreateWorkspace(selectedScopeId: snapshot.selectedMonitorScopeId) {
                    let createMonitorScopeId = workspaceSidebarWorkspaceCreateScope(
                        selectedScopeId: snapshot.selectedMonitorScopeId,
                        targetMonitorScopeId: snapshot.targetMonitorScopeId,
                        focusedScopeId: snapshot.focusedMonitorScopeId,
                    )
                    WorkspaceSidebarCreateWorkspaceSection(
                        projectId: projectId,
                        monitorScopeId: createMonitorScopeId,
                        dragPreview: snapshot.dropPreview,
                        expansionProgress: expansionProgress,
                        layout: snapshot.configuration,
                        emitsDropTarget: !measuring,
                        onCreateWorkspace: {
                            actions.send(.createWorkspace(
                                projectId: projectId,
                                monitorScopeId: createMonitorScopeId
                            ))
                        },
                        onDropPayload: { payload in
                            switch payload {
                                case .window(let windowId):
                                    actions.send(.moveWindowToNewWorkspace(
                                        windowId,
                                        projectId: projectId,
                                        monitorScopeId: createMonitorScopeId,
                                    ))
                                case .tabGroup(let representativeWindowId):
                                    actions.send(.moveTabGroupToNewWorkspace(
                                        representativeWindowId,
                                        projectId: projectId,
                                        monitorScopeId: createMonitorScopeId,
                                    ))
                            }
                        },
                        actions: actions,
                    )
                }
            }
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .padding(.top, topPadding)
            .padding(.bottom, 10)
    }

    /// Names the project each split pane shows; the active (left) pane is
    /// emphasized. Without this the two panes are indistinguishable except
    /// by their contents.
    @ViewBuilder
    func splitPaneHeader(
        projectId: WorkspaceProjectId,
        isActive: Bool,
        expansionProgress: CGFloat,
        topPadding: CGFloat,
        leadingPadding: CGFloat,
    ) -> some View {
        if expansionProgress >= workspaceSidebarRowsRevealProgress {
            HStack(spacing: 5) {
                Circle()
                    .fill(projectColor(projectId))
                    .frame(width: 6, height: 6)
                WorkspaceSidebarLabel(text: projectName(projectId), size: 11, weight: .semibold,
                    customColor: isActive ? sidebarColors.foreground : sidebarColors.text(opacity: 0.55))
            }
            .padding(.leading, leadingPadding)
            .padding(.top, topPadding)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(workspaceSidebarSplitPaneAccessibilityLabel(
                projectName: projectName(projectId), isActive: isActive))
        }
    }

    func splitWorkspacePage(
        activeProjectId: WorkspaceProjectId,
        browsedProjectId: WorkspaceProjectId,
        expansionProgress: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        topPadding: CGFloat,
        visibleWorkspacesByProject: [WorkspaceProjectId: [WorkspaceSidebarWorkspaceViewModel]],
    ) -> some View {
        let sectionWidth = workspaceSidebarSectionWidth(expansionProgress, layout: snapshot.configuration)
        // The pane header carries the top inset when shown; below the rows
        // reveal threshold there is no header, so the page keeps it.
        let pageTopPadding: CGFloat = expansionProgress >= workspaceSidebarRowsRevealProgress ? 0 : topPadding
        return HStack(alignment: .top, spacing: workspaceSidebarSplitPaneGap) {
            VStack(alignment: .leading, spacing: 2) {
                splitPaneHeader(projectId: activeProjectId, isActive: true,
                    expansionProgress: expansionProgress, topPadding: topPadding,
                    leadingPadding: leadingInset + workspaceSidebarRowHorizontalPadding)
                workspacePage(
                    projectId: activeProjectId,
                    workspaces: visibleWorkspacesByProject[activeProjectId] ?? [],
                    expansionProgress: expansionProgress,
                    leadingInset: leadingInset,
                    trailingInset: 0,
                    topPadding: pageTopPadding,
                    isInteractive: true,
                    showsPinnedActiveWorkspace: false,
                    showsCreateWorkspace: true,
                    allowsActivation: true,
                )
            }
            .frame(width: sectionWidth + leadingInset, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 2) {
                splitPaneHeader(projectId: browsedProjectId, isActive: false,
                    expansionProgress: expansionProgress, topPadding: topPadding,
                    leadingPadding: workspaceSidebarRowHorizontalPadding)
                workspacePage(
                    projectId: browsedProjectId,
                    workspaces: visibleWorkspacesByProject[browsedProjectId] ?? [],
                    expansionProgress: expansionProgress,
                    leadingInset: 0,
                    trailingInset: trailingInset,
                    topPadding: pageTopPadding,
                    isInteractive: true,
                    showsPinnedActiveWorkspace: false,
                    showsCreateWorkspace: true,
                    allowsActivation: false,
                )
            }
            .frame(width: sectionWidth + trailingInset, alignment: .topLeading)
        }
        .frame(
            width: workspaceSidebarSplitSectionWidth(expansionProgress: expansionProgress) + leadingInset + trailingInset,
            alignment: .topLeading
        )
    }

    /// Spaceman-style slide-aside while a workspace is being carried: cards
    /// between the origin and the landing slot shift by one dragged-card
    /// height (measured live, plus list spacing) so the gap opens exactly
    /// where the card will land. No valid landing slot → no displacement.
    /// `visibleIndex`/`pageWorkspaces` are this page's list (pinned card
    /// excluded); the pinned card itself never moves.
    private func reorderNeighborOffset(
        for workspace: WorkspaceSidebarWorkspaceViewModel,
        visibleIndex: Int,
        pageWorkspaces: [WorkspaceSidebarWorkspaceViewModel],
        pinned: WorkspaceSidebarWorkspaceViewModel?,
    ) -> CGFloat {
        guard let preview = snapshot.reorderPreview,
              preview.workspaceName != workspace.name,
              let sourceIndex = pageWorkspaces.firstIndex(where: { $0.name == preview.workspaceName }),
              let targetIndex = pageWorkspaces.firstIndex(where: { $0.name == preview.targetWorkspaceName }),
              let slotHeight = workspaceSidebarReorderSlotHeight(sourceName: preview.workspaceName)
        else { return 0 }
        _ = pinned
        let landingIndex = preview.placeAfter ? targetIndex + 1 : targetIndex
        return workspaceSidebarReorderNeighborOffset(
            cardIndex: visibleIndex,
            sourceIndex: sourceIndex,
            landingIndex: landingIndex,
            slotHeight: slotHeight,
        )
    }

    /// Ripple delay for this card's slide-aside, by slot distance from the
    /// landing point (0 for the dragged card and unaffected cards).
    private func reorderNeighborDelay(
        for workspace: WorkspaceSidebarWorkspaceViewModel,
        visibleIndex: Int,
        pageWorkspaces: [WorkspaceSidebarWorkspaceViewModel],
    ) -> Double {
        guard let preview = snapshot.reorderPreview,
              preview.workspaceName != workspace.name,
              let targetIndex = pageWorkspaces.firstIndex(where: { $0.name == preview.targetWorkspaceName })
        else { return 0 }
        let landingIndex = preview.placeAfter ? targetIndex + 1 : targetIndex
        return workspaceSidebarReorderNeighborDelay(distance: abs(visibleIndex - landingIndex))
    }

    /// Release-glide residual for the carried card: pointer translation
    /// minus the layout shift its landing slot will grant, so the card
    /// glides only the final stretch after commit. No landing slot (cancel)
    /// means the card glides home from the pointer position.
    private func reorderLandingResidual(
        for workspace: WorkspaceSidebarWorkspaceViewModel,
        pageWorkspaces: [WorkspaceSidebarWorkspaceViewModel],
    ) -> CGSize {
        guard let drag = snapshot.reorderDrag, drag.workspaceName == workspace.name else { return .zero }
        guard let preview = snapshot.reorderPreview,
              let sourceIndex = pageWorkspaces.firstIndex(where: { $0.name == preview.workspaceName }),
              let targetIndex = pageWorkspaces.firstIndex(where: { $0.name == preview.targetWorkspaceName }),
              let slotHeight = workspaceSidebarReorderSlotHeight(sourceName: preview.workspaceName)
        else { return drag.translation }
        let landingIndex = preview.placeAfter ? targetIndex + 1 : targetIndex
        return workspaceSidebarReorderReleaseResidual(
            translation: drag.translation,
            landingDeltaHeight: CGFloat(landingIndex - sourceIndex) * slotHeight,
        )
    }

    /// Landing-gap height for the insertion indicator on the preview's
    /// target card: the measured slot height the slide-aside opened.
    private func reorderLandingGapHeight(for workspace: WorkspaceSidebarWorkspaceViewModel) -> CGFloat {
        guard let preview = snapshot.reorderPreview,
              preview.targetWorkspaceName == workspace.name,
              let slotHeight = workspaceSidebarReorderSlotHeight(sourceName: preview.workspaceName)
        else { return 0 }
        return slotHeight
    }

    /// Measured height of the dragged card plus the 6pt list spacing, from
    /// the live drop-target frames. Nil until frames publish (first frame of
    /// a drag), which simply means no slide-aside for that instant.
    private func workspaceSidebarReorderSlotHeight(sourceName: String) -> CGFloat? {
        workspaceSidebarDropTargets.first {
            if case .workspace(let name) = $0.kind { return name == sourceName }
            return false
        }.map { $0.rect.height + 6 }
    }

    @ViewBuilder
    private func workspaceSection(
        workspace: WorkspaceSidebarWorkspaceViewModel,
        expansionProgress: CGFloat,
        emitsDropTarget: Bool,
        allowsWorkspaceActivation: Bool,
        isPinnedActiveWorkspace: Bool,
        reorderNeighborOffset: CGFloat = 0,
        reorderNeighborDelay: Double = 0,
        reorderLandingResidual: CGSize = .zero,
        reorderLandingGapHeight: CGFloat = 0,
        projectContextLabel: String? = nil,
        projectContextColor: Color? = nil
    ) -> some View {
        let isFromOtherDisplay = false
        let isInUseOnOtherDisplay = allowsWorkspaceActivation &&
            !isPinnedActiveWorkspace &&
            workspaceSidebarWorkspaceIsOnOtherDisplay(
                workspace,
                selectedScopeId: snapshot.targetMonitorScopeId
            )
        WorkspaceSidebarWorkspaceSection(
            workspace: workspace,
            dragPreview: snapshot.dropPreview,
            // Per-section filtering: only the carried card receives the live
            // drag state (changing every event), only source/target receive
            // the preview. Bystanders get a stable bool instead, so their
            // bodies are skipped between slot changes during a drag.
            reorderPreview: (snapshot.reorderPreview?.workspaceName == workspace.name
                || snapshot.reorderPreview?.targetWorkspaceName == workspace.name) ? snapshot.reorderPreview : nil,
            reorderDrag: snapshot.reorderDrag?.workspaceName == workspace.name ? snapshot.reorderDrag : nil,
            reorderActive: snapshot.reorderDrag != nil || snapshot.reorderPreview != nil,
            reorderNeighborOffset: reorderNeighborOffset,
            reorderNeighborDelay: reorderNeighborDelay,
            reorderLandingResidual: reorderLandingResidual,
            reorderLandingGapHeight: reorderLandingGapHeight,
            expansionProgress: expansionProgress,
            layout: snapshot.configuration,
            emitsDropTarget: emitsDropTarget,
            isFromOtherDisplay: isFromOtherDisplay,
            isInUseOnOtherDisplay: isInUseOnOtherDisplay,
            isShownOnOtherDisplay: workspaceSidebarWorkspaceIsShownOnOtherDisplay(
                workspace, selectedScopeId: snapshot.targetMonitorScopeId),
            isOnFocusedMonitor: workspace.monitorScopeId == snapshot.focusedMonitorScopeId,
            allowsWorkspaceActivation: allowsWorkspaceActivation,
            isPinnedActiveWorkspace: isPinnedActiveWorkspace,
            isActiveOnTargetMonitor: workspace.monitorScopeId == snapshot.targetMonitorScopeId && workspace.isVisible,
            projectContextLabel: projectContextLabel,
            projectContextColor: projectContextColor,
            renamingWorkspaceName: $renamingWorkspaceName,
            renamingWorkspaceText: $renamingWorkspaceText,
            onBeginRenameWorkspace: {
                beginWorkspaceRename(workspace)
            },
            onCommitRenameWorkspace: {
                finishWorkspaceRename()
            },
            onCancelRenameWorkspace: {
                finishWorkspaceRename(cancelled: true)
            },
            selectedSearchTarget: isSearchEditing ? selectedSearchTarget : nil,
            isSearchFiltering: !searchText.isEmpty,
            searchTerms: workspaceSidebarSearchTerms(searchText),
            actions: actions,
            hoveredWorkspaceName: snapshot.hoveredWorkspaceName,
        )
    }

    func allowsWorkspaceActivation(projectId: WorkspaceProjectId) -> Bool {
        snapshot.selectedMonitorScopeId == workspaceSidebarDefaultScopeId &&
            browsedProjectId == nil &&
            projectId == snapshot.activeProjectId
    }

    private func projectColorHex(_ projectId: WorkspaceProjectId) -> String? {
        snapshot.projects.first { $0.id == projectId }?.colorHex
    }

    private func projectName(_ projectId: WorkspaceProjectId) -> String {
        snapshot.projects.first { $0.id == projectId }?.displayName ?? "Project"
    }

    private func projectColor(_ projectId: WorkspaceProjectId) -> Color {
        workspaceSidebarProjectColor(projectId: projectId, configuredHex: projectColorHex(projectId))
    }

    private func pinnedActiveWorkspace(
        displayedProjectId: WorkspaceProjectId,
        pageWorkspaces: [WorkspaceSidebarWorkspaceViewModel]
    ) -> WorkspaceSidebarWorkspaceViewModel? {
        guard browsedProjectId != nil,
              displayedProjectId != snapshot.activeProjectId,
              !pageWorkspaces.contains(where: { workspaceIsActiveOnTargetMonitor($0) }),
              let focusedWorkspace = snapshot.workspaces.first(where: { workspaceIsActiveOnTargetMonitor($0) }),
              workspaceSidebarWorkspaceMatchesScope(
                focusedWorkspace,
                selectedScopeId: snapshot.selectedMonitorScopeId,
                focusedMonitorScopeId: snapshot.focusedMonitorScopeId
              )
        else {
            return nil
        }
        return focusedWorkspace
    }

    private func workspaceIsActiveOnTargetMonitor(_ workspace: WorkspaceSidebarWorkspaceViewModel) -> Bool {
        workspace.isVisible && workspace.monitorScopeId == snapshot.targetMonitorScopeId
    }
}
