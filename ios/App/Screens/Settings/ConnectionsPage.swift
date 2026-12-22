import MoneyrillKit
import SwiftUI

/// Bank and brokerage connections: whether all is well, a sync on demand, and a page for each.
struct ConnectionsPage: View {
  @Environment(AppModel.self) private var model
  @State private var connecting = false
  /// The connection the Reconnect that was tapped belongs to; nil when adding an account.
  @State private var reconnectOf: String?
  @State private var syncing = false
  @State private var disconnecting: Connection?

  var body: some View {
    #if os(macOS)
      mac
        .onAppear { model.error = nil }
        .modifier(ConnectInWebApp(isPresented: $connecting, connection: reconnectOf))
    #else
      phone
    #endif
  }

  #if os(macOS)
    /// The web's card: the connections as tiles, two to a row, each with Reconnect and Disconnect, then the buttons.
    private var mac: some View {
      let connections = ConnectionText.sorted(model.overview?.connections ?? [])
      let keys = model.overview?.hasPlaidKeys ?? false
      return SettingsCards {
        SettingsCard(
          icon: "building.columns", title: model.isStaging ? "Sandbox connections" : "Connections",
          description: model.isStaging
            ? "Test bank and brokerage connections with fake data, separately from production."
            : "Connect your bank or brokerage. Your balances and holdings stay available locally between syncs."
        ) {
          if let error = model.error { Text(error).font(.caption).foregroundStyle(.negative).padding(.bottom, 8) }
          if connections.isEmpty {
            Text("No connections yet. Add a bank or brokerage below.").font(.caption).foregroundStyle(.mutedText)
          } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
              ForEach(connections) { tile($0) }
            }
          }
          SettingsButtons {
            Button("Add an account", systemImage: "plus") {
              reconnectOf = nil
              connecting = true
            }
            .disabled(!keys)
            .buttonStyle(.settingsPrimary)
            Button(syncing ? "Syncing…" : "Sync connected accounts", systemImage: "arrow.clockwise", action: sync)
              .disabled(syncing || !connections.contains(where: ConnectionText.isLive))
          }
          .padding(.top, 16)
          if !keys { Fineprint("Plaid credentials are not configured for this environment. Manual accounts remain available.") }
        }
      }
      .confirmationDialog(
        "Disconnect \(disconnecting?.institution ?? "")?",
        isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
        titleVisibility: .visible, presenting: disconnecting
      ) { connection in
        Button("Disconnect institution", role: .destructive) {
          Task { await model.perform("Disconnected") { _ = try await $0.disconnect(connection: connection.id) } }
        }
      } message: { _ in
        Text(
          "This removes the Plaid connection and stops future syncs. Saved balances and history remain. Connecting again later can create a new Item."
        )
      }
    }

    private func tile(_ connection: Connection) -> some View {
      let failing = ConnectionText.isFailing(connection)
      return VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 14) {
          InstitutionCircle(name: connection.institution)
          VStack(alignment: .leading, spacing: 4) {
            Text(connection.institution).font(.subheadline)
            Text(note(connection) + (failing ? " · " + ConnectionText.problem(connection) : ""))
              .font(.caption2).foregroundStyle(.mutedText)
          }
          Spacer()
          if failing { Badge(text: "Needs attention", kind: .warning) }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(connection.lastSynced == nil ? "Not synced yet" : "Last sync: \(dayText(connection.lastSynced))")
          if connection.createdAt != nil { Text("Added: \(dateTimeText(connection.createdAt, time: false))") }
          if connection.consentExpiresAt != nil {
            Text("Consent expires: \(dateTimeText(connection.consentExpiresAt, time: false))")
          }
        }
        .font(.caption2)
        .foregroundStyle(.mutedText)
        if ConnectionText.isLive(connection) {
          HStack(spacing: 6) {
            Button("Reconnect") {
              reconnectOf = connection.id
              connecting = true
            }
            Button("Disconnect") { disconnecting = connection }
          }
        }
      }
      .padding(20)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(failing ? Color.surface : Color.mutedSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
      .overlay {
        if failing { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.clay, lineWidth: 1.5) }
      }
    }
  #endif

  private var phone: some View {
    let connections = model.overview?.connections ?? []
    let keys = model.overview?.hasPlaidKeys ?? false
    return Form {
      if let error = model.error { ErrorSection(message: error) }
      Section { top(connections).clearRow(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)) }
      if !connections.isEmpty {
        Section {
          ForEach(ConnectionText.sorted(connections)) { connection in
            NavigationLink {
              ConnectionPage(id: connection.id)
            } label: {
              row(connection)
            }
          }
        }
      }
      Section {
        Button("Add an account", systemImage: "plus") {
          reconnectOf = nil
          connecting = true
        }.disabled(!keys)
      } footer: {
        if !keys { Text("Plaid credentials are not configured for this environment. Manual accounts remain available.") }
      }
    }
    .settingsStyle(model.isStaging ? "Sandbox connections" : "Connections")
    .onAppear { model.error = nil }
    .modifier(ConnectInWebApp(isPresented: $connecting, connection: reconnectOf))
  }

  private func top(_ connections: [Connection]) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      SentenceView(sentence: ConnectionText.sentence(connections, syncing: syncing), size: 28)
      if connections.contains(where: ConnectionText.isLive) {
        Button(action: sync) {
          HStack(spacing: 8) {
            // The spinner takes the arrow's place and size, so the button does not grow while syncing.
            Image(systemName: "arrow.clockwise")
              .opacity(syncing ? 0 : 1)
              .overlay { if syncing { ProgressView().controlSize(.small) } }
            Text(syncing ? "Syncing…" : "Sync now")
          }
          .fontWeight(.medium)
          .foregroundStyle(syncing ? Color.mutedText : Color.onInk)
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(syncing)
        let last = ConnectionText.lastSynced(connections)
        Text(last == nil ? "Not synced yet" : "Last sync: \(dayText(last))")
          .font(.caption)
          .foregroundStyle(.mutedText)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
      }
    }
  }

  private func row(_ connection: Connection) -> some View {
    let failing = ConnectionText.isFailing(connection)
    return SideBySide {
      HStack(spacing: 12) {
        InstitutionCircle(name: connection.institution)
        VStack(alignment: .leading, spacing: 2) {
          Text(connection.institution)
          Text(failing ? problem(connection) : note(connection)).font(.caption).foregroundStyle(.mutedText)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      if failing {
        // With its own style it takes its own taps; the rest of the row still opens the connection's page.
        Button("Reconnect") {
          reconnectOf = connection.id
          connecting = true
        }
          .buttonStyle(.bordered)
          .buttonBorderShape(.capsule)
          .tint(.warningText)
          .font(.subheadline)
          .fixedSize()
      }
    }
  }

  private func note(_ connection: Connection) -> String {
    let kind = ConnectionText.kind(connection)
    return ConnectionText.isLive(connection) ? kind : "\(kind) · Disconnected"
  }

  private func problem(_ connection: Connection) -> String {
    connection.lastSynced == nil ? "Not synced yet" : "Last synced \(dayText(connection.lastSynced, time: false))"
  }

  private func sync() {
    syncing = true
    Task {
      await model.perform("Accounts synced") { _ = try await $0.sync() }
      syncing = false
    }
  }
}

/// One connection: its dates, reconnecting and disconnecting.
private struct ConnectionPage: View {
  @Environment(AppModel.self) private var model
  let id: String
  @State private var reconnecting = false
  @State private var disconnecting = false

  var body: some View {
    Form {
      if let error = model.error { ErrorSection(message: error) }
      // Looked up each time, so that the page follows a disconnect.
      if let connection = model.overview?.connections.first(where: { $0.id == id }) { sections(connection) }
    }
    .settingsStyle(model.overview?.connections.first { $0.id == id }?.institution ?? "Connection")
    .onAppear { model.error = nil }
    .modifier(ConnectInWebApp(isPresented: $reconnecting, connection: id))
  }

  @ViewBuilder private func sections(_ connection: Connection) -> some View {
    Section {
      LabeledContent("Status", value: ConnectionText.status(connection))
      if ConnectionText.isFailing(connection) {
        LabeledContent("Problem", value: ConnectionText.problem(connection))
      }
      LabeledContent("Type", value: ConnectionText.kind(connection))
      LabeledContent(
        "Last sync",
        value: connection.lastSynced == nil ? "Not yet" : dayText(connection.lastSynced, context: .standalone))
      if connection.createdAt != nil {
        LabeledContent("Added", value: dateTimeText(connection.createdAt, time: false))
      }
      if connection.consentExpiresAt != nil {
        LabeledContent("Consent expires", value: dateTimeText(connection.consentExpiresAt, time: false))
      }
    }
    if ConnectionText.isLive(connection) {
      Section { Button("Reconnect") { reconnecting = true } }
      Section {
        Button("Disconnect", role: .destructive) { disconnecting = true }
          .confirmationDialog(
            "Disconnect \(connection.institution)?", isPresented: $disconnecting, titleVisibility: .visible
          ) {
            Button("Disconnect institution", role: .destructive) {
              Task { await model.perform("Disconnected") { _ = try await $0.disconnect(connection: id) } }
            }
          } message: {
            Text(
              "This removes the Plaid connection and stops future syncs. Saved balances and history remain. Connecting again later can create a new Item."
            )
          }
      } footer: {
        Text("Stops future syncs. Saved balances and history remain.")
      }
    }
  }
}

/// "today at 8:02 AM", or the date when it is further back.
private func dayText(_ iso: String?, time: Bool = true, context: Formatter.Context = .middleOfSentence) -> String {
  guard let iso, let date = try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  else { return "" }
  let formatter = DateFormatter()
  formatter.dateStyle = .medium
  formatter.timeStyle = time ? .short : .none
  formatter.doesRelativeDateFormatting = true
  formatter.formattingContext = context
  return formatter.string(from: date)
}
