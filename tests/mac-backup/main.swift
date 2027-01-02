import Foundation

// Run with a disposable encrypted backup and an empty folder. The restore drill consumes the printed path.
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let parent = URL(fileURLWithPath: CommandLine.arguments[2])
let target = try BackupCopy.put(source, in: parent)
let repeated = try BackupCopy.put(source, in: parent)
precondition(target == repeated && FileManager.default.contentsEqual(atPath: source.path, andPath: target.path))
let missing = parent.appendingPathComponent("disconnected").appendingPathComponent("volume")
do {
    _ = try BackupCopy.put(source, in: missing)
    fatalError("A missing volume was recreated")
} catch {}
print(target.path)
