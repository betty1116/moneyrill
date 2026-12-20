import AppKit
import Foundation

/// The Mac's Tailscale connection, run by the Go server (tsnet) and driven from here. The Mac needs no Tailscale app.
@MainActor
final class TailnetModel: ObservableObject {
    struct Status: Decodable, Equatable {
        var state: String
        var authUrl: String?
        var host: String?
        var error: String?
    }

    @Published var status = Status(state: "off")
    @Published var unreachable = false
    private var poll: Task<Void, Never>?
    private let backend: Backend

    init(backend: Backend) { self.backend = backend }

    /// The address the iPhone opens.
    var address: String? { status.host.map { "https://\($0)" } }

    private func request(_ path: String, post: Bool) async -> Status? {
        guard let base = backend.baseURL else { return nil }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = post ? "POST" : "GET"
        req.setValue(backend.controlToken, forHTTPHeaderField: "X-Moneyrill-Control")
        req.timeoutInterval = 15
        guard let (data, res) = try? await URLSession.shared.data(for: req), (res as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Status.self, from: data)
    }

    func refresh() async {
        if let s = await request("control/tailscale", post: false) { status = s; unreachable = false } else { unreachable = true }
    }

    func connect() {
        Task {
            if let s = await request("control/tailscale/connect", post: true) { status = s }
            Backend.excludeFromTimeMachine(Backend.mode) // a sign-out deleted the folder: the new one is excluded too
            startPolling()
        }
    }
    func disconnect() { Task { if let s = await request("control/tailscale/disconnect", post: true) { status = s } } }
    func signOut() { Task { if let s = await request("control/tailscale/signout", post: true) { status = s } } }

    /// Opens Tailscale's sign-in page in the default browser. The link is never shown in text or logged.
    func openSignIn() {
        if let link = status.authUrl, let url = URL(string: link), url.host == "login.tailscale.com" { NSWorkspace.shared.open(url) }
    }

    /// Polls while the panel is open, quickly while something is in progress.
    func startPolling() {
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let busy = ["starting", "needs_login"].contains(self?.status.state ?? "")
                try? await Task.sleep(nanoseconds: busy ? 1_500_000_000 : 5_000_000_000)
            }
        }
    }

    func stopPolling() { poll?.cancel() }
}
