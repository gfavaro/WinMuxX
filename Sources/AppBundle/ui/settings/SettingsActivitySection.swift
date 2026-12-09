import AppKit
import SwiftUI

struct SettingsActivitySection: View {
    @State private var exportError: String?

    var body: some View {
        SettingsSection("Activity") {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let recorder = runtime.events
                Text(recorder.isRecording ? "Recording · \(recorder.dropped) dropped" : "Recording is off")
                HStack {
                    Button("Start") { ActivityCapture.start() }
                        .disabled(recorder.isRecording)
                    Button("Export…", action: export)
                        .disabled(!recorder.isRecording)
                    Button("Stop & Clear") { ActivityCapture.stop() }
                        .disabled(!recorder.isRecording)
                }
                if recorder.isRecording {
                    let events = Array(recorder.events.suffix(10).reversed())
                    if events.isEmpty {
                        Text("No events recorded yet.").foregroundStyle(.secondary)
                    }
                    ForEach(events.indices, id: \.self) { index in
                        let event = events[index]
                        LabeledContent(event.kind.rawValue, value: event.reason ?? event.source.rawValue)
                            .font(.caption)
                    }
                }
            }
            if let exportError {
                Text(exportError).foregroundStyle(.red)
            }
        }
    }

    private func export() {
        do {
            let url = try ActivityCapture.export()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            exportError = nil
        } catch {
            exportError = "Could not export activity: \(error.localizedDescription)"
        }
    }
}
