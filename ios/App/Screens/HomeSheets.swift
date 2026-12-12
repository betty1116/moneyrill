import MoneyrillKit
import SwiftUI

/// Home's custom range: From and To, with shortcuts that fill them in. Nothing changes until Apply.
struct DateRangeSheet: View {
  private static let shortcuts: [(DatePreset, String)] = [
    (.thisMonth, "This month"), (.lastMonth, "Last month"), (.lastYear, "Last year"),
  ]

  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var from = Date()
  @State private var to = Date()

  private var ready: Bool { iso(from) < iso(to) }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
          DatePicker("To", selection: $to, in: ...Date(), displayedComponents: .date)
        } footer: {
          if !ready { Text("The start has to be before the end.").foregroundStyle(.negative) }
        }
        Section("Shortcuts") {
          ForEach(Self.shortcuts, id: \.0) { preset, label in
            Button(label) {
              let bounds = ReportDates.resolveSpec(.preset(preset), CalendarMath.todayIso())
              if let start = bounds.from, let end = bounds.to {
                from = date(start)
                to = date(end)
              }
            }
          }
        }
      }
      .navigationTitle("Custom range")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Apply") {
            model.input.customRange = CustomRange(from: iso(from), to: iso(to))
            model.input.homePeriod = Periods.custom
            dismiss()
          }
          .disabled(!ready)
        }
      }
    }
    .tint(.sage)
    .presentationDetents([.medium, .large])
    .onAppear {
      let today = CalendarMath.todayIso()
      from = date(model.input.customRange?.from ?? CalendarMath.addDays(today, -29))
      to = date(model.input.customRange?.to ?? today)
    }
  }

  private func iso(_ date: Date) -> String { CalendarMath.todayIso(now: date) }

  private func date(_ iso: String) -> Date {
    (try? Date(iso, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())) ?? Date()
  }
}

/// Which modules Home shows, and in what order. Kept on this device.
struct CustomizeHomeSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(model.homeLayout.order, id: \.self) { widget in
            Toggle(
              widget.label,
              isOn: Binding(
                get: { !model.homeLayout.hidden.contains(widget) },
                set: { _ in model.homeLayout = model.homeLayout.toggling(widget) }))
          }
          .onMove { from, to in model.homeLayout.order.move(fromOffsets: from, toOffset: to) }
        } footer: {
          Text("Choose the modules you want on Home and drag them into the order you like. This is kept on this device.")
        }
      }
      .environment(\.editMode, .constant(.active))
      .navigationTitle("Customize Home")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Done") { dismiss() } }
    }
    .tint(.sage)
  }
}
