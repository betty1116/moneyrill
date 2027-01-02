import Foundation

/// Publish only a complete copy. Existing files in a user-selected folder belong to the user.
enum BackupCopy {
    static func put(_ source: URL, in parent: URL) throws -> URL {
        let files = FileManager.default
        let directory = parent.appendingPathComponent("Moneyrill Backups", isDirectory: true)
        if !files.fileExists(atPath: directory.path) {
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let target = directory.appendingPathComponent(source.lastPathComponent)
        if files.fileExists(atPath: target.path) {
            guard files.contentsEqual(atPath: source.path, andPath: target.path) else {
                throw CocoaError(.fileWriteFileExists)
            }
            return target
        }
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: temporary) }
        try files.copyItem(at: source, to: temporary)
        guard files.contentsEqual(atPath: source.path, andPath: temporary.path) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try files.moveItem(at: temporary, to: target)
        return target
    }
}
