import MoneyrillKit
import SwiftUI
import UniformTypeIdentifiers

/// The whole archive, fetched only when it is shared: nothing is written to disk by the app.
private struct ArchiveFile: Transferable {
  let client: APIClient

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .json) { try await $0.client.exportArchive() }
      .suggestedFileName("moneyrill-archive.json")
  }
}

private struct AccountsFile: Transferable {
  let client: APIClient

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .commaSeparatedText) { try await $0.client.exportAccountsCSV() }
      .suggestedFileName("moneyrill-accounts.csv")
  }
}

/// Export, import and accounts kept by hand.
struct DataPage: View {
  @Environment(AppModel.self) private var model
  @State private var choosing = false
  @State private var archive: (preview: ArchivePreview, data: Data)?
  @State private var confirming = false
  @State private var error: String?
  @State private var adding = false

  var body: some View {
    #if os(macOS)
      actions(SettingsCards {
        if let error { Text(error).font(.caption).foregroundStyle(.negative) }
        SettingsCard(
          icon: "arrow.down.circle", title: "Your data travels with you",
          description:
            "Download a portable archive of accounts, balances and holdings. Provider credentials are never included."
        ) {
          SettingsButtons {
            if let client = model.client {
              ShareLink(item: ArchiveFile(client: client), preview: SharePreview("Moneyrill archive")) {
                Label("Download JSON archive", systemImage: "arrow.down.to.line")
              }
              ShareLink(item: AccountsFile(client: client), preview: SharePreview("Account balances")) {
                Text("Download accounts CSV")
              }
            }
            Button("Import JSON archive") { choosing = true }
            Button("Add manual account", systemImage: "plus") {
              model.error = nil
              adding = true
            }
          }
          Fineprint(
            "Imports are merged into your accounts. Re-imports of the same archive are deduplicated. Back up the database and token key separately for full recovery."
          )
        }
      })
    #else
      phone
    #endif
  }

  private var phone: some View {
    actions(Form {
      if let error { ErrorSection(message: error) }
      Section {
        if let client = model.client {
          ShareLink(item: ArchiveFile(client: client), preview: SharePreview("Moneyrill archive")) {
            Label("Download JSON archive", systemImage: "square.and.arrow.up")
          }
          ShareLink(item: AccountsFile(client: client), preview: SharePreview("Account balances")) {
            Label("Download accounts CSV", systemImage: "tablecells")
          }
        }
        Button("Import JSON archive", systemImage: "square.and.arrow.down") { choosing = true }
        Button("Add manual account", systemImage: "plus") {
          model.error = nil
          adding = true
        }
      } header: {
        Text("Your data travels with you")
      } footer: {
        Text(
          "Provider credentials are never included. Imports are merged into your accounts and re-imports are deduplicated. Back up the database volume and token key separately for full recovery."
        )
      }
    }
    .settingsStyle("Data"))
  }

  /// The file picker, the manual account sheet and the archive alert, on both layouts.
  private func actions(_ content: some View) -> some View {
    content
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { chose($0) }
    .sheet(isPresented: $adding) { ManualAccountSheet() }
    #if DEBUG
      // Development only: MONEYRILL_OPEN_SHEET=manualAccount opens the manual account sheet.
      .task {
        if ProcessInfo.processInfo.environment["MONEYRILL_OPEN_SHEET"] == "manualAccount" {
          try? await Task.sleep(for: .seconds(3))
          adding = true
        }
      }
    #endif
    .alert("Import archive", isPresented: $confirming, presenting: archive) { archive in
      Button("Import these records") { importArchive(archive.data) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "\($0.preview.sentence)\n\nThese records will be merged with your accounts. Existing connections and data are preserved."
      )
    }
  }

  private func chose(_ result: Result<URL, any Error>) {
    error = nil
    do {
      let url = try result.get()
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      if (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > ArchivePreview.maxBytes {
        throw ArchivePreview.Invalid(errorDescription: "The file is too large")
      }
      let data = try Data(contentsOf: url)
      archive = (try ArchivePreview.read(data), data)
      confirming = true
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func importArchive(_ data: Data) {
    Task {
      model.error = nil
      if await model.perform("Archive imported", { _ = try await $0.importArchive(data) }) {
        model.input.dataset = "connected"
      } else {
        error = model.error
      }
    }
  }
}
