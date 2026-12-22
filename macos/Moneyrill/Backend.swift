import AppKit
import Foundation

/// Which Plaid environment (and so which database) the app runs against. The two never share data.
enum Mode: String, CaseIterable, Identifiable {
    case sandbox, production
    var id: String { rawValue }
    var port: Int { self == .sandbox ? 3041 : 3043 }
    var appEnv: String { self == .sandbox ? "staging" : "production" }
}

struct BackendError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Starts and stops what the app runs on: a PostgreSQL that listens only on a Unix socket, and the Go server on
/// 127.0.0.1. The web UI is served by that server and shown in a WKWebView.
@MainActor
final class Backend: ObservableObject {
    enum State {
        case starting(String)
        case ready(URL)
        case failed(String)
    }

    /// One per app: started at launch (not when a window appears: the app runs on from the menu bar with no window).
    static let shared = Backend()

    @Published var state: State = .starting("Starting")
    /// Made fresh for each launch and given only to the server: the Tailscale control routes need it.
    private(set) var controlToken = ""
    private(set) var baseURL: URL?
    private var server: Process?
    private var pgBin: URL?
    private var pgData: URL?
    private var socketDir: URL?
    private var task: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var stopping = false
    private var databaseURL = ""
    private var restarts: [Date] = []

    static var mode: Mode {
        get { Mode(rawValue: AppDefaults.store.string(forKey: "mode") ?? "") ?? .sandbox }
        set { AppDefaults.store.set(newValue.rawValue, forKey: "mode") }
    }

    static var supportDir: URL {
        // MONEYRILL_SUPPORT_DIR: development only, to run a second copy on its own data.
        if let dir = ProcessInfo.processInfo.environment["MONEYRILL_SUPPORT_DIR"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Moneyrill", isDirectory: true)
    }

    /// The folder the backups of a mode go to, and the Keychain account of the key that encrypts them.
    static func backupsDir(_ mode: Mode) -> URL { supportDir.appendingPathComponent(mode.rawValue, isDirectory: true).appendingPathComponent("backups", isDirectory: true) }
    static func backupKey(_ mode: Mode) -> String? { Keychain.tokenKey(mode: "backup-" + mode.rawValue) }

    /// Time Machine keeps the encrypted backups, but not the live database (a copy of a running cluster can be
    /// inconsistent: the daily backups are the copy to restore) nor the Tailscale keys (they must not sit in an
    /// unencrypted backup). The exclusion is an attribute on the folder, so it is set again at each start and after a
    /// Tailscale sign-out recreated the folder.
    static func excludeFromTimeMachine(_ mode: Mode) {
        let dir = supportDir.appendingPathComponent(mode.rawValue, isDirectory: true)
        for name in ["pg", "tailscale"] {
            var url = dir.appendingPathComponent(name, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    static var logsDir: URL { supportDir.appendingPathComponent("logs", isDirectory: true) }

    /// Not before setup knows which database to make.
    private(set) var started = false

    func start() {
        started = true
        stopping = false
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await self.launch()
                self.state = .ready(url)
                self.startWatchdog()
            } catch {
                self.stop()
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    func restart() {
        stop()
        state = .starting("Restarting")
        start()
    }

    // MARK: PostgreSQL

    /// Postgres binaries: inside the app (Resources/postgres/bin, built from source by scripts/build-postgres.sh), else
    /// MONEYRILL_PG_BIN (development).
    private func findPostgres() throws -> URL {
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL { candidates.append(res.appendingPathComponent("postgres/bin")) }
        if let env = ProcessInfo.processInfo.environment["MONEYRILL_PG_BIN"] { candidates.append(URL(fileURLWithPath: env)) }
        for c in candidates where FileManager.default.isExecutableFile(atPath: c.appendingPathComponent("pg_ctl").path) { return c }
        throw BackendError(message: "PostgreSQL is missing from the app (Resources/postgres). Build the app again: scripts/bundle-postgres.sh puts it there.")
    }

    @discardableResult
    private func run(_ tool: String, _ args: [String], env: [String: String] = [:]) async throws -> String {
        guard let bin = pgBin else { throw BackendError(message: "PostgreSQL is not set up") }
        let p = Process()
        p.executableURL = bin.appendingPathComponent(tool)
        p.arguments = args
        // LC_ALL: without a valid locale macOS starts postgres multithreaded and it refuses to run.
        p.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "en_US.UTF-8"].merging(env) { $1 }) { $1 }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = await Task.detached { pipe.fileHandleForReading.readDataToEndOfFile() }.value
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        if p.terminationStatus != 0 { throw BackendError(message: "\(tool) failed: \(text.suffix(600))") }
        return text
    }

    /// A Unix socket path is limited to about 100 bytes; a long home folder path falls back to a short one.
    private func socketFolder(under dir: URL) throws -> URL {
        let preferred = dir.appendingPathComponent("sock", isDirectory: true)
        let path = preferred.path
        let chosen = path.utf8.count <= 80 ? preferred : URL(fileURLWithPath: "/tmp/moneyrill-\(getuid())-\(Self.mode.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return chosen
    }

    private func startPostgres() async throws -> String {
        state = .starting("Starting the database")
        let bin = try findPostgres()
        pgBin = bin
        let dir = Self.supportDir.appendingPathComponent(Self.mode.rawValue, isDirectory: true)
        let data = dir.appendingPathComponent("pg", isDirectory: true)
        let sock = try socketFolder(under: dir)
        pgData = data
        socketDir = sock
        try FileManager.default.createDirectory(at: Self.logsDir, withIntermediateDirectories: true)
        Self.excludeFromTimeMachine(Self.mode)
        if !FileManager.default.fileExists(atPath: data.appendingPathComponent("PG_VERSION").path) {
            try FileManager.default.createDirectory(at: data.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await run("initdb", ["-D", data.path, "-U", "moneyrill", "--auth=trust", "--encoding=UTF8", "--locale=en_US.UTF-8"])
        }
        let status = (try? await run("pg_ctl", ["-D", data.path, "status"])) ?? ""
        if !status.contains("server is running") {
            let options = "-c listen_addresses='' -c unix_socket_directories='\(sock.path)' -c unix_socket_permissions=0700 -c fsync=on"
            try await run("pg_ctl", ["-D", data.path, "-l", Self.logsDir.appendingPathComponent("postgres.log").path, "-o", options, "-w", "start"])
        }
        let exists = try await run("psql", ["-h", sock.path, "-U", "moneyrill", "-d", "postgres", "-tAc", "SELECT 1 FROM pg_database WHERE datname='moneyrill'"])
        if !exists.contains("1") { try await run("createdb", ["-h", sock.path, "-U", "moneyrill", "moneyrill"]) }
        return "postgres://moneyrill@/moneyrill?host=" + (sock.path.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "/").union(.urlQueryAllowed)) ?? sock.path)
    }

    // MARK: Go server

    private func freePort(preferred: Int) -> Int {
        func canBind(_ port: Int) -> Bool {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            // As the Go server listens (SO_REUSEADDR): a port its last run just released still counts as free.
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(port).bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
        }
        if canBind(preferred) { return preferred }
        for _ in 0..<50 { let p = Int.random(in: 49152...65000); if canBind(p) { return p } }
        return preferred
    }

    private func launch() async throws -> URL {
        let mode = Self.mode
        let databaseURL = try await startPostgres()
        self.databaseURL = databaseURL
        state = .starting("Starting the server")
        guard let exe = Bundle.main.resourceURL?.appendingPathComponent("moneyrill-server"), FileManager.default.isExecutableFile(atPath: exe.path) else {
            throw BackendError(message: "The server is missing from the app (Resources/moneyrill-server)")
        }
        guard let key = Keychain.tokenKey(mode: mode.rawValue) else { throw BackendError(message: "Could not create the token key in the Keychain") }
        let port = freePort(preferred: mode.port)
        var tokenBytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, tokenBytes.count, &tokenBytes)
        controlToken = tokenBytes.map { String(format: "%02x", $0) }.joined()
        var env: [String: String] = [
            "APP_ENV": mode.appEnv,
            "PLAID_ENV": mode.rawValue,
            "DATABASE_URL": databaseURL,
            "HOST": "127.0.0.1",
            "PORT": String(port),
            "PUBLIC_ORIGIN": "http://localhost:\(port)",
            "TOKEN_KEY": key,
            "RUN_WORKER": "true",
            "INSTANCE_NAME": "",
            // The Mac app starts empty: its sandbox shows only what Plaid Sandbox returns. MONEYRILL_SEED_DEMO=true (a
            // development run) adds the demo data, to look at every screen with something in it.
            // Settings → General → Load demo data turns it on (sandbox only; production never seeds).
            "SEED_DEMO": (ProcessInfo.processInfo.environment["MONEYRILL_SEED_DEMO"] == "true"
                || (mode == .sandbox && AppDefaults.store.bool(forKey: "seedDemo"))) ? "true" : "false",
            "CONTROL_TOKEN": controlToken,
            "PG_BIN": pgBin?.path ?? "",
            "BACKUP_DIR": Self.backupsDir(mode).path,
            "PARENT_PID": String(ProcessInfo.processInfo.processIdentifier),
            "TAILNET_DIR": Self.supportDir.appendingPathComponent(mode.rawValue, isDirectory: true).appendingPathComponent("tailscale", isDirectory: true).path,
        ]
        if let backupKey = Self.backupKey(mode) { env["BACKUP_KEY"] = backupKey }
        if let id = Keychain.get("plaid-client-id-\(mode.rawValue)") { env["PLAID_CLIENT_ID"] = id }
        if let secret = Keychain.get("plaid-secret-\(mode.rawValue)") { env["PLAID_SECRET"] = secret }
        let log = Self.logsDir.appendingPathComponent("server.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        let p = Process()
        p.executableURL = exe
        p.environment = env // only what the server needs: nothing of the app's own environment
        p.standardOutput = handle
        p.standardError = handle
        try p.run()
        server = p
        let base = URL(string: "http://localhost:\(port)")!
        baseURL = base
        for _ in 0..<120 {
            if !p.isRunning { throw BackendError(message: "The server stopped: " + Self.tail(of: log)) }
            if await Self.healthy(base) { return base }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw BackendError(message: "The server did not answer in 30 seconds: " + Self.tail(of: log))
    }

    private static func healthy(_ base: URL) async -> Bool {
        var req = URLRequest(url: base.appendingPathComponent("api/health"))
        req.timeoutInterval = 2
        guard let (_, res) = try? await URLSession.shared.data(for: req) else { return false }
        return (res as? HTTPURLResponse)?.statusCode == 200
    }

    private static func tail(of file: URL) -> String {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return "(no log)" }
        return String(text.suffix(500))
    }

    /// Asks the server for a backup now (before an update). Errors are in the server's log and in Settings.
    func backupNow() async {
        guard let base = baseURL else { return }
        var req = URLRequest(url: base.appendingPathComponent("control/backups/run"))
        req.httpMethod = "POST"
        req.setValue(controlToken, forHTTPHeaderField: "X-Moneyrill-Control")
        req.timeoutInterval = 110
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: Moving another installation in

    /// Moves an installation into this one from one of its encrypted backups: the server stops (the database keeps
    /// running), `moneyrill-server import-backup` restores it aside, checks it and puts it in place, the installation's
    /// token key goes to the Keychain (it opens the bank connections), and the server starts again. Only into an
    /// empty installation; the answer is a summary or what went wrong.
    func importBackup(file: URL, backupKey: String, tokenKey: String) async -> (ok: Bool, message: String) {
        guard let bin = pgBin, !databaseURL.isEmpty, let exe = Bundle.main.resourceURL?.appendingPathComponent("moneyrill-server") else {
            return (false, "Moneyrill is not running yet.")
        }
        stopping = true // the watchdog must not restart the server meanwhile
        watchdog?.cancel()
        if let p = server, p.isRunning {
            p.terminate()
            let deadline = Date().addingTimeInterval(8)
            while p.isRunning && Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
        }
        server = nil
        state = .starting("Importing")
        let p = Process()
        p.executableURL = exe
        p.arguments = ["import-backup", file.path]
        p.environment = [
            "DATABASE_URL": databaseURL, "PG_BIN": bin.path, "PLAID_ENV": Self.mode.rawValue,
            "BACKUP_KEY": backupKey.trimmingCharacters(in: .whitespacesAndNewlines),
            "IMPORT_TOKEN_KEY": tokenKey.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        var result: (Bool, String)
        do {
            try p.run()
            let (o, e) = await Task.detached { (out.fileHandleForReading.readDataToEndOfFile(), err.fileHandleForReading.readDataToEndOfFile()) }.value
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                Keychain.set("token-key-\(Self.mode.rawValue)", tokenKey.trimmingCharacters(in: .whitespacesAndNewlines))
                result = (true, Self.describe(summary: o))
            } else {
                result = (false, String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } catch {
            result = (false, error.localizedDescription)
        }
        restart()
        return result
    }

    private static func describe(summary: Data) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: summary) as? [String: Any], let counts = json["counts"] as? [String: Int] else {
            return "Imported."
        }
        let parts = ["accounts", "transactions", "balance_snapshots", "connections"].compactMap { k in counts[k].map { "\($0) \(k.replacingOccurrences(of: "_", with: " "))" } }
        return "Imported: " + parts.joined(separator: ", ") + "."
    }

    // MARK: Supervision

    /// Looks every ten seconds: if the server or the database died (a crash, or something killed it), start both again.
    /// Four restarts within five minutes mean something is wrong that restarting will not fix: say so instead.
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                await self?.checkHealth()
            }
        }
    }

    private func checkHealth() async {
        guard case .ready = state, !stopping else { return }
        let serverUp = server?.isRunning ?? false
        var databaseUp = true
        if let data = pgData {
            let status = (try? await run("pg_ctl", ["-D", data.path, "status"])) ?? ""
            databaseUp = status.contains("server is running")
        }
        guard !(serverUp && databaseUp), !stopping else { return }
        restarts.removeAll { Date().timeIntervalSince($0) > 300 }
        restarts.append(Date())
        if restarts.count > 3 {
            stop()
            state = .failed("Moneyrill's \(serverUp ? "database" : "server") stopped four times in five minutes. The logs say why.")
            return
        }
        restart()
    }

    // MARK: Stopping

    /// Stops the server, then the database (fast shutdown: open connections are closed, nothing is lost).
    func stop() {
        stopping = true
        task?.cancel()
        watchdog?.cancel()
        if let p = server, p.isRunning {
            p.terminate()
            let deadline = Date().addingTimeInterval(8)
            while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        server = nil
        if let bin = pgBin, let data = pgData {
            let p = Process()
            p.executableURL = bin.appendingPathComponent("pg_ctl")
            p.arguments = ["-D", data.path, "-m", "fast", "-w", "stop"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }
}
