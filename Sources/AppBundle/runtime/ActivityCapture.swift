import Foundation

@MainActor
enum ActivityCapture {
    static func start() {
        runtime.events.start()
        runtime.workMetrics.start()
    }

    static func stop() {
        runtime.events.stop()
        runtime.workMetrics.stop()
    }

    static func export() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("winmuxx-events-\(UUID().uuidString).json")
        try runtime.events.export(to: url, configURL: configUrl,
                                  topology: monitors.map { String(describing: $0.rect) })
        return url
    }
}
