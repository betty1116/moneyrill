import SwiftUI

struct ContentView: View {
    @ObservedObject var backend: Backend
    @ObservedObject var thisMac: ThisMac
    @ObservedObject private var setup = Setup.shared

    var body: some View {
        Group {
            if setup.flow.step == .welcome { SetupWelcome() } else { running }
        }
        .frame(minWidth: 1000, minHeight: 680)
        .sheet(isPresented: $thisMac.showingSheet) { ThisMacSheet().environmentObject(thisMac) }
        .environmentObject(thisMac)
        .alert("Save your new recovery key", isPresented: Binding(get: { backend.notice != nil }, set: { if !$0 { backend.notice = nil } })) {
            Button("Copy key") { thisMac.backups.copyKey() }
            Button("Later", role: .cancel) {}
        } message: {
            Text(backend.notice ?? "")
        }
        #if DEBUG
            .task { if ProcessInfo.processInfo.environment["MONEYRILL_SECTION"] == nil { DebugRender.scheduleIfRequested() } }
        #endif
    }

    @ViewBuilder private var running: some View {
        switch backend.state {
        case .starting(let what) where setup.showing != nil: SetupWaiting(text: what)
        case .starting(let what):
            VStack(spacing: 12) {
                ProgressView()
                Text(what + "…").foregroundStyle(.secondary)
            }
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text("Moneyrill could not start").font(.headline)
                ScrollView { Text(message).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 160)
                HStack {
                    Button("Try again") { backend.restart() }
                    Button("Show logs") { NSWorkspace.shared.open(Backend.logsDir) }
                    Button("This Mac's settings") { thisMac.showingSheet = true }
                }
            }
            .padding(24).frame(maxWidth: 520)
            .onChange(of: thisMac.request, initial: true) { thisMac.settingsUnavailable() }
        case .needsKey: RecoverKeys(backend: backend)
        case .ready(let url):
            NativeRoot(url: url)
                .id(url) // a restart can move the server: connect to the new address
        }
    }
}
