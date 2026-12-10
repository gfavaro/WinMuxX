import AppKit
import Common
import SwiftUI

extension WorkspaceSidebarView {
    func sidebarContent(expansionProgress: CGFloat) -> some View {
        let isCompact = expansionProgress < workspaceSidebarRowsRevealProgress
        let leadingInset = workspaceSidebarOuterLeadingPadding(isCompact: isCompact)
        let trailingInset = workspaceSidebarOuterTrailingPadding(isCompact: isCompact)
        let showsMonitorSelector = !isCompact && shouldShowTopFilterBar
        let projectSwipeDirection = workspaceSidebarProjectSwipeDirection(
            horizontalTranslation: projectSwipeTranslation,
            verticalTranslation: 0,
            minimumDistance: 1,
        )
        let activeProjectIndex = projectPagerDisplayIndex
        let hasSwipeTarget = projectSwipeDirection.flatMap { direction in
            workspaceSidebarProjectIndexAfterSwipe(
                currentIndex: activeProjectIndex,
                projectCount: snapshot.projects.count,
                direction: direction,
            )
        } != nil
        let projectSwitchProgress = hasSwipeTarget
            ? workspaceSidebarProjectSwipeSwitchProgress(distance: abs(projectSwipeTranslation))
            : 0
        let visibleWorkspacesByProject = workspaceSidebarVisibleWorkspacesByProject(
            workspaces: snapshot.workspaces,
            selectedScopeId: snapshot.selectedMonitorScopeId,
            focusedMonitorScopeId: snapshot.focusedMonitorScopeId,
            browsedProjectId: browsedProjectId,
        )
        let filteredWorkspacesByProject = workspaceSidebarFilteredWorkspacesByProject(
            visibleWorkspacesByProject,
            projects: snapshot.projects,
            query: searchText,
        )

        return VStack(alignment: .leading, spacing: 0) {
            if showsMonitorSelector {
                monitorSelectorSection(
                    expansionProgress: expansionProgress,
                    leadingInset: leadingInset,
                    trailingInset: trailingInset,
                )
            }

            if !isCompact, !showsQuickSettings, isSearchEditing || !searchText.isEmpty {
                sidebarSearchSection(
                    expansionProgress: expansionProgress,
                    leadingInset: leadingInset,
                    trailingInset: trailingInset,
                )
            }

            if expansionProgress >= workspaceSidebarRowsRevealProgress, showsQuickSettings {
                WorkspaceSidebarQuickSettingsView(
                    sectionWidth: workspaceSidebarSectionWidth(expansionProgress, layout: snapshot.configuration),
                    expansionProgress: expansionProgress,
                    onClose: { setQuickSettingsVisible(false) },
                )
                .frame(maxHeight: .infinity, alignment: .topLeading)
            } else {
                projectPagerContent(
                    expansionProgress: expansionProgress,
                    leadingInset: leadingInset,
                    trailingInset: trailingInset,
                    topPadding: showsMonitorSelector ? 0 : snapshot.configuration.topPadding,
                    visibleWorkspacesByProject: filteredWorkspacesByProject,
                    swipeDirection: projectSwipeDirection,
                )
                .frame(
                    width: workspaceSidebarContentFrameWidth(expansionProgress: expansionProgress),
                    alignment: .topLeading
                )
                .frame(maxHeight: .infinity, alignment: .topLeading)
            }

            if (isSidebarCollapsing && !isCompact) || (isSidebarExpanding && isCompact) {
                let compactProjectReserveHeight = min(
                    max(CGFloat(snapshot.projects.count) * workspaceSidebarProjectDotFrameHeight, workspaceSidebarPagerHeight),
                    workspaceSidebarProjectDotFrameHeight * 5
                )
                Color.clear
                    .frame(height: isCompact ? compactProjectReserveHeight + 8 : workspaceSidebarCollapseReservedProjectPagerHeight)
            } else {
                projectPagerSection(
                    expansionProgress: expansionProgress,
                    leadingInset: leadingInset,
                    trailingInset: trailingInset,
                    swipeDirection: projectSwipeDirection,
                    switchProgress: projectSwitchProgress,
                )
            }

            statusSection(
                expansionProgress: expansionProgress,
                isCompact: isCompact,
                leadingInset: leadingInset,
                trailingInset: trailingInset,
            )

            if !snapshot.configuration.showsClock {
                Color.clear
                    .frame(height: workspaceSidebarFooterBottomPadding(showsClock: false))
            }
        }
        .coordinateSpace(name: "workspaceSidebarContent")
        .onPreferenceChange(WorkspaceSidebarDropTargetPreferenceKey.self) { frames in
            actions.setDropTargets(frames)
        }
        .background {
            sidebarSurface(in: sidebarShape)
                .contentShape(Rectangle())
                .onTapGesture {
                    NotificationCenter.default.post(name: workspaceSidebarDismissProjectMenusNotification, object: nil)
                }
        }
        .overlay(alignment: snapshot.configuration.position == .left ? .trailing : .leading) {
            // A resting flat rail continues into the windows' edge, so it has no edge to mark.
            if !restingFlatRailJoinsWindows {
                Rectangle()
                    .fill(sidebarColors.separator)
                    .frame(width: 0.5)
            }
        }
        .clipShape(sidebarShape)
        .overlay {
            sidebarSwipeCaptureOverlay(expansionProgress: expansionProgress)
        }
    }
}

private let workspaceSidebarCollapseReservedProjectPagerHeight = (workspaceSidebarPagerHeight * 2) + 10

extension WorkspaceSidebarView {
    var shouldShowTopFilterBar: Bool {
        let hasFocusFilter = snapshot.monitorScopes.contains { $0.id == workspaceSidebarFocusedScopeId }
        let hasOtherProjects = snapshot.projects.contains { $0.id != snapshot.activeProjectId }
        return hasFocusFilter || hasOtherProjects
    }

    func workspaceSidebarSplitSectionWidth(expansionProgress: CGFloat) -> CGFloat {
        let sectionWidth = workspaceSidebarSectionWidth(expansionProgress, layout: snapshot.configuration)
        return (sectionWidth * 2) + workspaceSidebarSplitPaneGap
    }

    func workspaceSidebarContentFrameWidth(expansionProgress: CGFloat) -> CGFloat {
        guard browsedProjectId != nil else {
            return max(snapshot.visibleWidth, 0)
        }
        return workspaceSidebarSplitSectionWidth(expansionProgress: expansionProgress) +
            workspaceSidebarContentLeadingInset +
            workspaceSidebarContentTrailingInset
    }
}

let workspaceSidebarSplitPaneGap: CGFloat = 8
