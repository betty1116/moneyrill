import MoneyrillKit
import SwiftUI

/// The range: a preset, the last N units, two days, or all time. Nothing changes until Apply.
struct ReportDateSheet: View {
  private enum Mode: String, CaseIterable { case preset = "Preset", last = "Last", range = "Range", all = "All time" }

  @Environment(\.dismiss) private var dismiss
  @Binding var spec: DateSpec
  @State private var mode = Mode.preset
  @State private var preset = DatePreset.thisYear
  @State private var count = ""
  @State private var unit = DateUnit.month
  @State private var from = Date()
  @State private var to = Date()

  private var draft: DateSpec? {
    switch mode {
    case .preset: return .preset(preset)
    case .all: return .all
    case .last:
      guard let n = Int(count), n >= 1, n <= unit.maxN else { return nil }
      return .last(n: n, unit: unit)
    case .range:
      let a = CalendarMath.todayIso(now: from)
      let b = CalendarMath.todayIso(now: to)
      return a <= b ? .range(from: a, to: b) : nil
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Picker("Date range type", selection: $mode) {
          ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        switch mode {
        case .preset:
          Picker("Preset", selection: $preset) {
            ForEach(DatePreset.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .pickerStyle(.inline)
        case .last:
          TextField("Number", text: $count).keyboardType(.numberPad)
          Picker("Unit", selection: $unit) {
            ForEach(DateUnit.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
          }
        case .range:
          DatePicker("From", selection: $from, displayedComponents: .date)
          DatePicker("To", selection: $to, displayedComponents: .date)
          if draft == nil { Text("The start must not be after the end.").foregroundStyle(.negative) }
        case .all:
          Text("Every transaction.")
        }
        if let draft, draft != .all {
          let bounds = ReportDates.resolveSpec(draft, CalendarMath.todayIso())
          Text(ReportDates.rangeLabel(bounds.from, bounds.to)).foregroundStyle(.mutedText)
        }
      }
      .sheetPage()
      .navigationTitle("Date range")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Apply") {
            if let draft { spec = draft }
            dismiss()
          }
          .disabled(draft == nil)
        }
      }
    }
    .tint(.sage)
    .onAppear(perform: fill)
  }

  private func fill() {
    let today = CalendarMath.todayIso()
    from = dateOf(CalendarMath.addDays(today, -29))
    to = dateOf(today)
    switch spec {
    case .all: mode = .all
    case .preset(let id): (mode, preset) = (.preset, id)
    case .last(let n, let u): (mode, count, unit) = (.last, String(n), u)
    case .range(let a, let b): (mode, from, to) = (.range, dateOf(a), dateOf(b))
    }
  }
}

/// Categories and accounts. An empty choice means everything, and picking everything is stored as that.
struct ReportFilterSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Binding var scope: ReportScope
  let categories: [MoneyrillKit.Category]
  @State private var picked: Set<Int> = []
  @State private var pickedAccounts: Set<String> = []
  @State private var search = ""

  // Transfers never count as income or spending.
  private var usable: [MoneyrillKit.Category] { categories.filter { $0.type != .transfer } }
  private var accounts: [Account] {
    (model.overview?.accounts ?? []).filter { $0.kind == .cash || $0.kind == .credit }
  }

  var body: some View {
    let found = usable.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    NavigationStack {
      List {
        Section("Accounts") {
          ForEach(accounts.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { a in
            row(a.name + (a.mask.map { " (…\($0))" } ?? ""), on: pickedAccounts.contains(a.id)) {
              pickedAccounts.formSymmetricDifference([a.id])
            }
          }
        }
        ForEach([CategoryType.income, .expense], id: \.self) { type in
          ForEach(Transactions.groupCategories(found.filter { $0.type == type }), id: \.group) { group in
            Section("\(type == .income ? "Income" : "Expenses") · \(group.group)") {
              let ids = Set(group.categories.map(\.id))
              row("All of \(group.group)", on: ids.isSubset(of: picked)) {
                if ids.isSubset(of: picked) { picked.subtract(ids) } else { picked.formUnion(ids) }
              }
              ForEach(group.categories) { c in
                row("\(c.emoji ?? "") \(c.name)", on: picked.contains(c.id)) {
                  picked.formSymmetricDifference([c.id])
                }
              }
            }
          }
        }
      }
      .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search…")
      .sheetPage()
      .navigationTitle(
        "\(picked.count + pickedAccounts.count) filter\(picked.count + pickedAccounts.count == 1 ? "" : "s")")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Apply") {
            scope.categories = picked.count == usable.count ? [] : picked.sorted()
            scope.accounts = pickedAccounts.count == accounts.count ? [] : pickedAccounts.sorted()
            dismiss()
          }
        }
        ToolbarItem(placement: .bottomBar) {
          Button("Clear") {
            picked = []
            pickedAccounts = []
          }
        }
      }
    }
    .tint(.sage)
    .onAppear {
      picked = Set(scope.categories)
      pickedAccounts = Set(scope.accounts)
    }
  }

  private func row(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack {
        Text(label).foregroundStyle(.textColor)
        Spacer()
        if on { Image(systemName: "checkmark") }
      }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// The period a report covers, beside its title.
struct ReportDateButton: View {
  @Binding var spec: DateSpec
  @State private var dates = false

  var body: some View {
    Button {
      dates = true
    } label: {
      #if os(macOS)
        // The web's pill: a calendar and the range.
        Label(ReportDates.specLabel(spec), systemImage: "calendar")
          .font(.caption.weight(.medium))
          .foregroundStyle(.sage)
          .padding(.horizontal, 14).padding(.vertical, 8)
          .background(Color.sage.opacity(0.14), in: Capsule())
          .contentShape(Capsule())
      #else
        HStack(spacing: 4) {
          Text(ReportDates.specLabel(spec))
          Image(systemName: "chevron.down").font(.caption.weight(.semibold))
        }
        .font(.body.weight(.medium))
        .foregroundStyle(.sage)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
      #endif
    }
    .buttonStyle(.borderless)
    .accessibilityIdentifier("reportDate")
    .sheet(isPresented: $dates) { ReportDateSheet(spec: $spec) }
  }
}
