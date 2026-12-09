import AppKit
import Common

func dumpAxRecursive(_ ax: AXUIElement, _ kind: AxKind, recursionDepth: Int = 0, deadline: Date = Date().addingTimeInterval(10)) -> [String: Json] {
    // Fresh nested elements keep the 6s default messaging timeout; cap this
    // element (recursion re-caps children at their own entry) and abort the
    // walk on the first unanswered read or when the budget runs out, so one
    // wedged app cannot stall its AX thread for minutes (cf. diagnosticProbe).
    AXUIElementSetMessagingTimeout(ax, 1.0)
    if Date() > deadline {
        return [
            "dumpAxRecursive budget exceeded": .bool(true),
            kAXWinMuxSynthetic: .bool(true),
        ]
    }
    if recursionDepth > 5 {
        return [
            "dumpAxRecursive infinite recursion": .bool(true),
            kAXWinMuxSynthetic: .bool(true),
        ]
    }
    let recursionDepth = recursionDepth + 1
    var result: [String: Json] = [:]
    var ignored: [String] = []
    var writable: [String] = []
    var failedAxRequest: [String] = []
    for key: String in ax.attrs(failedAxRequest: &failedAxRequest) {
        if globalIgnore.contains(key) || kindSpecificIgnore[kind]?.contains(key) == true {
            ignored.append(key)
        } else {
            if Date() > deadline { break }
            var raw: AnyObject?
            if let status = .some(AXUIElementCopyAttributeValue(ax, key as CFString, &raw)), status != .success {
                failedAxRequest.append("get.\(key)(\(status.repr))")
                if status == .cannotComplete { break }
            }
            result[key] = prettyValue(raw as Any?, recursionDepth: recursionDepth, deadline: deadline)

            var isWritable: DarwinBoolean = false
            if let status = .some(AXUIElementIsAttributeSettable(ax, key as CFString, &isWritable)), status != .success {
                failedAxRequest.append("isWritable.\(key)(\(status.repr))")
                if status == .cannotComplete { break }
            }
            if isWritable.boolValue { writable.append(key) }
        }
    }
    if !writable.isEmpty { result["WinMux.AxWritable"] = .string(writable.joined(separator: ", ")) }
    if !failedAxRequest.isEmpty { result["WinMux.AxFailed"] = .string(failedAxRequest.joined(separator: ", ")) }
    if !ignored.isEmpty { result["WinMux.AxIgnored"] = .string(ignored.joined(separator: ", ")) }
    return result
}

enum AxKind: Hashable {
    case button
    case window
    case app
}

private func prettyValue(_ value: Any?, recursionDepth: Int, deadline: Date) -> Json {
    if let arr = value as? [Any?] {
        return .array(arr.map { prettyValue($0, recursionDepth: recursionDepth, deadline: deadline) })
    }
    if let value = value as? Int {
        return .int(value)
    }
    if let value = value as? UInt32 {
        return .uint32(value)
    }
    if let value = value as? Bool {
        return .bool(value)
    }
    if let value, let cfValue = value as? CFTypeRef, CFGetTypeID(cfValue) == AXUIElementGetTypeID() {
        let ax = cfValue as! AXUIElement
        if ax.get(Ax.roleAttr) == kAXButtonRole {
            return .dict(dumpAxRecursive(ax, .button, recursionDepth: recursionDepth, deadline: deadline))
        }
        if let windowId = ax.containingWindowId() {
            let title = ax.get(Ax.titleAttr)?.doubleQuoted ?? "nil"
            let role = ax.get(Ax.roleAttr)?.doubleQuoted ?? "nil"
            let subrole = ax.get(Ax.subroleAttr)?.doubleQuoted ?? "nil"
            return .string("AXUIElement(AxWindowId=\(windowId), title=\(title), role=\(role), subrole=\(subrole))")
        }
    }
    if let value { return .string(String(describing: value)) }
    return .null
}

extension AXUIElement {
    fileprivate func attrs(failedAxRequest: inout [String]) -> [String] {
        var rawArray: CFArray?
        if let status = .some(AXUIElementCopyAttributeNames(self, &rawArray)), status != .success {
            failedAxRequest.append("AXUIElementCopyAttributeNames(\(status.repr))")
        }
        return rawArray as? [String] ?? []
    }
}

private let globalIgnore: Set<String> = [
    "AXChildren", // too verbose
    "AXChildrenInNavigationOrder", // too verbose
    "AXFocusableAncestor", // infinite recursion
    kAXHelpAttribute, // localized - not helpful
    kAXRoleDescriptionAttribute, // localized - not helpful
]

private let kindSpecificIgnore: [AxKind: Set<String>] = [
    .button: [
        "AXFrame",
        kAXEditedAttribute,
        kAXFocusedAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
    ],
    .app: [
        "AXEnhancedUserInterface",
        "AXPreferredLanguage",
        kAXHiddenAttribute,
    ],
]

extension AXError {
    var repr: String {
        switch self {
            case .actionUnsupported: "actionUnsupported"
            case .apiDisabled: "apiDisabled"
            case .attributeUnsupported: "attributeUnsupported"
            case .cannotComplete: "cannotComplete"
            case .failure: "failure"
            case .illegalArgument: "illegalArgument"
            case .invalidUIElement: "invalidUIElement"
            case .invalidUIElementObserver: "invalidUIElementObserver"
            case .noValue: "noValue"
            case .notEnoughPrecision: "notEnoughPrecision"
            case .notImplemented: "notImplemented"
            case .notificationAlreadyRegistered: "notificationAlreadyRegistered"
            case .notificationNotRegistered: "notificationNotRegistered"
            case .notificationUnsupported: "notificationUnsupported"
            case .parameterizedAttributeUnsupported: "parameterizedAttributeUnsupported"
            case .success: "success"
            @unknown default: rawValue.description
        }
    }
}
