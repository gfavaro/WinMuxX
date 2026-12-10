import SwiftUI

struct WorkspaceSidebarOptionalDragModifier: ViewModifier {
    let isEnabled: Bool
    let onChanged: (CGPoint) -> Void
    var onChangedWithTranslation: ((CGPoint, CGSize) -> Void)? = nil
    let onEnded: (CGPoint) -> Void
    @State private var isDragging = false

    func body(content: Content) -> some View {
        if isEnabled {
            content.highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            beginWorkspaceSidebarItemDrag()
                        }
                        noteCurrentMousePointerSample()
                        let point = MousePointerTracker.shared.currentSample.point
                        if let onChangedWithTranslation {
                            onChangedWithTranslation(point, value.translation)
                        } else {
                            onChanged(point)
                        }
                    }
                    .onEnded { _ in
                        noteCurrentMousePointerSample()
                        onEnded(MousePointerTracker.shared.currentSample.point)
                        if isDragging {
                            isDragging = false
                            endWorkspaceSidebarItemDrag()
                        }
                    },
            )
        } else {
            content
        }
    }
}
