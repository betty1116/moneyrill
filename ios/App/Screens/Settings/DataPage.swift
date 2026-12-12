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
  private static let maxMonarchBytes = 10 * 1024 * 1024

  private enum Choosing { case archive, monarch }

  @Environment(AppModel.self) private var model
  @State private var choosing: Choosing?
  @State private var archive: (preview: ArchivePreview, data: Data)?
  @State private var confirming = false
  @State private var csv: String?
  @State private var summary: MonarchSummary?
  @State private var done: String?
  @State private var error: String?
  @State private var busy = false
  @State private var adding = false

  var body: some View {
    Form {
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
        Button("Import JSON archive", systemImage: "square.and.arrow.down") { choosing = .archive }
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
      Section {
        Button("Choose a Monarch CSV", systemImage: "doc") { choosing = .monarch }.disabled(busy)
        if let done { Text(done).foregroundStyle(.positive) }
      } header: {
        Text("Import from Monarch")
      } footer: {
        Text(
          "Brings in older bank and card transactions from a Monarch export. Sync your accounts first: what Plaid already has is kept. You see a summary before anything is saved, and importing the same file again is safe."
        )
      }
      if let summary { monarch(summary) }
    }
    .settingsStyle("Data")
    .fileImporter(
      isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
      allowedContentTypes: choosing == .monarch ? [.commaSeparatedText, .plainText] : [.json]
    ) { [choosing] result in
      chose(result, choosing)
    }
    .sheet(isPresented: $adding) { ManualAccountSheet() }
    .alert("Import archive", isPresented: $confirming, presenting: archive) { archive in
      Button("Import these records") { importArchive(archive.data) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "\($0.preview.sentence)\n\nThese records will be merged with your accounts. Existing connections and data are preserved."
      )
    }
  }

  @ViewBuilder private func monarch(_ summary: MonarchSummary) -> some View {
    let changes = summary.totals.toImport + summary.totals.toMerge
    Section("This is what would happen") {
      ForEach(SettingsText.monarchLines(summary), id: \.self) { Text($0).font(.subheadline) }
      if !summary.newCategories.isEmpty {
        Text(
          "New categories, in the group \"Imported from Monarch\": "
            + summary.newCategories.map { "\($0.name) (\($0.rows))" }.joined(separator: ", ")
        )
        .font(.caption)
      }
    }
    Section("Monarch accounts") {
      ForEach(summary.accounts, id: \.label) { account in
        LabeledContent {
          Text(account.matched ?? account.skipped ?? "")
        } label: {
          Text(account.label)
          Text("\(account.rows) rows").font(.caption)
        }
      }
    }
    Section {
      Button("Import \(changes) changes") { commit() }.disabled(busy || changes == 0)
      Button("Cancel", role: .cancel) {
        self.summary = nil
        csv = nil
      }
    } footer: {
      if changes == 0 { Text("Nothing to import from this file.") }
    }
  }

  private func chose(_ result: Result<URL, any Error>, _ kind: Choosing?) {
    error = nil
    done = nil
    do {
      let url = try result.get()
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let limit = kind == .monarch ? Self.maxMonarchBytes : ArchivePreview.maxBytes
      if (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > limit {
        throw ArchivePreview.Invalid(errorDescription: "The file is too large")
      }
      let data = try Data(contentsOf: url)
      if kind == .monarch {
        dryRun(String(decoding: data, as: UTF8.self))
      } else {
        archive = (try ArchivePreview.read(data), data)
        confirming = true
      }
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

  private func dryRun(_ text: String) {
    guard let client = model.client else { return }
    busy = true
    summary = nil
    Task {
      do {
        summary = try await client.importMonarch(csv: text, commit: false)
        csv = text
      } catch {
        model.handle(error)
        self.error = error.localizedDescription
      }
      busy = false
    }
  }

  private func commit() {
    guard let client = model.client, let csv else { return }
    busy = true
    Task {
      do {
        let result = try await client.importMonarch(csv: csv, commit: true)
        done = result.applied.map(SettingsText.monarchDone)
        summary = nil
        self.csv = nil
        await model.load()
      } catch {
        model.handle(error)
        self.error = error.localizedDescription
      }
      busy = false
    }
  }
}
