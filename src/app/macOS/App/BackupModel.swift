import AppKit
import Foundation

/// The daily encrypted backups, made by the server (see src/server/internal/backup) and shown here.
@MainActor
final class BackupModel: ObservableObject {
    struct Item: Decodable, Identifiable, Equatable {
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

    init(backend: Backend) { self.backend = backend }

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
            running = false
        }
    }

    var folder: URL { Backend.backupsDir(Backend.mode) }

    func copyKey() {
        guard let key = Backend.recoveryKey(Backend.mode) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
    }
}
