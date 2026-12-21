import MoneyrillKit
import SwiftUI

/// The sync schedule and the latest syncs.
struct SyncPage: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @State private var saved: SyncSchedule?
  @State private var form: ScheduleSettings?
  @State private var message: String?

  var body: some View {
    Form {
      if let saved, form != nil {
        schedule(saved)
      } else if let message {
        ErrorSection(message: message)
      }
      activity
    }
    .settingsStyle("Sync")
    .refreshable { await model.load() }
    .task {
      do {
        if let schedule = try await model.client?.syncSchedule() { show(schedule) }
      } catch {
        model.handle(error)
        message = error.localizedDescription
      }
    }
  }

  private func show(_ schedule: SyncSchedule) {
    saved = schedule
    form = SettingsText.form(schedule)
  }

  /// A binding into the form, which exists whenever these controls are shown.
  private func field<Value>(_ path: WritableKeyPath<ScheduleSettings, Value>, _ fallback: Value) -> Binding<Value> {
    Binding(get: { form?[keyPath: path] ?? fallback }, set: { form?[keyPath: path] = $0 })
  }

  private var time: Binding<Date> {
    Binding(
      get: {
        let parts = SettingsText.clockParts(form?.time ?? "")
        return Calendar.current.date(bySettingHour: parts.hour, minute: parts.minute, second: 0, of: Date()) ?? Date()
      },
      set: {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
        form?.time = SettingsText.clockText(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
      })
  }

  @ViewBuilder private func schedule(_ saved: SyncSchedule) -> some View {
    let frequency = form?.frequency ?? .days
    Section {
      SentenceView(
        sentence: Summary(format: money).scheduleSentence(
          enabled: saved.enabled, frequency: saved.frequency, every: saved.every, weekday: saved.weekday,
          day: saved.day, time: saved.time))
    } footer: {
      #if os(macOS)
        Text("Moneyrill syncs on this schedule while it is running, in the menu bar too. Failed syncs keep the previous balances.")
      #else
        Text("The worker syncs on this schedule while Docker is running. Failed syncs keep the previous balances.")
      #endif
    }
    Section {
      Toggle("Sync automatically", isOn: field(\.enabled, false))
      Group {
        Picker(
          "How often",
          selection: Binding(
            get: { frequency },
            set: {
              form?.frequency = $0
              form?.every = 1
            })
        ) {
          ForEach([SyncFrequency.hours, .days, .weekly, .monthly], id: \.self) {
            Text(SettingsText.frequencyLabel($0)).tag($0)
          }
        }
        .pickerStyle(.navigationLink)
        switch frequency {
        case .hours:
          Picker("Hours between syncs", selection: field(\.every, 1)) {
            ForEach(SettingsText.hourSteps, id: \.self) { Text($0 == 1 ? "1 hour" : "\($0) hours").tag($0) }
          }
          Picker(
            "Minute past the hour",
            selection: Binding(
              get: { SettingsText.clockParts(form?.time ?? "").minute },
              set: { form?.time = SettingsText.clockText(hour: 0, minute: $0) })
          ) {
            ForEach([0, 15, 30, 45], id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
          }
        case .weekly:
          Picker("Day of the week", selection: field(\.weekday, 0)) {
            ForEach(SettingsText.weekdays.indices, id: \.self) { Text(SettingsText.weekdays[$0]).tag($0) }
          }
        case .monthly:
          Picker("Day of the month", selection: field(\.day, 1)) {
            ForEach(1...28, id: \.self) { Text("\($0)").tag($0) }
          }
        default:
          Picker("Days between syncs", selection: field(\.every, 1)) {
            ForEach(1...15, id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
          }
        }
        if frequency != .hours { DatePicker("Time of day", selection: time, displayedComponents: .hourAndMinute) }
      }
      .disabled(!(form?.enabled ?? false))
    } footer: {
      Text(note(saved))
    }
    Section {
      if let zone = form?.timezone, zone != TimeZone.current.identifier {
        Button("Use this device's (\(TimeZone.current.identifier))") { form?.timezone = TimeZone.current.identifier }
      }
      Button("Save schedule") {
        guard let form else { return }
        save { try await $0.setSyncSchedule(form) }
      }
      .disabled(!(form.map { SettingsText.changed($0, from: saved) } ?? false))
      if saved.source == "settings" {
        Button("Use the default") { save { try await $0.resetSyncSchedule() } }
      }
      if let message { Text(message).font(.caption) }
    }
  }

  private func note(_ saved: SyncSchedule) -> String {
    var text = "Times are in \(form?.timezone ?? saved.timezone). "
    if saved.frequency == nil && saved.source == "default" {
      text += "The deployment uses a custom SYNC_CRON; saving here replaces it. "
    }
    if form?.frequency == .days && (form?.every ?? 1) > 1 {
      text += "Every few days counts from the 1st of each month, so the gap can be shorter when a month ends. "
    }
    return text + "The default (1 PM Pacific every day, unless the server says otherwise) applies until you save one."
  }

  private func save(_ work: @escaping (APIClient) async throws -> SyncSchedule) {
    guard let client = model.client else { return }
    Task {
      do {
        show(try await work(client))
        message = "Saved. The worker applies it within a minute."
      } catch {
        model.handle(error)
        message = error.localizedDescription
      }
    }
  }

  private var activity: some View {
    Section("Sync activity") {
      let runs = model.overview?.runs ?? []
      if runs.isEmpty { Text("No syncs yet.").font(.caption).foregroundStyle(.mutedText) }
      ForEach(runs) { run in
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Badge(text: run.status, kind: run.status == "partial" ? .warning : .success)
            Spacer()
            Text(dateTimeText(run.startedAt)).font(.caption2).foregroundStyle(.mutedText)
          }
          Text(run.message.isEmpty ? "Sync in progress" : run.message).font(.caption)
        }
      }
    }
  }
}

/// A server time in the phone's own words, "" when there is none.
func dateTimeText(_ iso: String?, time: Bool = true) -> String {
  guard let iso,
    let date = try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  else { return "" }
  return date.formatted(date: .abbreviated, time: time ? .shortened : .omitted)
}
