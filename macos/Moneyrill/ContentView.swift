import SwiftUI

struct ContentView: View {
    @ObservedObject var backend: Backend
    @ObservedObject var backups: BackupModel

    var body: some View {
        Group {
            switch backend.state {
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
                    }
                }.padding(24).frame(maxWidth: 520)
            case .ready(let url):
                NativeRoot(url: url, backups: backups)
                    .id(url) // a restart can move the server: connect to the new address
            }
        }
        .frame(minWidth: 1000, minHeight: 680)
    }
}
