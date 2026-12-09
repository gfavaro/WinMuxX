import Foundation

func showDiagnosticMessage(filenameIfConsoleApp: String, title: String, message: String) {
    let titleAndMessage = "##### \(title) #####\n\n" + message
    if isCli {
        print(titleAndMessage)
    } else {
        // Per-user $TMPDIR (0700), not shared /tmp: crash dumps carry command
        // args and stack traces that other local users should not read or plant.
        let cachesDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(winMuxAppId)-\(unixUserName)")
        Result { try FileManager.default.createDirectory(at: cachesDir, withIntermediateDirectories: true) }.getOrDie()
        let file = cachesDir.appending(component: filenameIfConsoleApp)
        Result { try (titleAndMessage + "\n").write(to: file, atomically: true, encoding: .utf8) }.getOrDie()

        file.absoluteURL.open(with: URL(filePath: "/System/Applications/Utilities/Console.app"))
    }
}
