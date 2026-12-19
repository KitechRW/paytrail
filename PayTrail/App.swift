import Charts
import SwiftData
import SwiftUI

@Model final class Snapshot {
  @Attribute(.externalStorage) var data: Data
  init(data: Data) { self.data = data }
}

@MainActor final class Store: ObservableObject {
  @Published var book = Ledger()
  @Published var error: String?
  @Published var ready = false
  @Published var resetID = UUID()
  private var snapshot: Snapshot?
  private var context: ModelContext?

  func load(_ db: ModelContext) {
    do {
      context = db
      snapshot = try db.fetch(FetchDescriptor<Snapshot>()).first
      if let snapshot {
        let value = try JSONDecoder().decode(Ledger.self, from: snapshot.data)
        guard value.valid else { throw CocoaError(.fileReadCorruptFile) }
        book = value
      }
      ready = true
    } catch { self.error = error.localizedDescription }
  }

  @discardableResult func save(_ value: Ledger) -> Bool {
    guard value.valid, let context else {
      error =
        "Check the amount, required fields, template and category. Names must be unique within a category."
      return false
    }
    do {
      let data = try JSONEncoder().encode(value)
      let row = snapshot ?? Snapshot(data: data)
      if snapshot == nil { context.insert(row) }
      row.data = data
      try context.save()
      snapshot = row
      book = value
      return true
    } catch {
      context.rollback()
      self.error = error.localizedDescription
      return false
    }
  }
}

@main struct PayTrailApp: App {
  var body: some Scene {
    WindowGroup { Root() }.modelContainer(for: Snapshot.self)
  }
}

let pine = Color(red: 0.04, green: 0.31, blue: 0.27)
func money(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "en_US"))) + " RWF" }

struct Root: View {
  @Environment(\.modelContext) private var context
  @StateObject private var store = Store()
  @ObservedObject private var inbox = MoneyInbox.shared
  @State private var tab = 0
  @State private var newID = UUID()
  @State private var filters = Filters()
  @State private var overviewEntry: Entry?
  @State private var historyEntry: Entry?
  var body: some View {
    Group {
      if store.ready {
        // Reserve menu space inside the keyboard-adjusted safe area.
        GeometryReader { viewport in
          VStack(spacing: 0) {
            TabView(selection: $tab) {
              NavigationStack {
                Dashboard(filters: $filters, tab: $tab, draft: $overviewEntry)
                  .editorDestination($overviewEntry) { entry in
                    Editor(initial: entry) { _ in overviewEntry = nil }.id(entry.id)
                  }
              }.toolbar(.hidden, for: .tabBar).tag(0)
              NavigationStack {
                History(filters: $filters, draft: $historyEntry)
                  .editorDestination($historyEntry) { entry in
                    Editor(initial: entry) { _ in historyEntry = nil }.id(entry.id)
                  }
              }.toolbar(.hidden, for: .tabBar).tag(1)
              NavigationStack {
                Editor(initial: Entry()) { saved in
                  filters = Filters(period: "All time")
                  newID = UUID()
                  tab = 1
                  historyEntry = saved
                }.id(newID)
                  .editorDestination($inbox.pending) { entry in
                    if entry.repeatsConfirmation(in: store.book) {
                      ContentUnavailableView(
                        "Already recorded", systemImage: "checkmark.circle",
                        description: Text(
                          "A matching transaction is already in this ledger. Check Transactions before adding another."
                        ))
                    } else if store.book.entries.contains(where: {
                      entry.matchesRide($0, categoryID: store.book.motoCategoryID)
                    }) {
                      RideReview(message: entry) {
                        inbox.pending = nil
                        historyEntry = nil
                        overviewEntry = nil
                        filters = Filters(period: "All time")
                        tab = 1
                      }
                    } else {
                      Editor(initial: entry) { _ in
                        inbox.pending = nil
                        historyEntry = nil
                        filters = Filters(period: "All time")
                        tab = 1
                      }.id(entry.id)
                    }
                  }
              }.toolbar(.hidden, for: .tabBar).tag(2)
              NavigationStack { Categories(parent: nil) }
                .toolbar(.hidden, for: .tabBar).tag(3)
              NavigationStack { SettingsPage() }
                .toolbar(.hidden, for: .tabBar).tag(4)
            }
            .id(store.resetID)
            .onChange(of: store.resetID) {
              inbox.pending = nil
              overviewEntry = nil
              historyEntry = nil
              filters = Filters()
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxHeight: .infinity)
            BottomMenu(tab: $tab).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
          }
          .frame(width: viewport.size.width, height: viewport.size.height)
        }
      } else {
        Button("Retry opening ledger") { store.load(context) }
      }
    }
    .task { store.load(context) }
    .onChange(of: inbox.issue, initial: true) {
      if let issue = inbox.issue {
        store.error = issue
        inbox.issue = nil
      }
    }
    .onChange(of: inbox.pending?.id, initial: true) {
      if inbox.pending != nil { tab = 2 }
    }
    .environmentObject(store)
    .alert(
      "Ledger unavailable",
      isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })
    ) {
      Button("OK") {}
    } message: {
      Text(store.error ?? "")
    }
  }
}

struct Controls: View {
  @EnvironmentObject var store: Store
  @Binding var f: Filters
  var body: some View {
    Section {
      Picker("Period", selection: $f.period) {
        ForEach(["This month", "Last month", "This year", "Custom", "All time"], id: \.self) {
          Text($0)
        }
      }
      if f.period == "Custom" {
        DatePicker("From", selection: $f.start, in: ...f.end, displayedComponents: .date)
        DatePicker("Through", selection: $f.end, in: f.start..., displayedComponents: .date)
      }
      DisclosureGroup(
        "Filters"
          + (f.method + f.status + f.direction + store.book.name(f.category) == ""
            ? "" : " • Active")
      ) {
        Picker("Method", selection: $f.method) {
          Text("All").tag("")
          ForEach(methods, id: \.self) { Text($0) }
        }
        Picker("Status", selection: $f.status) {
          Text("All").tag("")
          ForEach(statuses, id: \.self) { Text($0) }
        }
        Picker("Direction", selection: $f.direction) {
          Text("All").tag("")
          ForEach(directions, id: \.self) { Text($0) }
        }
        Picker("Category", selection: $f.category) {
          Text("All").tag(UUID?.none)
          ForEach(store.book.options()) { Text($0.name).tag(Optional($0.id)) }
        }.onChange(of: f.category) { f.child = nil }
        if let c = f.category {
          Picker("Subcategory", selection: $f.child) {
            Text("All").tag(UUID?.none)
            ForEach(store.book.options(c)) { Text($0.name).tag(Optional($0.id)) }
          }
        }
        Button("Reset filters") { f = Filters(period: "All time") }
      }
    }
  }
}

struct EntryRow: View {
  @EnvironmentObject var store: Store
  let entry: Entry
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(entry.payee)
        Spacer()
        Text(money(entry.direction == "Expense" ? entry.cost : entry.amount)).monospacedDigit()
      }.font(.headline)
      if let fee = entry.fee {
        Text("Amount " + money(entry.amount) + " · Fee " + money(fee)).font(.caption)
          .foregroundStyle(.secondary)
      }
      Text(
        [store.book.name(entry.category), store.book.name(entry.child), entry.method].filter {
          !$0.isEmpty
        }.joined(separator: " · "))
      HStack {
        Text(entry.date, style: .date)
        Spacer()
        Text(entry.direction + " · " + entry.status).bold()
      }.font(.caption)
    }.font(.subheadline).foregroundStyle(.primary).padding(.vertical, 5).contentShape(Rectangle())
  }
}

struct History: View {
  @EnvironmentObject var store: Store
  @Binding var filters: Filters
  @Binding var draft: Entry?
  var body: some View {
    let days = Dictionary(grouping: filters.select(store.book.entries)) {
      Calendar.current.startOfDay(for: $0.date)
    }
    List {
      Controls(f: $filters)
      if days.isEmpty { Text("No matching transactions") }
      ForEach(days.keys.sorted(by: >), id: \.self) { day in
        Section(day.formatted(date: .long, time: .omitted)) {
          ForEach(days[day] ?? []) { e in
            Button {
              draft = e
            } label: {
              EntryRow(entry: e)
            }.buttonStyle(.plain)
          }
        }
      }
    }.navigationTitle("Transactions").toolbar { ReportButton(filters: filters) }.searchable(
      text: $filters.query, prompt: "Payee, purpose or notes")
  }
}

struct Dashboard: View {
  @EnvironmentObject var store: Store
  @Binding var filters: Filters
  @Binding var tab: Int
  @Binding var draft: Entry?
  @State private var scope = Filters()
  var body: some View {
    let rows = scope.select(store.book.entries)
    let spent = rows.map(\.spending).reduce(0, +)
    let pending = rows.filter { $0.status == "Pending" && $0.direction == "Expense" }.map(\.cost)
      .reduce(0, +)
    List {
      Section {
        VStack(alignment: .leading, spacing: 12) {
          Label("Successful expenses", systemImage: "arrow.up.right.circle").font(.subheadline)
          Text(money(spent)).font(.largeTitle.bold()).minimumScaleFactor(0.5)
          Text("Includes " + money(rows.map(\.expenseFees).reduce(0, +)) + " in charges").font(
            .footnote)
          Divider().overlay(.white.opacity(0.35))
          Text("Pending  ·  " + money(pending)).bold()
        }.foregroundStyle(.white).padding(.vertical, 12).listRowBackground(pine)
      }
      Section {
        NavigationLink {
          MotoPayment()
        } label: {
          HStack(spacing: 12) {
            Image(systemName: "road.lanes").font(.title2).foregroundStyle(.white)
              .frame(width: 44, height: 44).background(pine, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
              Text("Pay Moto").font(.headline)
              Text("Fare and driver’s number or code").font(.footnote).foregroundStyle(.secondary)
            }
          }.padding(.vertical, 3)
        }
      }
      Section {
        ForEach(BalanceSource.allCases, id: \.self) { source in
          VStack(alignment: .leading, spacing: 5) {
            LabeledContent(source.rawValue) {
              if let balance = store.book.latestBalance(source) {
                Text(money(balance.amount)).bold().monospacedDigit().foregroundStyle(pine)
              } else {
                Text("No SMS yet")
              }
            }
            if let balance = store.book.latestBalance(source) {
              Text(balance.date, format: .dateTime.day().month().year().hour().minute().second())
                .font(.caption).foregroundStyle(.secondary)
            }
          }
        }
        PasteButton(payloadType: String.self) { values in
          if let message = values.first { MoneyInbox.shared.receive(message) }
        }
      } header: {
        Text("Last reported balances")
      } footer: {
        Text("Paste one MoMo or BK SMS and save as Successful. Balances reflect the latest saved receipt for each provider.")
      }
      Controls(f: $scope)
      if store.book.entries.isEmpty {
        Button("Add first transaction") { tab = 2 }
      } else if rows.isEmpty {
        Text("No records in this selection")
      }
      if spent > 0 {
        Breakdown(rows: rows, total: spent) { group in
          filters = scope
          filters.category = group.parent ?? group.id
          filters.child = group.parent == nil ? nil : group.id
          filters.direction = "Expense"
          filters.status = "Successful"
          tab = 1
        }
      }
      Section("Recent · \(rows.count) records") {
        ForEach(Array(rows.prefix(5))) { e in
          Button {
            draft = e
          } label: {
            EntryRow(entry: e)
          }.buttonStyle(.plain)
        }
      }
      Text(
        "PayTrail-generated record · User entered. Spending includes successful expenses only. Pending expenses are separate."
      ).font(.footnote).foregroundStyle(.secondary)
    }.navigationTitle("PayTrail").toolbar { ReportButton(filters: scope) }
  }
}

struct Breakdown: View {
  @EnvironmentObject var store: Store
  let rows: [Entry]
  let total: Int
  let open: (Grouping) -> Void
  func amount(_ g: Grouping) -> Int {
    rows.filter { $0.category == g.id || $0.child == g.id }.map(\.spending).reduce(0, +)
  }
  func line(_ g: Grouping) -> some View {
    let value = amount(g)
    return Button {
      open(g)
    } label: {
      VStack(alignment: .leading) {
        HStack {
          Text(g.name)
          Spacer()
          Text(money(value)).bold()
        }
        ProgressView(value: Double(value) / Double(total)).tint(.teal)
        Text(
          (Double(value) / Double(total)).formatted(.percent.precision(.fractionLength(1)))
            + " of spending"
        ).font(.caption)
      }.padding(.leading, g.parent == nil ? 0 : 20)
    }.buttonStyle(.plain)
  }
  var body: some View {
    let months = Dictionary(grouping: rows.filter { $0.spending > 0 }) {
      Calendar.current.dateInterval(of: .month, for: $0.date)!.start
    }
    Section("Monthly spending · RWF") {
      Chart(months.keys.sorted(), id: \.self) { month in
        BarMark(
          x: .value("Month", month, unit: .month),
          y: .value("RWF", months[month]!.map(\.spending).reduce(0, +))
        ).foregroundStyle(.teal)
      }.frame(height: 140)
      DisclosureGroup("Monthly totals") {
        ForEach(months.keys.sorted(), id: \.self) { month in
          LabeledContent(
            month.formatted(.dateTime.month().year()),
            value: money(months[month]!.map(\.spending).reduce(0, +)))
        }
      }
    }
    Section("Top spending · \(rows.filter { $0.spending > 0 }.count) expenses") {
      ForEach(store.book.options().sorted { amount($0) > amount($1) }) { g in
        if amount(g) > 0 {
          line(g)
          ForEach(store.book.options(g.id)) { sub in
            if amount(sub) > 0 { line(sub) }
          }
        }
      }
    }
  }
}
