import Foundation
import Darwin
import Common

/// The replacement inode is private before it becomes visible at the destination.
func writePrivateData(_ data: Data, to url: URL) throws {
    assertTestWriteIsTemporary(url)
    sweepStalePrivateTemporaries(in: url.deletingLastPathComponent())
    let temporary = url.deletingLastPathComponent().appendingPathComponent(".winmuxx-\(UUID().uuidString)")
    guard FileManager.default.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    defer { try? FileManager.default.removeItem(at: temporary) }
    let handle = try FileHandle(forWritingTo: temporary)
    do {
        try handle.write(contentsOf: data)
        // rename alone is not durable: flush file contents before publishing,
        // and the directory entry after, so power loss cannot lose the write.
        try handle.synchronize()
        try handle.close()
    } catch { try? handle.close(); throw error }
    guard rename(temporary.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let directory = open(url.deletingLastPathComponent().path, O_RDONLY)
    if directory >= 0 {
        fsync(directory)
        close(directory)
    }
}

/// Orphaned `.winmuxx-*` temporaries from interrupted writes: sweep only
/// stale ones, so a concurrent in-flight writer's temp is never removed.
private func sweepStalePrivateTemporaries(in directory: URL) {
    let cutoff = Date().addingTimeInterval(-3600)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
    for name in names where name.hasPrefix(".winmuxx-") {
        let path = directory.appendingPathComponent(name).path
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if let modified, modified < cutoff { try? FileManager.default.removeItem(atPath: path) }
    }
}
