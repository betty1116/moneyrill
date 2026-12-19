import SwiftUI

struct ContentView: View {
    @ObservedObject var backend: Backend
    @StateObject private var web = WebModel()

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
                AppWebView(url: url, model: web)
                    .sheet(item: $web.popup) { popup in
                        VStack(spacing: 0) {
                            HStack { Spacer(); Button("Close") { web.popup = nil }.keyboardShortcut(.cancelAction) }.padding(8)
                            PopupView(popup: popup).frame(minWidth: 560, minHeight: 640)
                        }
                    }
            }
        }
        .frame(minWidth: 900, minHeight: 600)
    }
}
