import Foundation

@MainActor
enum ActivityCapture {
    static func start() {
        runtime.events.start()
        runtime.workMetrics.start()
        // A forgotten recording must not churn the main actor forever.
        runtime.task {
            try? await Task.sleep(for: .seconds(600))
            if runtime.events.isRecording { stop() }
        }
    }

    static func stop() {
        runtime.events.stop()
        runtime.workMetrics.stop()
    }

    static func export() throws -> URL {
        // Exports are one-shot diagnostics: sweep previous ones from temp.
        let temp = FileManager.default.temporaryDirectory
        if let siblings = try? FileManager.default.contentsOfDirectory(atPath: temp.path) {
            for name in siblings where name.hasPrefix("winmuxx-events-") && name.hasSuffix(".json") {
                try? FileManager.default.removeItem(at: temp.appendingPathComponent(name))
            }
        }
        let url = temp.appendingPathComponent("winmuxx-events-\(UUID().uuidString).json")
        try runtime.events.export(to: url, configURL: configUrl,
                                  topology: monitors.map { String(describing: $0.rect) })
        return url
    }
}
