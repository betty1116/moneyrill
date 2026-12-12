import MoneyrillKit
import SwiftUI

/// Bank and brokerage connections: their state, a sync on demand and disconnecting.
struct ConnectionsPage: View {
  @Environment(AppModel.self) private var model
  @State private var connecting = false
  @State private var disconnecting: Connection?
  @State private var syncing = false

  var body: some View {
    let connections = model.overview?.connections ?? []
    let keys = model.overview?.hasPlaidKeys ?? false
    Form {
      if let error = model.error { ErrorSection(message: error) }
      if connections.isEmpty {
        Section { Text("No connections yet.").foregroundStyle(.mutedText) }
      }
      ForEach(connections) { connection in
        Section { rows(connection) }
      }
      Section {
        Button("Add an account", systemImage: "plus") { connecting = true }.disabled(!keys)
        Button(syncing ? "Syncing…" : "Sync connected accounts", systemImage: "arrow.clockwise") { sync() }
          .disabled(syncing || !connections.contains { $0.disconnectedAt == nil })
      } footer: {
        if !keys { Text("Plaid credentials are not configured for this environment. Manual accounts remain available.") }
      }
    }
    .settingsStyle(model.isStaging ? "Sandbox connections" : "Connections")
    .onAppear { model.error = nil }
    .modifier(ConnectInWebApp(isPresented: $connecting))
  }

  @ViewBuilder private func rows(_ connection: Connection) -> some View {
    let live = connection.disconnectedAt == nil
    let failing = live && connection.lastError?.isEmpty == false
    HStack(spacing: 12) {
      InstitutionCircle(name: connection.institution)
      VStack(alignment: .leading, spacing: 2) {
        Text(connection.institution)
        Text(
          "\(connection.products.contains("investments") ? "Investments" : "Bank") · \(live ? (failing ? connection.lastError ?? "" : "Connected") : "Disconnected")"
        )
        .font(.caption)
        .foregroundStyle(.mutedText)
        if failing { Badge(text: "Needs attention", kind: .warning) }
      }
    }
    .accessibilityElement(children: .combine)
    VStack(alignment: .leading, spacing: 2) {
      Text(connection.lastSynced == nil ? "Not synced yet" : "Last sync: \(dateTimeText(connection.lastSynced))")
      if connection.createdAt != nil { Text("Added: \(dateTimeText(connection.createdAt, time: false))") }
      if connection.consentExpiresAt != nil {
        Text("Consent expires: \(dateTimeText(connection.consentExpiresAt, time: false))")
      }
    }
    .font(.caption)
    .foregroundStyle(.mutedText)
    if live {
      Button("Reconnect") { connecting = true }
      Button("Disconnect", role: .destructive) { disconnecting = connection }
        .confirmationDialog(
          "Disconnect \(connection.institution)?",
          isPresented: Binding(
            get: { disconnecting?.id == connection.id }, set: { if !$0 { disconnecting = nil } }),
          titleVisibility: .visible
        ) {
          Button("Disconnect institution", role: .destructive) {
            Task { await model.perform("Disconnected") { _ = try await $0.disconnect(connection: connection.id) } }
          }
        } message: {
          Text(
            "This removes the Plaid connection and stops future syncs. Saved balances and history remain. Connecting again later can create a new Item."
          )
        }
    }
  }

  private func sync() {
    syncing = true
    Task {
      await model.perform("Accounts synced") { _ = try await $0.sync() }
      syncing = false
    }
  }
}
