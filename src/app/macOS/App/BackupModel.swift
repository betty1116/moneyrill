import AppKit
import Foundation

/// The daily encrypted backups, made by the server (see src/server/internal/backup) and shown here.
@MainActor
final class BackupModel: ObservableObject {
    struct Item: Codable, Identifiable, Equatable {
        var name: String
        var size: Int64
        var time: Date
        var id: String { name }
    }

    struct Answer: Decodable {
        var backups: [Item]
        var lastError: String
    }

    @Published var items: [Item] = []
    @Published var lastError = ""
    @Published var running = false
    private let backend: Backend

    private struct Destination: Codable {
        var bookmark: Data
        var path: String
        var copied: Item?
        var copiedAt: Date?
    }

    @Published private(set) var copyError = ""
    @Published private(set) var copying = false
    @Published private var revision = 0
    private var worker: Task<Void, Never>?
    private var preference: String { "backupSecondFolder." + Backend.mode.rawValue }
    private var destination: Destination? {
        get {
            guard let data = AppDefaults.store.data(forKey: preference) else { return nil }
            return try? JSONDecoder().decode(Destination.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                AppDefaults.store.set(data, forKey: preference)
            } else {
                AppDefaults.store.removeObject(forKey: preference)
            }
            revision += 1
        }
    }
    var copyFolder: URL? { destination.map { URL(fileURLWithPath: $0.path).appendingPathComponent("Moneyrill Backups") } }
    var copiedAt: Date? { destination?.copiedAt }

    init(backend: Backend) {
        self.backend = backend
        worker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.updateCopy()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    deinit { worker?.cancel() }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            let support = Backend.supportDir.resolvingSymlinksInPath().standardizedFileURL.path
            guard path != support, !path.hasPrefix(support + "/") else {
                throw BackendError(message: "Choose a folder outside Moneyrill’s data folder.")
            }
            destination = Destination(bookmark: try url.bookmarkData(), path: url.path)
            copyError = ""
            Task { await updateCopy() }
        } catch { copyError = error.localizedDescription }
    }

    func stopCopying() {
        destination = nil
        copyError = ""
    }

    private func updateCopy() async {
        guard !copying, var choice = destination else { return }
        copying = true
        defer { copying = false }
        let mode = Backend.mode
        let generation = revision
        guard let answer = await call("control/backups", post: false),
              mode == Backend.mode, generation == revision, let item = answer.backups.first else { return }
        let source = Backend.backupsDir(mode).appendingPathComponent(item.name)
        do {
            let previous = choice
            let result = try await Task.detached(priority: .utility) {
                var stale = false
                let url = try URL(resolvingBookmarkData: previous.bookmark, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale)
                let target = url.appendingPathComponent("Moneyrill Backups").appendingPathComponent(item.name)
                let size = try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize
                let needsCopy = previous.copied != item || size.map(Int64.init) != item.size
                if needsCopy { _ = try BackupCopy.put(source, in: url) }
                return (url.path, stale ? try url.bookmarkData() : previous.bookmark, needsCopy)
            }.value
            guard mode == Backend.mode, generation == revision else { return }
            if result.2 || choice.path != result.0 || choice.bookmark != result.1 {
                choice.path = result.0
                choice.bookmark = result.1
                choice.copied = item
                if result.2 { choice.copiedAt = Date() }
                destination = choice
            }
            copyError = ""
        } catch {
            if mode == Backend.mode, generation == revision {
                copyError = "Couldn’t copy to the second folder. " + error.localizedDescription + " Moneyrill will retry."
            }
        }
    }

    private func call(_ path: String, post: Bool) async -> Answer? {
        guard let base = backend.baseURL else { return nil }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = post ? "POST" : "GET"
        req.setValue(backend.controlToken, forHTTPHeaderField: "X-Moneyrill-Control")
        req.timeoutInterval = 300 // a backup of a large database takes a while
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let text = try d.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: text) { return date }
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: text) ?? Date()
        }
        return try? decoder.decode(Answer.self, from: data)
    }

    func refresh() async {
        if let a = await call("control/backups", post: false) { items = a.backups; lastError = a.lastError }
    }

    func backUpNow() {
        guard !running else { return }
        running = true
        Task {
            if let a = await call("control/backups/run", post: true) { items = a.backups; lastError = a.lastError }
            else { lastError = "Couldn’t confirm the local backup. Check the server and try again." }
            running = false
            await updateCopy()
        }
    }

    var folder: URL { Backend.backupsDir(Backend.mode) }

    func copyKey() {
        guard let key = Backend.recoveryKey(Backend.mode) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
    }
}
