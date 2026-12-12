import AppKit
import Common

/// Error/warning presentation. Errors are system alerts: native icon,
/// title, informative text, and standard buttons — the box macOS itself
/// would show. (The previous custom SwiftUI window with an editable text
/// editor as its body was neither native-looking nor safe.)
@MainActor
public final class MessageModel {
    public static let shared = MessageModel()
    public var message: Message? = nil {
        didSet {
            if let message { present(message) }
        }
    }
    private var isPresenting = false

    private init() {}

    @MainActor
    private func present(_ message: Message) {
        guard !isUnitTest, !isPresenting else { return }
        isPresenting = true
        // Detached from the caller's session: present() is called from
        // inside light sessions (config reload), and a synchronous
        // runModal there wedges the whole session queue — every later
        // CLI/installer command hangs until the user clicks. The session
        // must complete; the alert lives on its own task.
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                isPresenting = false
                if self.message == message {
                    self.message = nil
                }
            }

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = message.description
            alert.informativeText = message.body

            var reloadToken: RunSessionGuard?
            if message.type == .config, let token = RunSessionGuard.isServerEnabled {
                reloadToken = token
                alert.addButton(withTitle: "Reload Config")
            }
            if message.type == .config {
                alert.addButton(withTitle: "Open Config")
            }
            let closeButton = alert.addButton(withTitle: "Close")
            closeButton.keyEquivalent = "\r"

            alert.window.orderFrontRegardless()
            let response = alert.runModal()
            // Buttons answer in add order starting at alertFirstButtonReturn.
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if let reloadToken, index == 0 {
                await runUnattendedLightSession(.menuBarButton, reloadToken) { _ = try await reloadConfig() }
            } else if message.type == .config, index == (reloadToken == nil ? 0 : 1) {
                openConfigFile()
            }
        }
    }
}

public enum MessageType {
    case config
}

public struct Message: Hashable, Equatable {
    public let type: MessageType
    public let title: String
    public let description: String
    public let body: String

    init(type: MessageType = .config, title: String = winMuxAppName, description: String, body: String) {
        self.type = type
        self.title = title
        self.description = description
        self.body = body
    }
}
