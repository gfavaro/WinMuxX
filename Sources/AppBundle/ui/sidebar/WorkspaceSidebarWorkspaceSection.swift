import AppKit
import Common
import SwiftUI

struct WorkspaceSidebarWorkspaceSection: View {
    @SidebarColors var sidebarColors: WorkspaceSidebarPalette
    let workspace: WorkspaceSidebarWorkspaceViewModel
    let dragPreview: WorkspaceSidebarDropPreviewViewModel?
    var reorderPreview: WorkspaceSidebarReorderPreview? = nil
    var reorderDrag: WorkspaceSidebarReorderDragState? = nil
    /// Any reorder drag is active (stable bool for bystander dimming).
    var reorderActive: Bool = false
    /// Slide-aside displacement while another workspace is carried past this card.
    var reorderNeighborOffset: CGFloat = 0
    /// Ripple delay for this card's slide-aside, by distance from the landing.
    var reorderNeighborDelay: Double = 0
    /// For the carried card: landing-adjusted offset still to glide after drop.
    var reorderLandingResidual: CGSize = .zero
    /// Landing-gap height for the insertion indicator (target card only).
    var reorderLandingGapHeight: CGFloat = 0
    let expansionProgress: CGFloat
    let layout: WorkspaceSidebarConfiguration
    let emitsDropTarget: Bool
    let isFromOtherDisplay: Bool
    let isInUseOnOtherDisplay: Bool
    /// The workspace another display is showing now; the row names that display.
    var isShownOnOtherDisplay = false
    let isOnFocusedMonitor: Bool
    let allowsWorkspaceActivation: Bool
    let isPinnedActiveWorkspace: Bool
    let isActiveOnTargetMonitor: Bool
    let projectContextLabel: String?
    let projectContextColor: Color?
    @Binding var renamingWorkspaceName: String?
    @Binding var renamingWorkspaceText: String
    let onBeginRenameWorkspace: @MainActor () -> Void
    let onCommitRenameWorkspace: @MainActor () -> Void
    let onCancelRenameWorkspace: @MainActor () -> Void
    let selectedSearchTarget: WorkspaceSidebarSearchSelection?
    let isSearchFiltering: Bool
    var searchTerms: [String] = []
    let actions: WorkspaceSidebarActions
    /// Last header click, for double-click-to-rename (timestamp in the button action).
    @State var lastHeaderClickAt: Date? = nil

    var hoveredWorkspaceName: String? = nil
    var isHovered: Bool { hoveredWorkspaceName == workspace.name }
    @State var hoveredWindowId: UInt32? = nil
    @State var hoveredTabGroupId: UInt32? = nil
    @State var isDropTargeted = false
    @State var isDropSettling = false
    @State var reorderReleaseOffset: CGSize = .zero
    @State var reorderReleaseTask: Task<Void, Never>?
    @State var lastReorderDragTranslation: CGSize = .zero
    @State var lastReorderReleaseResidual: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var compactMetrics: WorkspaceSidebarCompactMetrics { WorkspaceSidebarCompactMetrics(width: layout.collapsedWidth) }
    var headerHeight: CGFloat { isRenamingWorkspace && !isCompact ? 56 : isCompact ? compactMetrics.headerHeight : workspaceSidebarWorkspaceSectionHeaderHeight } // 56 fits the two-row rename editor
    let rowHeight: CGFloat = workspaceSidebarWorkspaceRowHeight

    var contentWidth: CGFloat { workspaceSidebarContentWidth(expansionProgress, layout: layout) }
    var sectionWidth: CGFloat { workspaceSidebarSectionWidth(expansionProgress, layout: layout) }
    var isCompact: Bool { expansionProgress < workspaceSidebarRowsRevealProgress }
    var showsWindowRows: Bool { expansionProgress >= workspaceSidebarRowsRevealProgress }
    var isDropTarget: Bool { dragPreview?.targetWorkspaceName == workspace.name }
    var activeSidebarDragSourceWindowId: UInt32? { dragPreview?.sourceWindowId }
    var isSearchSelectedWorkspace: Bool { selectedSearchTarget == .workspace(workspace.name) }
    var isRenamingWorkspace: Bool { renamingWorkspaceName == workspace.name }

    var headerTitleText: String { let label = workspace.sidebarLabel.trimmingCharacters(in: .whitespacesAndNewlines); return label.isEmpty || parsePositiveWorkspaceDisplayIndex(label) != nil ? workspaceTitle(workspace.displayName) : label }
    var hasRemovableLabel: Bool { let label = workspace.sidebarLabel.trimmingCharacters(in: .whitespacesAndNewlines); return !label.isEmpty && parsePositiveWorkspaceDisplayIndex(label) == nil }

    var inUseOnOtherDisplayText: String {
        if let monitorName = workspace.monitorName, !monitorName.isEmpty {
            return "On \(monitorName). Bring here?"
        }
        return "On another display. Bring here?"
    }
    var sectionShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: workspaceSidebarSectionCornerRadius, style: .continuous)
    }

    var body: some View {
        interactiveSectionContent
            .id(WorkspaceSidebarSearchSelection.workspace(workspace.name))
            .padding(.vertical, isCompact ? 3 : 4)
            .padding(.horizontal, isCompact ? compactMetrics.innerInset : workspaceSidebarSectionInnerHorizontalInset)
            .frame(width: sectionWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .onChange(of: reorderDragTranslation) { handleReorderDragTranslationChange($0) }
            .contentShape(Rectangle())
            .contextMenu {
                if let display = workspace.monitorName, !display.isEmpty {
                    Text("Assigned display: \(display)")
                }
                if allowsWorkspaceActivation && sortedMonitors.count > 1 {
                    Menu("Move to Display") {
                        ForEach(Array(sortedMonitors.enumerated()), id: \.offset) { _, monitor in
                            Button(monitor.name) {
                                actions.send(.moveWorkspaceToDisplay(workspace.name,
                                    displayUUID: monitor.displayUUID))
                            }
                        }
                    }
                    Divider()
                }
                if allowsWorkspaceActivation && (isFromOtherDisplay || isInUseOnOtherDisplay) {
                    Button("Bring Here") { actions.send(.overrideWorkspaceInUse(workspace.name)) }
                        .help("Bring this workspace to this display")
                    Divider()
                }
                Button("Rename Workspace") { debugLog(.sidebarRename, "workspaceContextRename workspace=\(workspace.name)"); onBeginRenameWorkspace() }
                Button("Set Shortcut…") { onBeginRenameWorkspace() }.help("Opens the rename editor with the Go shortcut recorder")
                if hasRemovableLabel {
                    Button("Remove Label") { actions.send(.resetWorkspaceLabel(workspace.name)) }
                }
                Divider()
                if let target = Workspace.existing(byName: workspace.name), !target.isConfiguredPersistent,
                   automaticWorkspaceDisplayIndex(target, focusedWorkspace: focus.workspace) != nil {
                    Button("Change Number…") { actions.send(.changeWorkspaceNumber(workspace.name)) }
                }
                Button("Delete Workspace", role: .destructive) { actions.send(.deleteWorkspace(workspace.name)) }
            }
            .onDrop(of: [workspaceSidebarDragPayloadType], delegate: WorkspaceSidebarDropDelegate(
                target: .workspace(workspace.name),
                actions: actions,
                performPayloadDrop: handlePayloadDrop,
                isTargeted: $isDropTargeted,
                isSettling: $isDropSettling,
            ))
            .help(isInUseOnOtherDisplay ? inUseOnOtherDisplayText : headerTitleText)
            .zIndex(isReorderDragSource ? 10 : (isDropTarget ? 1 : 0))
            .animation(reduceMotion ? workspaceSidebarReducedMotionHoverAnimation : workspaceSidebarHoverAnimation, value: isHovered)
            .animation(reduceMotion ? workspaceSidebarReducedMotionHoverAnimation : workspaceSidebarHoverAnimation, value: hoveredWindowId)
            .animation(reduceMotion ? workspaceSidebarReducedMotionHoverAnimation : workspaceSidebarHoverAnimation, value: hoveredTabGroupId)
            .animation(reduceMotion ? workspaceSidebarReducedMotionHoverAnimation : workspaceSidebarHoverAnimation, value: isOnFocusedMonitor)
            .background {
                ZStack {
                    sectionBackground
                    if !isCompact && allowsWorkspaceActivation {
                        sectionActivationButton
                    }
                }
            }
            .onHover { hover in
                actions.hoverWorkspace(workspace.name, hover)
            }
            .overlay(alignment: reorderPreview?.placeAfter == true ? .bottom : .top) {
                WorkspaceSidebarReorderLandingSlot(preview: reorderPreview, workspaceName: workspace.name, gapHeight: reorderLandingGapHeight)
            }
            // Quick fade synced with the near-instant neighbor slide.
            .animation(reduceMotion ? nil : Animation.easeOut(duration: 0.12), value: reorderPreview?.targetWorkspaceName)
            .background {
                GeometryReader { geometry in
                    // Publish the RESTING frame: visual offsets (carried,
                    // release glide, slide-aside) are subtracted back out so
                    // drop targets stay on the resting layout.
                    Color.clear.preference(
                        key: WorkspaceSidebarDropTargetPreferenceKey.self,
                        value: emitsDropTarget ? [WorkspaceSidebarDropTargetFrame(
                            kind: .workspace(workspace.name),
                            frame: geometry.frame(in: .named("workspaceSidebarContent"))
                                .offsetBy(
                                    dx: -((reorderDragTranslation?.width ?? 0) + reorderReleaseOffset.width),
                                    dy: -((reorderDragTranslation?.height ?? 0) + reorderReleaseOffset.height + reorderNeighborOffset),
                                ),
                        )] : [],
                    )
                }
            }
            // Outermost: transforms wrap the ENTIRE card incl. backgrounds.
            .modifier(WorkspaceSidebarSectionAnimations(
                dragPreview: dragPreview,
                reorderPreview: reorderPreview,
                reorderNeighborOffset: reorderNeighborOffset,
                reorderNeighborDelay: reorderNeighborDelay,
                isReorderDragSource: isReorderDragSource,
                isReorderActive: isAnyReorderActive,
                expansionProgress: expansionProgress,
                carriedOffset: CGSize(
                    width: (reorderDragTranslation?.width ?? 0) + reorderReleaseOffset.width,
                    height: (reorderDragTranslation?.height ?? 0) + reorderReleaseOffset.height + reorderNeighborOffset,
                ),
                opacityFactor: compactFocusOpacity * (isReorderDragSource ? 1 : (isAnyReorderActive ? 0.82 : 1)),
                liftScale: reduceMotion || !isReorderDragSource ? 1 : 1.03,
                shadowColor: isReorderDragSource
                    ? sidebarColors.foreground.opacity(0.28)
                    : (isDropTarget ? sidebarColors.foreground.opacity(0.16) : .clear),
                shadowRadius: isReorderDragSource ? 16 : (isDropTarget ? 12 : 0),
                shadowY: isReorderDragSource ? 8 : 0,
            ))
    }
}
/// Double-click = a previous header click less than 0.4s ago (pure/testable).
func workspaceSidebarIsDoubleClick(_ lastClickAt: Date?, now: Date) -> Bool {
    guard let lastClickAt else { return false }
    return now.timeIntervalSince(lastClickAt) < 0.4
}

extension WorkspaceSidebarWorkspaceSection {
    /// Clicking another card commits the active rename first (Finder-style).
    private func commitOtherWorkspaceRenameIfNeeded() {
        if let renamingWorkspaceName, renamingWorkspaceName != workspace.name { onCommitRenameWorkspace() }
    }

    func handleSectionClick() {
        commitOtherWorkspaceRenameIfNeeded()
        guard allowsWorkspaceActivation else { return }
        if shouldHandleWorkspaceSidebarActivation(
            isEditing: false,
            isSidebarDragInProgress: isWorkspaceSidebarDragInProgress()
        ) {
            actions.send(.selectWorkspace(workspace.name))
        }
    }

    /// Header click: a second click within the interval renames; single clicks focus.
    func handleHeaderClick(now: Date = Date()) {
        if workspaceSidebarIsDoubleClick(lastHeaderClickAt, now: now) {
            lastHeaderClickAt = nil
            handleHeaderDoubleClick()
            return
        }
        lastHeaderClickAt = now
        handleSectionClick()
    }

    /// Double-click / VoiceOver Rename: begin renaming (no-op while renaming).
    func handleHeaderDoubleClick() {
        guard !isRenamingWorkspace else { return }
        onBeginRenameWorkspace()
    }

    func handlePayloadDrop(_ payload: WorkspaceSidebarDragPayload) {
        guard !workspaceSidebarPayload(payload, comesFromWorkspace: workspace.name) else {
            actions.send(.clearDropPreview)
            WindowDragCursorProxyPanel.shared.hide()
            NoticePanel.shared.show(title: "Already here", body: "That window is already on this workspace.", seconds: 2.5)
            return
        }
        let payloadWindowId: UInt32 = switch payload {
            case .window(let id): id
            case .tabGroup(let id): id
        }
        if let sourceWorkspace = Window.get(byId: payloadWindowId)?.nodeWorkspace,
           sourceWorkspace.projectId != workspace.projectId {
            actions.send(.clearDropPreview)
            WindowDragCursorProxyPanel.shared.hide()
            NoticePanel.shared.show(title: "Different project", body: "Windows stay in their project.", seconds: 2.5)
            return
        }
        switch payload {
            case .window(let windowId):
                actions.send(.moveWindow(windowId, toWorkspace: workspace.name))
            case .tabGroup(let representativeWindowId):
                actions.send(.moveTabGroup(representativeWindowId, toWorkspace: workspace.name))
        }
    }
}

@MainActor
private func workspaceSidebarPayload(_ payload: WorkspaceSidebarDragPayload, comesFromWorkspace workspaceName: String) -> Bool {
    switch payload {
        case .window(let windowId):
            return Window.get(byId: windowId)?.nodeWorkspace?.name == workspaceName
        case .tabGroup(let representativeWindowId):
            guard let window = Window.get(byId: representativeWindowId) else { return false }
            return dragSubjectNode(for: window, subject: .group).nodeWorkspace?.name == workspaceName
    }
}
extension WorkspaceSidebarWorkspaceSection {
    var sectionBackground: some View {
        sectionShape
            .fill(sectionBackgroundFill)
            .background { sectionGlassCard }
            .overlay {
                if isActiveWorkspaceSelection {
                    sectionShape
                        .strokeBorder(sidebarColors.foreground.opacity(isCompact ? 0.30 : 0.20), lineWidth: StrokeToken.control)
                }
                if isPinnedActiveWorkspace && !isSearchFiltering {
                    sectionShape
                        .strokeBorder(
                            sidebarColors.foreground.opacity(0.24),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                }
            }
    }

    /// Liquid Glass card: refractive edge + specular sheen; state tint fills on top.
    @ViewBuilder
    var sectionGlassCard: some View {
        if isReorderDragSource {
            // Only the carried card goes flat while dragged (macOS drag-lift
            // convention: opaque + shadow). Neighbors keep their glass; the
            // earlier A/B showed lensing cost nothing measurable.
            EmptyView()
        } else if layout.appearance == .system {
            sectionShape.strokeBorder(sidebarColors.separator, lineWidth: StrokeToken.hairline)
        } else if layout.chromeStyle == .liquidGlass {
            GlassEffectContainer {
                ZStack {
                    Color.clear.glassEffect(.regular, in: sectionShape)
                    // Specular top sheen.
                    sectionShape
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: sidebarColors.foreground.opacity(0.16), location: 0),
                                    .init(color: sidebarColors.foreground.opacity(0.04), location: 0.14),
                                    .init(color: Color.clear, location: 0.5),
                                ],
                                startPoint: .top,
                                endPoint: .bottom,
                            )
                        )
                        .blendMode(.screen)
                    // Refractive glass edge.
                    Color.clear
                        .glassEffect(.regular, in: sectionShape)
                        .mask(sectionShape.stroke(lineWidth: 2))
                    sectionShape.strokeBorder(sidebarColors.foreground.opacity(0.12), lineWidth: 0.5)
                }
            }
            .glassShadow(.resting)
        } else if layout.chromeStyle == .solid {
            sectionShape
                .fill(layout.resolvedSolidChromeColor.opacity(0.38))
                .overlay {
                    sectionShape.strokeBorder(sidebarColors.foreground.opacity(0.12), lineWidth: StrokeToken.hairline)
                }
        }
    }

    var sectionBackgroundFill: Color {
        if isReorderDragSource {
            // Near-opaque while carried, so underlying cards don't show through.
            return Color(nsColor: .windowBackgroundColor).opacity(0.92)
        }
        if isDropTarget {
            // A neutral lift works against both solid colors and Liquid Glass without
            // introducing the system accent color into themed chrome.
            return sidebarColors.foreground.opacity(layout.appearance == .custom && layout.chromeStyle == .solid ? 0.18 : 0.14)
        }
        if isSearchSelectedWorkspace {
            return sidebarColors.foreground.opacity(0.105)
        }
        if isSearchFiltering {
            return isHovered ? sidebarColors.foreground.opacity(0.045) : sidebarColors.foreground.opacity(0.015)
        }
        if isPinnedActiveWorkspace {
            return sidebarColors.foreground.opacity(isHovered ? 0.15 : 0.10)
        }
        if isActiveOnTargetMonitor {
            let compactOpacity: Double = workspace.isFocused ? 0.24 : 0.14
            let expandedOpacity: Double = workspace.isFocused ? 0.12 : 0.07
            return sidebarColors.foreground.opacity(isCompact ? compactOpacity : expandedOpacity)
        }
        if isFromOtherDisplay {
            return Color(nsColor: .systemPink).opacity(isHovered ? 0.10 : 0.05)
        }
        if isHovered {
            return sidebarColors.foreground.opacity(0.045)
        }
        return sidebarColors.foreground.opacity(0.015)
    }

    var isActiveWorkspaceSelection: Bool {
        !isSearchFiltering && (isPinnedActiveWorkspace || isActiveOnTargetMonitor)
    }

    var compactFocusOpacity: Double {
        isCompact && !isOnFocusedMonitor ? 0.72 : 1
    }
}
extension WorkspaceSidebarWorkspaceSection {
    var workspaceBadge: some View {
        WorkspaceSidebarLabel(text: workspaceBadgeText, size: compactMetrics.fontSize,
            weight: isActiveOnTargetMonitor ? .bold : .semibold, secondary: !isActiveOnTargetMonitor,
            monospacedDigit: true, alignment: .center, customColor: workspaceBadgeForeground)
            .frame(width: compactMetrics.badgeSize, height: compactMetrics.badgeSize)
            .overlay(alignment: .topTrailing) {
                if isShownOnOtherDisplay {
                    // Collapsed rows have no room for the display name; it is in the tooltip and VoiceOver value.
                    Circle()
                        .fill(sidebarColors.text(opacity: sidebarColors.increasedContrast ? 0.9 : 0.6))
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                }
            }
    }

    /// The owning display, including when the workspace is hidden.
    var shownOnDisplayName: String? {
        workspace.monitorName.flatMap { $0.isEmpty ? nil : $0 }
    }

    var workspaceBadgeText: String {
        if workspace.isGeneratedName, workspace.sidebarLabel.isEmpty {
            return generatedWorkspaceBadgeText
        }
        if workspace.isGeneratedName, let initial = workspace.displayName.first {
            return String(initial).uppercased()
        }
        let letters = workspace.displayName.filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? "W" : String(letters.prefix(2)).uppercased()
    }

    var generatedWorkspaceBadgeText: String {
        let prefix = "Workspace "
        if workspace.displayName.hasPrefix(prefix) {
            let suffix = String(workspace.displayName.dropFirst(prefix.count))
            if !suffix.isEmpty { return suffix }
        }
        return workspace.displayName.first.map { String($0).uppercased() } ?? "W"
    }

    var workspaceBadgeForeground: Color {
        if isActiveOnTargetMonitor {
            return sidebarColors.foreground
        }
        return sidebarColors.text(opacity: 0.70)
    }
}
extension WorkspaceSidebarWorkspaceSection {
    var headerButton: some View {
        Button(action: { handleHeaderClick() }) {
            header
                .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspaceAccessibility(name: headerTitleText, isFocused: workspace.isFocused, shownOn: shownOnDisplayName)
        .accessibilityActions {
            Button("Rename") { handleHeaderDoubleClick() }
            Button("Move Up") { moveWorkspaceByAccessibility(offset: -1) }
            Button("Move Down") { moveWorkspaceByAccessibility(offset: 1) }
        }
        .help("Click to focus · Double-click to rename · Drag to reorder")
        .onHover { hovering in
            if hovering { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
        }
        .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
        .contentShape(Rectangle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(workspaceReorderDrag)
    }

    /// VoiceOver equivalents of the pointer reorder drag (no-ops at either end).
    private func moveWorkspaceByAccessibility(offset: Int) {
        guard let target = Workspace.existing(byName: workspace.name) else { return }
        if moveWorkspaceInOrder(target, by: offset) {
            scheduleRefreshSession(.menuBarButton)
        }
    }

    var workspaceReorderDrag: WorkspaceSidebarOptionalDragModifier {
        WorkspaceSidebarOptionalDragModifier(
            isEnabled: !isRenamingWorkspace,
            onChanged: { actions.workspaceDragChanged(workspace.name, $0) },
            onChangedWithTranslation: { pointer, translation in
                actions.workspaceDragChangedWithTranslation(workspace.name, pointer, translation)
            },
            onEnded: { actions.workspaceDragEnded(workspace.name, $0) },
        )
    }

    var header: some View {
        Group {
            if isCompact {
                workspaceBadge
                    .frame(width: compactMetrics.badgeSize, height: compactMetrics.badgeSize)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                expandedHeader
            }
        }
    }

    var expandedHeader: some View {
        HStack(spacing: workspaceSidebarHeaderSpacing) {
            if isRenamingWorkspace {
                WorkspaceSidebarWorkspaceRenameField(
                    text: $renamingWorkspaceText,
                    workspaceName: workspace.name,
                    onCommit: onCommitRenameWorkspace,
                    onCancel: onCancelRenameWorkspace,
                )
            } else {
                WorkspaceSidebarLabel(text: headerTitleText, size: 15,
                    weight: isActiveOnTargetMonitor ? .bold : .semibold,
                    customColor: isActiveOnTargetMonitor ? sidebarColors.foreground : sidebarColors.text(opacity: 0.92),
                    highlightTerms: searchTerms, isCarried: isReorderDragSource)
                    .layoutPriority(isReorderDragSource ? 1 : 0)
            }
            if let projectContextLabel, let projectContextColor {
                Text(projectContextLabel)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(projectContextColor.opacity(0.86))
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(height: 15)
                    .background {
                        Capsule(style: .continuous)
                            .fill(projectContextColor.opacity(0.13))
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(projectContextColor.opacity(0.24), lineWidth: 0.5)
                    }
            }
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(sidebarColors.text(opacity: 0.55))
                .opacity(isHovered ? 1 : 0)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            if let shownOnDisplayName {
                HStack(spacing: 3) {
                    Image(systemName: "display")
                    Text(shownOnDisplayName)
                }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(sidebarColors.text(opacity: sidebarColors.increasedContrast ? 0.85 : 0.55))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityHidden(true) // The row's VoiceOver value says where it is shown.
            }
        }
        .padding(.leading, workspaceSidebarHeaderRowLeadingPadding)
        .padding(.trailing, workspaceSidebarRowHorizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
extension WorkspaceSidebarWorkspaceSection {
    @ViewBuilder
    var windowRows: some View {
        if showsWindowRows, !workspace.items.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(workspace.items) { item in
                    workspaceItemView(item)
                }
            }
            .padding(.leading, workspaceSidebarWindowRowsLeadingIndent)
        } else if showsWindowRows {
            Text("No windows")
                .font(.system(size: 12))
                .foregroundStyle(sidebarColors.text(opacity: 0.58))
                .padding(.leading, workspaceSidebarWindowRowsLeadingIndent + 8)
                .padding(.vertical, 2)
                .accessibilityLabel("No windows")
        }
    }

    @ViewBuilder
    func workspaceItemView(_ item: WorkspaceSidebarItemViewModel) -> some View {
        switch item.kind {
            case .window(let window):
                workspaceWindowButton(window, allowsDrag: true)
            case .tabGroup(let group):
                workspaceTabGroupView(group)
        }
    }

    @ViewBuilder
    var dropPreviewRow: some View {
        if dragPreview?.targetWorkspaceName == workspace.name {
            WorkspaceSidebarDropPreviewView(preview: dragPreview.orDie(), rowHeight: rowHeight)
            .transition(.asymmetric(
                insertion: .move(edge: .top).combined(with: .scale(scale: 0.96, anchor: .top)).combined(with: .opacity),
                removal: .identity,
            ))
        }
    }
}
extension WorkspaceSidebarWorkspaceSection {
    @ViewBuilder
    var interactiveSectionContent: some View {
        if isCompact {
            Button(action: handleSectionClick) {
                sectionContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .contentShape(sectionShape)
            }
            .buttonStyle(.plain)
            .workspaceAccessibility(name: headerTitleText, isFocused: workspace.isFocused, shownOn: shownOnDisplayName)
            .frame(maxWidth: .infinity, alignment: .center)
            .contentShape(sectionShape)
            .modifier(workspaceReorderDrag)
        } else {
            sectionContent.contentShape(sectionShape)
        }
    }

    var sectionActivationButton: some View {
        Button(action: handleSectionClick) {
            Color.clear.contentShape(sectionShape)
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)  // the header button carries the same label
        .workspaceAccessibility(name: headerTitleText, isFocused: workspace.isFocused, shownOn: shownOnDisplayName)
    }

    var sectionContent: some View {
        VStack(alignment: .leading, spacing: 3) {
            headerSlot
                .frame(height: headerHeight)
                .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
            windowRows
            dropPreviewRow
        }
    }

    @ViewBuilder
    var headerSlot: some View {
        Group {
            if !isCompact && !isRenamingWorkspace {
                headerButton
            } else {
                header
            }
        }
        .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
    }
}
extension WorkspaceSidebarWorkspaceSection {
    func workspaceTabGroupView(_ group: WorkspaceSidebarTabGroupViewModel) -> some View {
        let isDragging = activeSidebarDragSourceWindowId == group.representativeWindowId
        return VStack(alignment: .leading, spacing: 1) {
            tabGroupHeaderButton(group)
            tabGroupTabs(group, isDragging: isDragging)
        }
        .padding(.vertical, 1)
        .animation(reduceMotion ? nil : MotionToken.reorder, value: isDragging)
    }

    func tabGroupTabs(_ group: WorkspaceSidebarTabGroupViewModel, isDragging: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(group.searchVisibleTabs ?? group.tabs) { tab in
                workspaceWindowButton(
                    tab,
                    allowsDrag: true,
                    subject: .window,
                    leadingHitInset: workspaceSidebarTabGroupChildLeadingIndent,
                )
            }
        }
        .opacity(1)
    }
}
extension WorkspaceSidebarWorkspaceSection {
    func tabGroupHeaderButton(_ group: WorkspaceSidebarTabGroupViewModel) -> some View {
        Button {
            guard allowsWorkspaceActivation else { return }
            guard shouldHandleWorkspaceSidebarActivation(isEditing: false, isSidebarDragInProgress: isWorkspaceSidebarDragInProgress()) else { return }
            actions.send(.selectWindow(group.representativeWindowId))
        } label: {
            WorkspaceSidebarWindowRow(
                title: workspaceSidebarTabGroupTitle(group.title),
                badge: group.windowCount > 1 ? "\(group.windowCount)" : nil,
                isFocused: group.isFocused,
                suppressFocusedStyle: isSearchFiltering,
                rowHeight: rowHeight,
                isHovered: hoveredTabGroupId == group.representativeWindowId || selectedSearchTarget == .window(group.representativeWindowId),
                style: .tabGroupHeader,
                appBundleIds: group.tabs.map(\.appBundleId),
                appBundlePaths: group.tabs.map(\.appBundlePath),
                highlightTerms: searchTerms,
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(workspaceSidebarTabGroupAccessibilityLabel(title: group.title, windowCount: group.windowCount))
        .accessibilityAddTraits(group.isFocused ? .isSelected : [])
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(WorkspaceSidebarOptionalDragModifier(
            isEnabled: true,
            onChanged: { actions.tabGroupDragChanged(group.representativeWindowId, $0) },
            onEnded: { actions.tabGroupDragEnded(group.representativeWindowId, $0) },
        ))
        .workspaceSidebarDrag(enabled: true) {
            WorkspaceSidebarDragPayload.tabGroup(group.representativeWindowId).itemProvider
        }
        .onHover { hover in
            hoveredTabGroupId = hover ? group.representativeWindowId :
                (hoveredTabGroupId == group.representativeWindowId ? nil : hoveredTabGroupId)
        }
        .opacity(1)
    }
}
extension WorkspaceSidebarWorkspaceSection {
    private func moveWindowByAccessibility(windowId: UInt32, subject: WindowDragSubject, toWorkspace name: String) {
        if subject == .group {
            moveTabGroupFromSidebar(windowId, toWorkspace: name)
        } else {
            moveWindowFromSidebar(windowId, toWorkspace: name)
        }
    }

    func workspaceWindowButton(
        _ window: WorkspaceSidebarWindowViewModel,
        allowsDrag: Bool,
        subject: WindowDragSubject = .window,
        leadingHitInset: CGFloat = 0,
    ) -> some View {
        Button {
            commitOtherWorkspaceRenameIfNeeded()
            guard allowsWorkspaceActivation else { return }
            guard shouldHandleWorkspaceSidebarActivation(isEditing: false, isSidebarDragInProgress: isWorkspaceSidebarDragInProgress()) else { return }
            actions.send(.selectWindow(window.windowId))
        } label: {
            WorkspaceSidebarWindowRow(
                title: window.title ?? window.appName,
                badge: nil,
                isFocused: window.isFocused,
                suppressFocusedStyle: isSearchFiltering,
                rowHeight: rowHeight,
                isHovered: hoveredWindowId == window.windowId || selectedSearchTarget == .window(window.windowId),
                style: leadingHitInset > 0 ? .tabGroupChild : .window,
                appBundleIds: [window.appBundleId],
                appBundlePaths: [window.appBundlePath],
                highlightTerms: searchTerms,
            )
            .padding(.leading, leadingHitInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(window.title.map { "\(window.appName), \($0)" } ?? window.appName)
        .accessibilityAddTraits(window.isFocused ? .isSelected : [])
        .accessibilityActions {
            ForEach(workspace.moveDestinationNames, id: \.self) { destinationName in
                Button("Move to \(workspaceTitle(workspaceDisplayName(destinationName)))") {
                    moveWindowByAccessibility(windowId: window.windowId, subject: subject, toWorkspace: destinationName)
                }
            }
        }
        .id(WorkspaceSidebarSearchSelection.window(window.windowId))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(WorkspaceSidebarOptionalDragModifier(
            isEnabled: allowsDrag,
            onChanged: { pointer in
                if subject == .group {
                    actions.tabGroupDragChanged(window.windowId, pointer)
                } else {
                    actions.windowDragChanged(window.windowId, pointer)
                }
            },
            onEnded: { pointer in
                if subject == .group {
                    actions.tabGroupDragEnded(window.windowId, pointer)
                } else {
                    actions.windowDragEnded(window.windowId, pointer)
                }
            },
        ))
        .workspaceSidebarDrag(enabled: allowsDrag) {
            WorkspaceSidebarDragPayload.window(window.windowId).itemProvider
        }
        .onHover { hover in
            hoveredWindowId = nextWorkspaceSidebarHoveredWindowId(
                currentHoveredWindowId: hoveredWindowId,
                windowId: window.windowId,
                isHovering: hover,
            )
        }
        .opacity(activeSidebarDragSourceWindowId == window.windowId ? 0.5 : 1)
        .overlay {
            if selectedSearchTarget == .window(window.windowId) {
                RoundedRectangle(cornerRadius: workspaceSidebarRowCornerRadius)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .animation(reduceMotion ? nil : MotionToken.reorder, value: activeSidebarDragSourceWindowId == window.windowId)
    }
}

func workspaceSidebarTabGroupTitle(_ title: String) -> String {
    title.isEmpty ? "Tab Group" : title
}

/// Spoken form of the row, which shows the tab count only as a bare badge.
func workspaceSidebarTabGroupAccessibilityLabel(title: String, windowCount: Int) -> String {
    let title = workspaceSidebarTabGroupTitle(title)
    return windowCount > 1 ? "\(title), \(windowCount) tabs" : title
}

private extension View {
    /// Every button that activates a workspace speaks its full name and focus, in compact and expanded layouts.
    func workspaceAccessibility(name: String, isFocused: Bool, shownOn display: String?) -> some View {
        accessibilityLabel(name).accessibilityAddTraits(isFocused ? .isSelected : [])
            .accessibilityValue(display.map { "Assigned to \($0)" } ?? "")
    }
}
