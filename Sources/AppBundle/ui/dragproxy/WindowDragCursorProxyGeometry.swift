import AppKit

/// Critically damped exponential follow. The proxy stays glued to the cursor
/// at rest, but a fast flick trails for a few frames instead of teleporting.
func windowDragCursorProxySmoothedOrigin(currentOrigin: CGPoint, targetOrigin: CGPoint, deltaTime: Double) -> CGPoint {
    guard deltaTime > 0 else { return targetOrigin }
    let rate = 26.0
    let alpha = 1 - exp(-rate * deltaTime)
    let x = currentOrigin.x + (targetOrigin.x - currentOrigin.x) * alpha
    let y = currentOrigin.y + (targetOrigin.y - currentOrigin.y) * alpha
    return CGPoint(x: x, y: y)
}

func windowDragCursorProxyFrame(mouseScreenPoint: CGPoint, proxySize: CGSize) -> CGRect {
    let screenFrame = NSScreen.screens
        .first(where: { $0.frame.contains(mouseScreenPoint) })?
        .visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero

    var x = mouseScreenPoint.x - (proxySize.width / 2)
    var y = mouseScreenPoint.y - (proxySize.height / 2)
    if x + proxySize.width > screenFrame.maxX {
        x = screenFrame.maxX - proxySize.width
    } else if x < screenFrame.minX {
        x = screenFrame.minX
    }
    if y < screenFrame.minY {
        y = screenFrame.minY
    } else if y + proxySize.height > screenFrame.maxY {
        y = screenFrame.maxY - proxySize.height
    }
    return CGRect(x: x, y: y, width: proxySize.width, height: proxySize.height)
}
