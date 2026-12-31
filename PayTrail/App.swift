import Charts
import SwiftData
import SwiftUI

@Model final class Snapshot {
  @Attribute(.externalStorage) var data: Data
  var workspace: String = "Personal"
  init(data: Data, workspace: String = "Personal") { self.data = data; self.workspace = workspace }
}

@MainActor final class Store: ObservableObject {
  @Published var book = Ledger()
  @Published var error: String?
  @Published var ready = false
  @Published var resetID = UUID()
  private var snapshot: Snapshot?
  private var context: ModelContext?

  func load(_ db: ModelContext, workspace: String = "Personal") {
    do {
      context = db
      let descriptor = FetchDescriptor<Snapshot>(predicate: #Predicate { $0.workspace == workspace })
      snapshot = try db.fetch(descriptor).first
      if let snapshot {
        let value = try JSONDecoder().decode(Ledger.self, from: snapshot.data)
        guard value.valid else { throw CocoaError(.fileReadCorruptFile) }
        book = value
        if (value.categoryCatalogVersion ?? 0) < Ledger.starterCategoryVersion {
          if let migrated = value.migratingStarterCategories() {
            // Atomic SwiftData save. A failure retains the original snapshot and
            // in-memory ledger; do not proceed with a partially migrated copy.
            _ = save(migrated)
          } else {
            error = "Could not update default categories. Your existing records are unchanged."
          }
        }
        var paired = book
        if paired.reconcileBKToMomoTransfers() { _ = save(paired) }
      }
      UserDefaults.standard.removeObject(forKey: "sendingLine")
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
      row.workspace = "Personal"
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
    WindowGroup { PrivacyGate().tint(brandAccent) }.modelContainer(for: Snapshot.self)
  }
}

let pine = Color(red: 0.04, green: 0.31, blue: 0.27)
let brandAccent = Color(uiColor: UIColor { traits in
  traits.userInterfaceStyle == .dark ? .systemMint : UIColor(pine)
})

func money(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "en_US"))) + " RWF" }

struct Root: View {
  let canImportSMS: Bool
  @Environment(\.modelContext) private var context
  @Environment(\.scenePhase) private var phase
  @AppStorage("hideBalances") private var defaultHideBalances = false
  @State private var temporaryHideBalances: Bool? = nil
  @StateObject private var store = Store()
  @ObservedObject private var inbox = MoneyInbox.shared
  @State private var tab = 0
  @State private var newID = UUID()
  @State private var filters = Filters()
  @State private var overviewEntry: Entry?
  @State private var historyEntry: Entry?
  @ObservedObject private var businessCapture = BusinessCaptureInbox.shared
  @AppStorage("paytrailWorkspace") private var workspace = "Personal"
  @StateObject private var businessStore = BusinessStore()
  private var financialVisibility: Binding<Bool> {
    Binding(get: { temporaryHideBalances ?? defaultHideBalances },
      set: { temporaryHideBalances = $0 })
  }
  var body: some View {
    Group {
      if store.ready {
        // Reserve menu space inside the keyboard-adjusted safe area.
        GeometryReader { viewport in
          VStack(spacing: 0) {
            PayTrailHeader(workspace: workspace)
            if workspace == "Business" {
              BusinessWorkspace(store: businessStore, tab: $tab, hideBalances: financialVisibility)
                .id(businessStore.resetID)
                .onChange(of: businessStore.resetID) { _, _ in tab = 0 }
                .frame(maxHeight: .infinity)
            } else {
            TabView(selection: $tab) {
              NavigationStack {
                Dashboard(hidden: financialVisibility, filters: $filters, tab: $tab, draft: $overviewEntry)
                  .editorDestination($overviewEntry) { entry in
                    PersonalTransactionDetail(entryID: entry.id, onDeleted: { overviewEntry = nil }).id(entry.id)
                  }
              }.toolbar(.hidden, for: .tabBar).tag(0)
              NavigationStack {
                History(filters: $filters, draft: $historyEntry)
                  .editorDestination($historyEntry) { entry in
                    PersonalTransactionDetail(entryID: entry.id, onDeleted: { historyEntry = nil }).id(entry.id)
                  }
              }.toolbar(.hidden, for: .tabBar).tag(1)
              NavigationStack {
                Editor(initial: Entry(), onCancel: { newID = UUID(); tab = 1 }) { saved in
                  newID = UUID()
                  tab = 1
                  historyEntry = saved
                }.id(newID)
                  .editorDestination($inbox.pending) { entry in
                    if let existing = store.book.enrichedReceipt(entry) {
                      Editor(initial: existing) { _ in
                        inbox.pending = nil
                        historyEntry = nil
                        tab = 1
                      }.id(existing.id)
                    } else if entry.repeatsConfirmation(in: store.book) {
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
                        tab = 1
                      }
                    } else {
                      Editor(initial: entry) { _ in
                        inbox.pending = nil
                        historyEntry = nil
                        tab = 1
                      }.id(entry.id)
                    }
                  }
              }.toolbar(.hidden, for: .tabBar).tag(2)
              NavigationStack { PersonalInsightsPage(historyFilters: $filters, tab: $tab) }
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
            }
            if workspace == "Business" {
              BusinessMenu(tab: $tab, catalogMode: businessStore.book.catalogMode).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            } else {
              BottomMenu(tab: $tab).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            }
          }
          .frame(width: viewport.size.width, height: viewport.size.height)
        }
      } else {
        VStack {
          PayTrailHeader(workspace: workspace)
          Spacer()
          Button("Retry opening ledger") { store.load(context) }
          Spacer()
        }
      }
    }
    .task {
      store.load(context)
      businessStore.load(context)
    }
    .onChange(of: phase) { _, next in
      if next == .background { temporaryHideBalances = nil }
    }
    .onChange(of: defaultHideBalances) { temporaryHideBalances = nil }
    .onChange(of: workspace) {
      temporaryHideBalances = nil
      if workspace == "Personal" { store.load(context) }
      else { businessStore.load(context) }
      tab = businessCapture.pendingReport != nil || businessCapture.pendingPayment != nil ? 1 : 0
      overviewEntry = nil
      historyEntry = nil
      inbox.pending = nil
    }
    .onChange(of: canImportSMS && store.ready && workspace == "Personal", initial: true) {
      if canImportSMS && store.ready && workspace == "Personal" { inbox.refresh(store) }
    }
    .onChange(of: inbox.revision) {
      if canImportSMS && store.ready && workspace == "Personal" { inbox.refresh(store) }
    }
    .onChange(of: inbox.issue, initial: true) {
      if let issue = inbox.issue {
        store.error = issue
        inbox.issue = nil
      }
    }
    .onChange(of: businessCapture.issue, initial: true) {
      if let issue = businessCapture.issue {
        store.error = issue
        businessCapture.issue = nil
      }
    }
    .onChange(of: businessCapture.pendingReport?.id, initial: true) {
      if businessCapture.pendingReport != nil {
        workspace = "Business"
        tab = 1
      }
    }
    .onChange(of: businessCapture.pendingPayment?.id, initial: true) {
      if businessCapture.pendingPayment != nil {
        workspace = "Business"
        tab = 1
      }
    }
    .onChange(of: inbox.pending?.id, initial: true) {
      if inbox.pending != nil { tab = 2 }
    }
    .environmentObject(store)
    .alert(
      "PayTrail",
      isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })
    ) {
      Button("OK") {}
    } message: {
      Text(store.error ?? "")
    }
  }
}

struct PayTrailHeader: View {
  let workspace: String
  var body: some View {
    HStack(spacing: 7) {
      Image("HeaderLogo").renderingMode(.original).resizable()
        .frame(width: 28, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
      Text("PayTrail").font(.headline).accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("brand.title")
      if workspace == "Business" {
      Text("Business")
        .font(.caption2.weight(.semibold)).foregroundStyle(brandAccent)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(brandAccent.opacity(0.12), in: Capsule())
        .accessibilityIdentifier("workspace.indicator")
      }
    }
    .frame(maxWidth: .infinity)
    .frame(maxWidth: .infinity, minHeight: 40)
    .fixedSize(horizontal: false, vertical: true)
    .background(.bar)
    .layoutPriority(1)
  }
}

// Shared timeline selector keeps Personal and Business periods and custom dates identical.
struct PeriodControls: View {
  @Binding var f: Filters
  let accessibilityID: String
  var body: some View {
      Picker("Period", selection: $f.period) {
        ForEach(
          [
            "Today", "Yesterday", "This week", "Last week", "This month", "Last month", "This year",
            "Custom", "All time",
          ], id: \.self
        ) {
          Text($0)
        }
      }.accessibilityIdentifier(accessibilityID)
      if f.period == "Custom" {
        DatePicker("From", selection: $f.start, in: ...f.end, displayedComponents: .date)
        DatePicker("Through", selection: $f.end, in: f.start..., displayedComponents: .date)
      }
  }
}

// Shared visual treatment: the workspace and period label, one temporary eye
// control, and metric rows on the same green surface.
struct FinancialSummaryCard<Content: View>: View {
  let title: String
  let period: String
  @Binding var hidden: Bool
  let subject: String
  let content: Content

  init(title: String, period: String, hidden: Binding<Bool>, subject: String,
       @ViewBuilder content: () -> Content) {
    self.title = title
    self.period = period
    _hidden = hidden
    self.subject = subject
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Text(title).font(.subheadline.weight(.semibold))
          .foregroundStyle(.white.opacity(0.85))
        Spacer()
        FinancialVisibilityButton(hidden: $hidden, subject: subject)
          .foregroundStyle(.white.opacity(0.9))
      }
      if !period.isEmpty {
        Text(period).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
      }
      content
    }.foregroundStyle(.white).padding(.vertical, 8)
  }
}

extension Filters {
  var overviewFilterCount: Int {
    [account, method, status, direction, tag, query].filter { !$0.isEmpty }.count
      + (category == nil ? 0 : 1) + (child == nil ? 0 : 1)
  }
}

struct CompactOverviewControls<FilterContent: View>: View {
  @Binding var period: Filters
  let activeCount: Int
  let accessibilityID: String
  let filters: FilterContent
  @State private var showingOptions = false

  init(period: Binding<Filters>, activeCount: Int, accessibilityID: String,
       @ViewBuilder filters: () -> FilterContent) {
    _period = period
    self.activeCount = activeCount
    self.accessibilityID = accessibilityID
    self.filters = filters()
  }

  var body: some View {
    Button { showingOptions = true } label: {
      HStack(spacing: 10) {
        Image(systemName: "calendar").foregroundStyle(brandAccent)
        Text(period.period).lineLimit(1)
        Spacer(minLength: 4)
        Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1, height: 24)
        Image(systemName: "line.3.horizontal.decrease").foregroundStyle(brandAccent)
        Text(activeCount == 0 ? "Filters" : "Filters (\(activeCount))").lineLimit(1)
        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .font(.subheadline.weight(.medium))
      .foregroundStyle(.primary)
      .padding(.horizontal, 15)
      .frame(maxWidth: .infinity, minHeight: 48)
      .background(Color(uiColor: .secondarySystemGroupedBackground),
        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
      .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(accessibilityID)
    .accessibilityLabel("\(period.period), \(activeCount) active filters. Change period and filters")
    .sheet(isPresented: $showingOptions) {
      NavigationStack {
        Form {
          Section("Period") {
            PeriodControls(f: $period, accessibilityID: accessibilityID + ".period")
          }
          filters
        }
        .navigationTitle("Period and filters")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { showingOptions = false }
          }
        }
      }
      .presentationDetents([.medium, .large])
      .presentationDragIndicator(.visible)
    }
  }
}

struct Controls: View {
  @EnvironmentObject var store: Store
  @Binding var f: Filters
  var showPeriod = true
  var body: some View {
    Section {
      if showPeriod { PeriodControls(f: $f, accessibilityID: "personal.filters.period") }
      if !f.query.isEmpty {
        Button("Clear search “\(f.query)”") { f.query = "" }
      }
      DisclosureGroup(
        "Filters"
          + (f.account + f.method + f.status + f.direction + f.tag + store.book.name(f.category) == ""
            ? "" : " • Active")
      ) {
        Picker("Account", selection: Binding(get: { f.account }, set: { f.selectAccount($0) })) {
          Text("All").tag("")
          ForEach(store.book.accountLabels, id: \.self) { Text($0) }
        }
        Picker("Method", selection: $f.method) {
          Text("All").tag("")
          ForEach(f.availableMethods, id: \.self) { Text(paymentLabel($0)).tag($0) }
        }
        Picker("Status", selection: $f.status) {
          Text("All").tag("")
          ForEach(statuses, id: \.self) { Text($0) }
        }
        Picker("Direction", selection: $f.direction) {
          Text("All").tag("")
          ForEach(directions, id: \.self) { Text($0) }
        }
        Picker("Category", selection: Binding(get: { f.category }, set: {
          f.category = $0
          f.child = nil
        })) {
          Text("All").tag(UUID?.none)
          ForEach(store.book.options()) { Text($0.name).tag(Optional($0.id)) }
        }
        if let c = f.category {
          Picker("Subcategory", selection: $f.child) {
            Text("All").tag(UUID?.none)
            ForEach(store.book.options(c)) { Text($0.name).tag(Optional($0.id)) }
          }
        }
        if !store.book.availableTags.isEmpty || !f.tag.isEmpty {
          Picker("Tag", selection: $f.tag) {
            Text("All").tag("")
            ForEach(store.book.availableTags, id: \.self) { tag in
              Text("#" + tag).tag(tag)
            }
            if !f.tag.isEmpty && !store.book.availableTags.contains(f.tag) {
              Text("#" + f.tag).tag(f.tag)
            }
          }.accessibilityIdentifier("personal.filters.tag")
        }
        Button("Reset filters") { f = Filters() }
      }
    }
  }
}

struct EntryRow: View {
  @AppStorage("maskNumbers") private var mask = true
  @EnvironmentObject var store: Store
  let entry: Entry
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(privateLabel(entry.payee, masked: mask))
        Spacer()
        Text(entry.usdDisplay ?? money(entry.direction == "Expense" ? entry.cost : entry.amount)).monospacedDigit()
      }.font(.headline)
      if let fee = entry.fee {
        Text("Amount " + (entry.convertedDisplay ?? money(entry.amount)) + " · Fee " + money(fee)).font(.caption)
          .foregroundStyle(.secondary)
      }
      Text(
        [store.book.name(entry.category), store.book.name(entry.child), entry.paymentTitle].filter {
          !$0.isEmpty
        }.joined(separator: " · "))
      if let tags = entry.tags, !tags.isEmpty {
        Text(tags.map { "#" + $0 }.joined(separator: "  "))
          .font(.caption.weight(.medium)).foregroundStyle(brandAccent).lineLimit(2)
      }
      HStack {
        Text(entry.date, style: .date)
        Spacer()
        Text(entry.direction + " · " + entry.status).bold()
        Text(entry.importedMessage == true ? "SMS" : "Manual").foregroundStyle(.secondary)
      }.font(.caption)
    }.font(.subheadline).foregroundStyle(.primary).padding(.vertical, 5).contentShape(Rectangle())
  }
}

struct History: View {
  @EnvironmentObject var store: Store
  @Binding var filters: Filters
  @Binding var draft: Entry?
  var body: some View {
    let rows = filters.select(store.book.trackedEntries)
    let days = Dictionary(grouping: rows) {
      Calendar.current.startOfDay(for: $0.date)
    }
    List {
      Controls(f: $filters)
      LabeledContent("Net spending", value: money(rows.map(\.netSpending).reduce(0, +))).bold()
      if days.isEmpty { Text("No matching transactions") }
      ForEach(days.keys.sorted(by: >), id: \.self) { day in
        Section(day.formatted(date: .long, time: .omitted)) {
          ForEach(days[day] ?? []) { e in
            Button {
              draft = e
            } label: {
              EntryRow(entry: e)
            }.buttonStyle(.plain)
              .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if let key = e.child ?? e.category {
                  let pinned = store.book.pinnedCategories.contains(key)
                  Button(pinned ? "Unpin category" : "Pin category") {
                    var next = store.book
                    next.toggleCategoryPin(key)
                    _ = store.save(next)
                  }.tint(pine)
                }
              }
          }
        }
      }
    }.navigationTitle("Transactions").navigationBarTitleDisplayMode(.inline).toolbar { ReportButton(filters: filters) }.searchable(
      text: $filters.query, prompt: "Payee, reference, code or tag")
  }
}

struct Dashboard: View {
  @ObservedObject private var smsInbox = MoneyInbox.shared
  @Binding var hidden: Bool
  @EnvironmentObject var store: Store
  @Binding var filters: Filters
  @Binding var tab: Int
  @Binding var draft: Entry?
  @State private var showingPayment = false
  var body: some View {
    let rows = filters.select(store.book.trackedEntries)
    let returned = rows.map(\.moneyBack).reduce(0, +)
    let spent = rows.map(\.spending).reduce(0, +)
    let pending = rows.filter { $0.status == "Pending" && $0.direction == "Expense" }.map(\.cost)
      .reduce(0, +)
    List {
      Section {
        CompactOverviewControls(period: $filters, activeCount: filters.overviewFilterCount,
          accessibilityID: "personal.overview.controls") {
          Controls(f: $filters, showPeriod: false)
        }
      }.listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
      Section {
        FinancialSummaryCard(title: "Personal finances", period: filters.period,
          hidden: $hidden, subject: "balances") {
          HStack(alignment: .firstTextBaseline) {
            Text("Net spending").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(hidden ? "••••" : money(spent - returned))
              .font(.title2.bold()).minimumScaleFactor(0.7)
              .accessibilityIdentifier("personal.overview.netSpending")
          }
          if returned > 0 {
            HStack {
              Text("Returned").font(.subheadline).foregroundStyle(.white.opacity(0.85))
              Spacer()
              Text(hidden ? "••••" : money(returned)).font(.subheadline.bold())
            }
          }
          HStack {
            Text("Charges included").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(hidden ? "••••" : money(rows.map(\.expenseFees).reduce(0, +))).font(.subheadline.bold())
          }
          Divider().overlay(.white.opacity(0.35))
          HStack {
            Text("Pending").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(hidden ? "••••" : money(pending)).font(.subheadline.bold())
          }
        }.listRowBackground(pine)
      }
      Section {
        PaymentActions { showingPayment = true }
          .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
      }
      Section {
        if !smsInbox.waiting.isEmpty {
          NavigationLink("Review SMS receipts (\(smsInbox.waiting.count))") { SMSImports() }
        }
        AccountBalances(book: store.book, hidden: hidden)
      } header: {
        Text("Last reported balances")
      } footer: {
        Text(
          "Copy a MoMo, BK or Equity SMS to enable Paste message. Copy again to retry. Balances come from saved receipts and may be out of date."
        )
      }
      if store.book.entries.isEmpty {
        Button("Add first transaction") { tab = 2 }
      } else if rows.isEmpty {
        Text("No records in this selection")
      }
      Section {
        Button {
          tab = 3
        } label: {
          HStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis").font(.title3.weight(.semibold))
              .foregroundStyle(brandAccent).frame(width: 42, height: 42)
              .background(brandAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
              Text("Explore insights").font(.headline).foregroundStyle(.primary)
              Text("See your spending, income and trends").font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
          }.contentShape(Rectangle()).padding(.vertical, 3)
        }.buttonStyle(.plain).accessibilityIdentifier("overview.openInsights")
      }
      Section("Recent · \(rows.count) records") {
        ForEach(rows.prefix(10)) { e in
          Button {
            draft = e
          } label: {
            EntryRow(entry: e)
          }.buttonStyle(.plain)
        }
        if rows.count > 10 {
          Button("View all transactions (\(rows.count))") { tab = 1 }.tint(brandAccent)
        }
      }
      Text(
        "Net spending subtracts successful refunds and reversals. Pending payments are separate."
      ).font(.footnote).foregroundStyle(.secondary)
    }
      .navigationTitle("Overview")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { ReportButton(filters: filters) }
      }
      .navigationDestination(isPresented: $showingPayment) {
        QuickPayment(hideBalances: $hidden)
      }
  }
}

struct Breakdown: View {
  @EnvironmentObject var store: Store
  let rows: [Entry]
  let total: Int
  @Binding var expanded: Bool
  let open: (Grouping) -> Void
  func line(_ g: Grouping, value: Int) -> some View {
    return Button {
      open(g)
    } label: {
      VStack(alignment: .leading) {
        HStack {
          Text(g.name)
          Spacer()
          Text(money(value)).bold()
        }
        ProgressView(value: Double(value) / Double(total)).tint(brandAccent)
        Text(
          (Double(value) / Double(total)).formatted(.percent.precision(.fractionLength(1)))
            + " of spending"
        ).font(.caption)
      }.padding(.leading, g.parent == nil ? 0 : 20)
    }.buttonStyle(.plain)
  }
  var body: some View {
    let ranking = SpendingBreakdown(book: store.book, rows: rows)
    let categories = ranking.categories
    Section(expanded ? "Gross spending" : "Top spending categories") {
      ForEach(expanded ? categories : Array(categories.prefix(5))) { group in
        line(group, value: ranking.amount(group))
        if expanded {
          ForEach(ranking.children[group.id] ?? []) { child in
            line(child, value: ranking.amount(child))
          }
        }
      }
      if categories.count > 5 || !ranking.children.isEmpty {
        Button(expanded ? "Show less" : "View all categories") {
          expanded.toggle()
        }.tint(brandAccent)
      }
    }
  }
}

struct AccountBalances: View {
  let book: Ledger
  let hidden: Bool
  var body: some View {
    let labels = book.balanceLabels
    if let total = book.reportedTotal {
      LabeledContent("Reported total") {
        Text(hidden ? "••••" : total.formatted(.number.precision(.fractionLength(0...2))) + " RWF")
          .font(.title3.bold()).monospacedDigit().foregroundStyle(Color.primary)
      }.font(.headline.bold())
    }
    ForEach(labels, id: \.self) { label in
      let values = book.snapshots(label)
      let conflict = BalanceSource(rawValue: label).map { book.needsSelection($0) } ?? false
      VStack(alignment: .leading, spacing: 5) {
        LabeledContent(label) {
          if values.count == 1, let snapshot = values.first {
            Text(hidden ? "••••" : snapshot.display).bold().monospacedDigit()
          } else {
            Text(
              conflict ? "Choose in Settings" : (values.isEmpty ? "No balance yet" : "Check times"))
          }
        }
        if let source = BalanceSource(rawValue: label), let estimate = book.estimate(source),
           estimate != values.first?.exact, !hidden {
          Text("Estimated from later records · " + estimate.formatted() + " RWF")
            .font(.caption).foregroundStyle(brandAccent)
        }
        if let value = values.first {
          if values.count > 1 {
            Text("Open the receipts in Transactions and add the missing times.").font(.caption)
          } else if value.dayOnly == true {
            Text(value.date, style: .date).font(.caption)
          } else {
            Text(value.date, format: .dateTime.day().month().year().hour().minute().second()).font(
              .caption)
          }
        }
      }
    }
  }
}
