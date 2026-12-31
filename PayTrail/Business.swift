import Charts
import SwiftData
import SwiftUI
import UIKit

struct BusinessCreditBadge: View {
  @Environment(\.colorScheme) private var scheme
  private var tint: Color { scheme == .dark ? .mint : pine }
  var body: some View {
    Text("Credit")
      .font(.caption2.weight(.semibold))
      .foregroundStyle(tint)
      .padding(.horizontal, 8).padding(.vertical, 3)
      .background(tint.opacity(0.12), in: Capsule())
  }
}

@MainActor final class BusinessStore: ObservableObject {
  @Published var book = BusinessBook()
  @Published var error: String?
  @Published var resetID = UUID()
  private var context: ModelContext?
  private var snapshot: Snapshot?

  func load(_ context: ModelContext) {
    self.context = context
    do {
      let descriptor = FetchDescriptor<Snapshot>(predicate: #Predicate { $0.workspace == "Business" })
      snapshot = try context.fetch(descriptor).first
      if let snapshot {
        let decoded = try JSONDecoder().decode(BusinessBook.self, from: snapshot.data)
        book = decoded
      }
    } catch { self.error = "Could not open the saved Business workspace." }
  }

  // Only the Business snapshot and transient Business capture queue are replaced.
  @discardableResult func replaceData(_ value: BusinessBook) -> Bool {
    guard value.validBackup else { error = "Invalid Business records. Nothing was replaced."; return false }
    guard save(value) else { return false }
    BusinessCaptureInbox.shared.resetQueue()
    resetID = UUID()
    return true
  }

  @discardableResult func clearData() -> Bool {
    var empty = BusinessBook()
    empty.ready = true
    empty.shopName = "My shop"
    empty.sellsProducts = false; empty.sellsServices = false
    return replaceData(empty)
  }

  @discardableResult func save(_ value: BusinessBook) -> Bool {
    guard let context else { error = "Business storage is not ready."; return false }
    do {
      let data = try JSONEncoder().encode(value)
      let row = snapshot ?? Snapshot(data: data, workspace: "Business")
      row.workspace = "Business"
      row.data = data
      if snapshot == nil { context.insert(row) }
      try context.save()
      snapshot = row
      book = value
      return true
    } catch {
      context.rollback()
      self.error = "Could not save Business data. Your last saved records are still available."
      return false
    }
  }
}

struct BusinessWorkspace: View {
  @ObservedObject var store: BusinessStore
  @Binding var tab: Int
  @Binding var hideBalances: Bool
  @AppStorage("paytrailWorkspace") private var workspace = "Personal"
  @State private var path = [BusinessRoute]()
  @State private var lastTab = 0
  @State private var pendingNavigation: Int?
  @State private var confirmNavigation = false
  @State private var pendingFormNavigation: BusinessRoute?
  @State private var productQuery = ""
  @State private var serviceQuery = ""
  @State private var catalogFilter: BusinessCatalogFilter = .products
  @State private var catalogPage = 0
  @State private var timeline = Filters()
  @State private var salesFilters = BusinessSalesFilters()
  @State private var expenseFilters = BusinessExpenseFilters()
  @State private var transactionScope: BusinessTransactionScope = .all
  @AppStorage("maskNumbers") private var maskNumbers = true
  @State private var selectedPayment: Entry?
  @ObservedObject private var capture = BusinessCaptureInbox.shared

  var body: some View {
    if !store.book.ready {
      ContentUnavailableView {
        Label("Set up your shop", systemImage: "storefront")
      } description: {
        Text("Create a separate local workspace for sales, expenses and stock.")
      } actions: {
        Button("Set up Business") {
          var next = store.book
          next.ready = true
          next.shopName = "My shop"
          next.sellsProducts = false; next.sellsServices = false
          if store.save(next) { tab = 4 }
        }.buttonStyle(.borderedProminent).tint(pine)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(uiColor: .systemGroupedBackground))
    } else {
      NavigationStack(path: $path) {
        Group {
          if tab == 0 { overview }
          else if tab == 1 { transactionList }
          else if tab == 3 { stockList }
          else { businessSettings }
        }
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(tab == 0 ? "Overview" : tab == 1 ? "Transactions" : tab == 3 ? "Catalog" : "Settings")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: BusinessRoute.self) { route in
          destination(route)
        }
        .toolbar {
          if path.isEmpty && (tab == 0 || tab == 1) {
            ToolbarItem(placement: .topBarTrailing) {
              BusinessReportButton(store: store, timeline: timeline,
                filters: salesFilters,
                expenseFilters: tab == 1 ? effectiveExpenseFilters : expenseFilters,
                scope: tab == 1 ? transactionScope : .all,
                includePeriodSummary: tab == 0 || (transactionScope == .all &&
                  !salesFilters.hasAdvancedFilters && salesFilters.query.isEmpty && !expenseFilters.hasAdvancedFilters))
            }
          }
        }
        .sheet(item: $capture.pendingReport) { report in
          SaleReportReview(store: store, report: report)
        }
        .sheet(item: $capture.pendingPayment) { receipt in
          SalePaymentReview(store: store, receipt: receipt)
        }
        .sheet(item: $selectedPayment) { receipt in
          SalePaymentReview(store: store, receipt: receipt)
        }
        .onChange(of: capture.pendingReport?.id) { _, id in
          if id != nil { transactionScope = .sales }
        }
        .onChange(of: capture.pendingPayment?.id) { _, id in
          if id != nil { transactionScope = .sales }
        }
        .onChange(of: tab) { _, selected in
          if selected == lastTab { return }
          if editingForm {
            if selected == 2 && path.last == .form(.sale) { tab = lastTab; return }
            pendingNavigation = selected
            pendingFormNavigation = nil
            tab = lastTab
            confirmNavigation = true
          } else if selected == 2 {
            tab = lastTab
            path.append(.form(.sale))
          } else {
            lastTab = selected
            path.removeAll()
          }
        }
        .alert("Business", isPresented: Binding(
          get: { store.error != nil || capture.issue != nil },
          set: { if !$0 { store.error = nil; capture.issue = nil } })) {
          Button("OK") { store.error = nil; capture.issue = nil }
        } message: { Text(store.error ?? capture.issue ?? "") }
      }
      .confirmationDialog("Leave this form?", isPresented: $confirmNavigation, titleVisibility: .visible) {
        Button("Discard and continue", role: .destructive) {
          let destination = pendingNavigation
          let form = pendingFormNavigation
          pendingNavigation = nil
          pendingFormNavigation = nil
          closeForm()
          if let form { path.append(form) }
          else if let destination {
            if destination == 2 { path.append(.form(.sale)) }
            else { tab = destination }
          }
        }
        Button("Keep editing", role: .cancel) { pendingNavigation = nil; pendingFormNavigation = nil }
      } message: {
        Text("Unsaved changes will be discarded.")
      }
      .onAppear {
        if tab == 2 { tab = lastTab; path.append(.form(.sale)) }
        else { lastTab = tab }
      }
      .scrollDismissesKeyboard(.interactively)
    }
  }

  @ViewBuilder private func destination(_ route: BusinessRoute) -> some View {
    switch route {
    case .sale(let id):
      BusinessSaleDetail(store: store, saleID: id, openEdit: { path.append(.editSale(id)) })
    case .expense(let id):
      BusinessExpenseDetail(store: store, expenseID: id) { path.append(.expenseForm(id)) }
    case .expenseForm(let id):
      if id == nil || store.book.expenses?.contains(where: { $0.id == id }) == true {
        BusinessExpenseForm(store: store, expenseID: id, close: closeForm, cancel: cancelForm) { dirty in
          switchCreation(to: .form(.sale), dirty: dirty)
        }
      } else {
        ContentUnavailableView("Expense not found", systemImage: "doc.text")
      }
    case .product(let id):
      BusinessProductDetail(store: store, productID: id) { path.append(.form($0)) }
    case .form(let form):
      formScreen(form)
    case .editSale(let id):
      BusinessSaleEdit(store: store, saleID: id, close: closeForm, cancel: cancelForm)
    case .insights:
      BusinessInsightsPage(store: store, period: $timeline) { period, filter in
        timeline = period
        salesFilters = filter
        transactionScope = .sales
        path.removeAll()
        tab = 1
      }
    case .team:
      BusinessTeamSettings(store: store) { path.append(.teamMember($0)) }
    case .teamMember(let memberID):
      if let memberID, let member = store.book.teamMembers.first(where: { $0.id == memberID }) {
        TeamMemberForm(store: store, member: member, close: closeForm, cancel: cancelForm)
      } else if memberID == nil {
        TeamMemberForm(store: store, member: ShopTeamMember(), close: closeForm, cancel: cancelForm)
      } else {
        ContentUnavailableView("Team member not found", systemImage: "person.crop.circle")
      }
    }
  }

  @ViewBuilder private func formScreen(_ form: BusinessModal) -> some View {
    switch form {
    case .sale:
      SaleForm(store: store, close: closeForm, cancel: cancelForm) { dirty in
        switchCreation(to: .expenseForm(nil), dirty: dirty)
      }
    case .newProduct(let name, let service):
      ProductForm(store: store, name: name, service: service, close: closeForm,
        cancel: cancelForm) { id in
        if service { serviceQuery = "" } else { productQuery = "" }
        catalogFilter = service ? .services : .products
        path.append(.product(id))
      }
    case .editProduct(let id):
      ProductForm(store: store, productID: id, close: closeForm, cancel: cancelForm)
    case .stock(let id, let mode):
      BusinessStockForm(store: store, productID: id, initialMode: mode,
        close: closeForm, cancel: cancelForm)
    case .bulk:
      BusinessStockForm(store: store, close: closeForm, cancel: cancelForm)
    }
  }

  private var editingForm: Bool {
    guard let route = path.last else { return false }
    switch route {
    case .form, .editSale, .teamMember, .expenseForm: return true
    default: return false
    }
  }

  private func closeForm() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    if editingForm { path.removeLast() }
  }

  private func cancelForm() {
    pendingNavigation = nil
    pendingFormNavigation = nil
    confirmNavigation = true
  }

  private func switchCreation(to route: BusinessRoute, dirty: Bool) {
    if dirty {
      pendingNavigation = nil
      pendingFormNavigation = route
      confirmNavigation = true
    } else {
      closeForm()
      path.append(route)
    }
  }

  private var overview: some View {
    let now = Date()
    let book = overviewBook
    let rows = book.sales(in: timeline, now: now)
    let expenses = book.expenses(in: timeline, now: now)
    let recent = (rows.map(BusinessRecentRecord.sale) + expenses.map(BusinessRecentRecord.expense))
      .sorted { $0.date > $1.date }
    let outstanding = book.creditDue(in: timeline, now: now)
    let low = store.book.productsEnabled ? store.book.lowStock.filter { $0.stockNeedsCount != true } : []
    return List {
      Section {
        CompactOverviewControls(period: $timeline, activeCount: overviewFilterCount,
          accessibilityID: "business.overview.controls") {
          BusinessSalesControls(book: store.book, period: $timeline, filters: $salesFilters,
            showPeriod: false)
          BusinessExpenseFilterControls(filters: $expenseFilters)
        }
      }.listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
      Section { financialCard(book: book, now: now) }.listRowBackground(pine)
      Section {
        HStack(spacing: 10) {
          Button { path.append(.form(.sale)) } label: {
            Label("New sale", systemImage: "plus.circle.fill")
              .font(.subheadline.bold())
              .foregroundStyle(.white)
              .frame(maxWidth: .infinity, minHeight: 52)
              .background(pine, in: RoundedRectangle(cornerRadius: 15))
          }.buttonStyle(.plain).accessibilityIdentifier("business.overview.newSale")
          SMSPaste(title: "Capture report", outlined: true) { capture.receive($0) }
        }
      }.listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .listRowSeparator(.hidden)
      Section { BusinessSalesTrend(trend: BusinessInsightsData.trend(book: book, period: timeline, now: now), timeline: timeline) }
      Section {
        Button { path.append(.insights) } label: {
          HStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis").font(.title3.weight(.semibold))
              .foregroundStyle(brandAccent).frame(width: 42, height: 42)
              .background(brandAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
              Text("Explore insights").font(.headline).foregroundStyle(.primary)
              Text("See sales, expenses and performance").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          }.contentShape(Rectangle()).padding(.vertical, 3)
        }.buttonStyle(.plain).accessibilityIdentifier("business.overview.openInsights")
      }
      if outstanding > 0 {
        Section("Customer credit") {
          HStack {
            Text("Outstanding from period sales")
            Spacer()
            Text(money(outstanding)).bold()
          }
          NavigationLink("View customers and repayments") { BusinessCreditList(store: store) }
        }
      }
      if store.book.productsEnabled && !store.book.stockToCount.isEmpty {
        Section {
          ForEach(store.book.stockToCount) { product in
            Button { path.append(.product(product.id)) } label: {
              Label(product.name + " needs a stock count", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.primary)
            }
          }
        } header: { Text("Stock counts needed") } footer: {
          Text("These sales were saved. Count what is on hand now to confirm stock.")
        }
      }
      if !low.isEmpty {
        Section("Low stock") {
          ForEach(low) { product in
            NavigationLink(value: BusinessRoute.product(product.id)) { BusinessProductRow(product: product) }
          }
        }
      }
      Section("Recent transactions · \(recent.count) records") {
        if recent.isEmpty {
          Text("No transactions in this period.").foregroundStyle(.secondary)
        }
        ForEach(recent.prefix(10)) { record in
          switch record {
          case .sale(let sale):
            NavigationLink(value: BusinessRoute.sale(sale.id)) { saleRow(sale) }
          case .expense(let expense):
            NavigationLink(value: BusinessRoute.expense(expense.id)) { BusinessExpenseRow(expense: expense) }
          }
        }
        if recent.count > 10 {
          Button("View all transactions (\(recent.count))") {
            salesFilters = BusinessSalesFilters(lifecycle: "Active")
            expenseFilters = BusinessExpenseFilters(status: "Active")
            transactionScope = .all
            tab = 1
          }.tint(brandAccent)
        }
      }
    }
  }

  private var overviewFilterCount: Int {
    [salesFilters.lifecycle, salesFilters.customer, salesFilters.item, salesFilters.staff,
      salesFilters.method, salesFilters.credit, salesFilters.query,
      expenseFilters.status, expenseFilters.query].filter { !$0.isEmpty }.count
      + (expenseFilters.category == nil ? 0 : 1)
  }

  private var overviewBook: BusinessBook {
    var book = store.book
    book.sales = salesFilters.select(book.sales)
    book.expenses = expenseFilters.select(book.expenses ?? [])
    return book
  }

  private func financialCard(book: BusinessBook, now: Date) -> some View {
    FinancialSummaryCard(title: book.shopName, period: "",
      hidden: $hideBalances, subject: "period amounts") {
      HStack(alignment: .firstTextBaseline) {
        Text(timeline.period == "Today" ? "Sales today" : "Sales · " + timeline.period)
          .font(.subheadline).foregroundStyle(.white.opacity(0.85))
        Spacer()
        Text(hideBalances ? "••••" : money(book.salesTotal(in: timeline, now: now)))
          .font(.title2.bold()).minimumScaleFactor(0.7)
          .accessibilityIdentifier("business.overview.salesToday")
      }
    }
  }

  private var effectiveExpenseFilters: BusinessExpenseFilters {
    var filters = expenseFilters
    filters.query = salesFilters.query
    return filters
  }

  private var transactionList: some View {
    let rows = salesFilters.select(store.book.saleHistory(in: timeline))
    let expenses = effectiveExpenseFilters.select(store.book.expenseHistory(in: timeline))
    return List {
      Section {
        Picker("Transactions", selection: $transactionScope) {
          ForEach(BusinessTransactionScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).accessibilityIdentifier("business.transactions.scope")
        PeriodControls(f: $timeline, accessibilityID: "business.filters.period")
      }
      if transactionScope.showsSales {
        salesCaptureSections
        BusinessSalesControls(book: store.book, period: $timeline, filters: $salesFilters, showPeriod: false)
      }
      if transactionScope.showsExpenses {
        BusinessExpenseFilterControls(filters: $expenseFilters)
      }
      if transactionScope.showsSales { salesHistorySections(rows) }
      if transactionScope.showsExpenses { expenseHistorySections(expenses) }
    }
    .searchable(text: $salesFilters.query, prompt: "Customer, payee, item, staff or reference")
  }

  @ViewBuilder private var salesCaptureSections: some View {
    Section("Capture from a message") {
      SMSPaste(title: "Paste message", compact: true) { capture.receive($0) }
      Text("Copy a staff sale report or incoming MTN MoMo receipt to review it here.")
        .font(.footnote).foregroundStyle(.secondary)
    }
    if let receipts = store.book.unassignedPayments, !receipts.isEmpty {
      Section("Unassigned MTN receipts") {
        ForEach(receipts) { receipt in
          Button { selectedPayment = receipt } label: {
            HStack {
              VStack(alignment: .leading) {
                Text(receipt.payee.isEmpty ? "MTN payment" : privateLabel(receipt.payee, masked: maskNumbers))
                  .foregroundStyle(.primary)
                Text(receipt.date.formatted(date: .abbreviated, time: .shortened))
                  .font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Text(money(receipt.amount)).bold()
            }
          }
        }
      }
    }
    Section {
      NavigationLink("Customer credit register") { BusinessCreditList(store: store) }
    }
  }

  @ViewBuilder private func salesHistorySections(_ rows: [ShopSale]) -> some View {
    let active = rows.filter { !$0.isCancelled }
    let days = Dictionary(grouping: rows) { Calendar.current.startOfDay(for: $0.date) }
    Section("Sales") {
      LabeledContent("Sales total", value: money(BusinessSalesFilters.sum(active.map(\.total)))).bold()
      if days.isEmpty { Text("No matching sales.").foregroundStyle(.secondary) }
    }
    ForEach(days.keys.sorted(by: >), id: \.self) { day in
      Section("Sales · " + day.formatted(date: .long, time: .omitted)) {
        ForEach(days[day] ?? []) { sale in
          NavigationLink(value: BusinessRoute.sale(sale.id)) { saleRow(sale) }
        }
      }
    }
  }

  @ViewBuilder private func expenseHistorySections(_ records: [ShopExpense]) -> some View {
    let active = records.filter { !$0.isVoided }
    let days = Dictionary(grouping: records) { Calendar.current.startOfDay(for: $0.date) }
    Section("Expenses") {
      LabeledContent("Total cash expenses", value: money(BusinessSalesFilters.sum(active.map(\.amount)))).bold()
      if days.isEmpty { Text("No matching expenses.").foregroundStyle(.secondary) }
    }
    ForEach(days.keys.sorted(by: >), id: \.self) { day in
      Section("Expenses · " + day.formatted(date: .long, time: .omitted)) {
        ForEach(days[day] ?? []) { expense in
          NavigationLink(value: BusinessRoute.expense(expense.id)) { BusinessExpenseRow(expense: expense) }
        }
      }
    }
  }

  private func paymentLine(_ sale: ShopSale) -> String {
    if sale.isCancelled { return "" }
    let left = sale.balanceDue
    let confirmed = sale.paymentReceipts?.contains(where: { $0.method == "MTN MoMo" ||
      $0.transactionID != nil }) == true
    var parts = [String]()
    if sale.payment == "Credit" || left > 0 {
      parts.append("Paid \(money(sale.paid)) · Due \(money(left))")
    }
    if confirmed { parts.append("MTN SMS matched") }
    return parts.joined(separator: " · ")
  }

  private func saleRow(_ sale: ShopSale) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(privateLabel(sale.customer, masked: maskNumbers)).font(.headline)
        Spacer()
        Text(money(sale.total)).monospacedDigit().fontWeight(.semibold)
          .foregroundStyle(sale.isCancelled ? Color.secondary : Color.primary)
      }
      HStack(spacing: 6) {
        if sale.isCancelled {
          Text("Cancelled").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        } else if sale.payment == "Credit" {
          BusinessCreditBadge()
        } else {
          Text(sale.payment).font(.subheadline).foregroundStyle(.secondary)
        }
        Text("· " + (sale.seller.isEmpty ? "Shop" : sale.seller))
          .font(.subheadline).foregroundStyle(.secondary)
      }
      let payment = paymentLine(sale)
      if !payment.isEmpty {
        Text(payment).font(.caption).foregroundStyle(.secondary)
      }
      if !sale.isCancelled && sale.items?.contains(where: { $0.stockPending == true }) == true {
        Text("Stock needs update").font(.caption).foregroundStyle(.orange)
      }
      Text(sale.date.formatted(date: .abbreviated, time: .shortened))
        .font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 3)
  }

  private var effectiveCatalogFilter: BusinessCatalogFilter {
    store.book.catalogMode == .services ? .services :
      store.book.catalogMode == .products ? .products : catalogFilter
  }
  private var catalogPrefersService: Bool { effectiveCatalogFilter == .services }
  private var catalogQuery: Binding<String> { catalogPrefersService ? $serviceQuery : $productQuery }
  private var catalogItems: [ShopProduct] {
    store.book.enabledCatalogItems.filter { effectiveCatalogFilter.includes($0) }
  }
  private var stockMatches: [ShopProduct] {
    let query = catalogQuery.wrappedValue.clean
    return catalogItems.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
  private var nameConflict: Bool {
    let name = catalogQuery.wrappedValue.clean
    return !name.isEmpty && store.book.products.contains {
      $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        && (!effectiveCatalogFilter.includes($0) || $0.isArchived)
    }
  }
  private var catalogItemType: String { catalogPrefersService ? "service" : "product" }
  private var catalogSearchPrompt: String { "Search or add " + catalogItemType }
  private var stockList: some View {
    List {
      if store.book.catalogMode == .empty {
        Section {
          ContentUnavailableView("Choose what you sell", systemImage: "square.grid.2x2",
            description: Text("Enable products or services in Business Settings to start your catalog."))
          Button("Open Business Settings") { tab = 4 }
        }
      } else {
        if store.book.catalogMode == .mixed {
          Section {
            Picker("Catalog type", selection: $catalogFilter) {
              ForEach(BusinessCatalogFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("business.catalog.filter")
          }
        }
        Section { catalogSummary }.listRowBackground(pine)
        if !catalogPrefersService && !store.book.inventoryProducts.isEmpty {
          Section { bulkReceiveAction }
        }
        Section(effectiveCatalogFilter.rawValue) {
          BusinessProductSearch(query: catalogQuery,
            canAdd: !catalogQuery.wrappedValue.clean.isEmpty && stockMatches.isEmpty && !nameConflict,
            prompt: catalogSearchPrompt, addType: catalogItemType) {
            path.append(.form(.newProduct(catalogQuery.wrappedValue.clean, catalogPrefersService)))
          }
          if stockMatches.isEmpty {
            if catalogQuery.wrappedValue.clean.isEmpty {
              Text("Type a \(catalogItemType) name, then tap + to create it.")
                .font(.subheadline).foregroundStyle(.secondary)
            } else if nameConflict {
              Text("That name already belongs to an existing or archived item.")
                .font(.subheadline).foregroundStyle(.secondary)
            } else {
              Text("No matching \(catalogItemType). Tap + to add it.")
                .font(.subheadline).foregroundStyle(.secondary)
            }
          }
          if !stockMatches.isEmpty { catalogGrid }
        }
      }
      if store.book.products.contains(where: { $0.isArchived }) {
        Section("Archived items") {
          ForEach(store.book.products.filter(\.isArchived).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { product in
            NavigationLink(value: BusinessRoute.product(product.id)) {
              LabeledContent(product.name, value: product.typeLabel)
                .foregroundStyle(.secondary)
            }
          }
        }
      }
    }
    .onChange(of: store.book.catalogMode) { _, mode in
      if mode == .services { catalogFilter = .services }
      if mode == .products { catalogFilter = .products }
    }
    .onChange(of: catalogQuery.wrappedValue) { _, _ in catalogPage = 0 }
  }

  private var catalogGrid: some View {
    let pages = max(1, Int(ceil(Double(stockMatches.count) / 9.0)))
    return VStack(spacing: 8) {
      TabView(selection: $catalogPage) {
        ForEach(0..<pages, id: \.self) { page in
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Array(stockMatches.dropFirst(page * 9).prefix(9))) { product in
              NavigationLink(value: BusinessRoute.product(product.id)) {
                BusinessProductCard(product: product)
              }.buttonStyle(.plain).accessibilityIdentifier("business.stock.product.\(product.name)")
            }
          }.padding(.vertical, 4).tag(page)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: pages > 1 ? .always : .never))
      .frame(height: 3 * 112 + 2 * 8 + 8)
      if pages > 1 { Text("\(catalogPage + 1) / \(pages)").font(.caption).foregroundStyle(.secondary) }
    }.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
  }

  private var catalogSummary: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 3) {
          Text(effectiveCatalogFilter.rawValue).font(.headline)
          Text("\(catalogItems.count) " + (catalogPrefersService ?
            (catalogItems.count == 1 ? "service" : "services") :
            (catalogItems.count == 1 ? "product" : "products")))
            .font(.title2.bold()).minimumScaleFactor(0.7)
        }
        Spacer()
        Image(systemName: catalogPrefersService ? "sparkles" : "shippingbox.fill").font(.largeTitle).opacity(0.8)
      }
      if !catalogPrefersService {
        HStack(spacing: 10) {
          BusinessLowStockLabel(text: "\(store.book.lowStock.count) low")
          if !store.book.stockToCount.isEmpty {
            Label("\(store.book.stockToCount.count) to count", systemImage: "arrow.triangle.2.circlepath")
          }
        }.font(.caption.weight(.semibold)).opacity(0.92)
      }
    }.foregroundStyle(.white).padding(.vertical, 8)
  }

  private var bulkReceiveAction: some View {
    Button { path.append(.form(.bulk)) } label: {
      HStack(spacing: 12) {
        Image(systemName: "square.stack.3d.up.fill").font(.title3)
          .foregroundStyle(pine).frame(width: 42, height: 42)
          .background(pine.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        VStack(alignment: .leading, spacing: 3) {
          Text("Bulk stock receive").font(.headline).foregroundStyle(.primary)
          Text("Receive multiple products at once").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      }.contentShape(Rectangle()).padding(.vertical, 3)
    }.buttonStyle(.plain).accessibilityIdentifier("business.stock.bulk")
  }

  private func catalogActivation(service: Bool) -> Binding<Bool> {
    Binding(get: { service ? store.book.servicesEnabled : store.book.productsEnabled }, set: { enabled in
      var next = store.book
      next.setCatalogEnabled(enabled, service: service)
      store.save(next)
    })
  }

  private var businessSettings: some View {
    Form {
      Section("Workspace") {
        Picker("Using PayTrail for", selection: $workspace) {
          Text("Personal").tag("Personal")
          Text("Business").tag("Business")
        }.accessibilityIdentifier("workspace.switch")
      }
      PrivacySettings()
      Section("Shop profile") {
        LabeledContent("Shop name") { TextField("Shop name", text: Binding(get: { store.book.shopName }, set: { value in
          var next = store.book
          next.shopName = value
          store.save(next)
        })).multilineTextAlignment(.trailing) }
        NavigationLink(value: BusinessRoute.team) {
          LabeledContent("Team", value: "\(store.book.teamMembers.count) "
            + (store.book.teamMembers.count == 1 ? "member" : "members"))
        }
      }
      Section {
        Toggle("Sell products", isOn: catalogActivation(service: false))
          .accessibilityIdentifier("business.catalog.productsEnabled")
        Toggle("Sell services", isOn: catalogActivation(service: true))
          .accessibilityIdentifier("business.catalog.servicesEnabled")
      } header: { Text("Catalog") } footer: {
        Text("Activate the types you sell. Disabling one hides its workflow but keeps all items, sales and history.")
      }
      Section("Message capture") {
        NavigationLink("Staff report format") { StaffReportFormat() }
      }
      BusinessBackupControls(store: store)
    }
  }
}

struct BusinessTeamSettings: View {
  @ObservedObject var store: BusinessStore
  let open: (UUID?) -> Void

  var body: some View {
    List {
      Section {
        ForEach(store.book.teamMembers) { member in
          Button { open(member.id) } label: {
            HStack {
              VStack(alignment: .leading, spacing: 3) {
                Text(member.name).foregroundStyle(.primary)
                Text(member.role).font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              if member.id == store.book.defaultTeamMemberID {
                Label("Default", systemImage: "checkmark.circle.fill")
                  .font(.caption).foregroundStyle(pine)
              }
              Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
          }.buttonStyle(.plain)
        }
        .onDelete(perform: remove)
        Button { open(nil) } label: {
          Label("Add team member", systemImage: "plus.circle.fill")
        }
      } footer: {
        Text("Choose the default person for sales entered on this iPhone. Team names help attribute sales; they do not verify who sent a message.")
      }
    }
    .navigationTitle("Team")
  }

  private func remove(_ offsets: IndexSet) {
    var next = store.book
    var members = next.teamMembers
    guard members.count > offsets.count else { return }
    members.remove(atOffsets: offsets)
    next.team = members
    if !members.contains(where: { $0.id == next.defaultSellerID }) {
      next.defaultSellerID = members[0].id
    }
    store.save(next)
  }
}

private struct TeamMemberForm: View {
  @ObservedObject var store: BusinessStore
  let member: ShopTeamMember
  let close: () -> Void
  let cancel: () -> Void
  @State private var name: String
  @State private var role: String
  @State private var makeDefault: Bool

  init(store: BusinessStore, member: ShopTeamMember, close: @escaping () -> Void, cancel: @escaping () -> Void) {
    self.store = store
    self.member = member
    self.close = close
    self.cancel = cancel
    _name = State(initialValue: member.name)
    _role = State(initialValue: member.role)
    _makeDefault = State(initialValue: member.id == store.book.defaultTeamMemberID)
  }

  private var isExisting: Bool { store.book.teamMembers.contains { $0.id == member.id } }
  private var valid: Bool {
    let cleanName = name.clean
    return !cleanName.isEmpty && !store.book.teamMembers.contains {
      $0.id != member.id && $0.name.localizedCaseInsensitiveCompare(cleanName) == .orderedSame
    }
  }

  var body: some View {
    Form {
        Section("Person") {
          TextField("Name", text: $name).textInputAutocapitalization(.words)
          Picker("Role", selection: $role) {
            ForEach(["Owner", "Staff", "Family"], id: \.self) { Text($0) }
          }
        }
        Section {
          Toggle("Default for new sales", isOn: $makeDefault)
            .disabled(isExisting && member.id == store.book.defaultTeamMemberID)
        } footer: {
          Text("Past sales keep the name recorded when they were saved.")
        }
      }
      .navigationTitle(isExisting ? "Edit member" : "Add member")
      .navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden(true)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: cancel) }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Save", enabled: valid, action: save)
      }
  }

  private func save() {
    guard valid else { return }
    var next = store.book
    var members = next.teamMembers
    var edited = member
    edited.name = name.clean
    edited.role = role
    if let index = members.firstIndex(where: { $0.id == member.id }) {
      members[index] = edited
    } else {
      members.append(edited)
    }
    next.team = members
    if makeDefault { next.defaultSellerID = edited.id }
    if store.save(next) { close() }
  }
}

struct BusinessSalesTrend: View {
  let trend: BusinessTrend
  let timeline: Filters
  @State private var selection: Date?
  @Environment(\.colorScheme) private var scheme
  private var accent: Color { scheme == .dark ? .mint : pine }
  private var collectedColor: Color { scheme == .dark ? Color(red: 0.67, green: 0.78, blue: 0.76) : Color(red: 0.34, green: 0.48, blue: 0.46) }

  func pointLabel(_ date: Date) -> String {
    switch trend.bucket {
    case .hour: return date.formatted(.dateTime.hour().minute())
    case .month: return date.formatted(.dateTime.month(.abbreviated).year())
    case .year: return date.formatted(.dateTime.year())
    default: return date.formatted(.dateTime.day().month(.abbreviated))
    }
  }

  var body: some View {
    let values = trend.points
    let hasAmounts = values.contains { $0.sales > 0 || $0.collected > 0 }
    let selected = selection.flatMap { date in
      values.min { abs($0.id.timeIntervalSince(date)) < abs($1.id.timeIntervalSince(date)) }
    }
    let latestActive = values.last(where: { $0.sales > 0 || $0.collected > 0 })
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label { Text("Sales & collections") } icon: {
          Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(accent)
        }.font(.headline)
        Spacer()
        Text(timeline.period).font(.caption).foregroundStyle(.secondary)
      }
      if let point = selected ?? latestActive, hasAmounts {
        Text(pointLabel(point.id)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        HStack {
          legend("Sales", amount: point.sales, color: accent)
          Spacer(minLength: 8)
          legend("Collected", amount: point.collected, color: collectedColor)
        }
      }
      if hasAmounts {
        chart(values, selected: selected)
      } else {
        Text("Sales and payments recorded in this period will appear here.")
          .font(.subheadline).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 105)
      }
      Text("Touch any point to see sales and payments received during that interval.")
        .font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 8)
      .onChange(of: timeline) { _, _ in selection = nil }
  }

  private func legend(_ title: String, amount: Int, color: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 5) {
        Circle().fill(color).frame(width: 8, height: 8)
        Text(title).font(.caption).foregroundStyle(.secondary)
      }
      Text(money(amount)).font(.subheadline.bold()).monospacedDigit()
        .minimumScaleFactor(0.65).lineLimit(1)
    }.accessibilityElement(children: .combine)
  }

  private func chart(_ values: [BusinessTrendPoint], selected: BusinessTrendPoint?) -> some View {
    Chart {
      ForEach(values) { point in
        LineMark(x: .value("Date", point.id), y: .value("RWF", point.sales),
          series: .value("Series", "Sales"))
          .foregroundStyle(accent)
          .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [2, 4]))
        LineMark(x: .value("Date", point.id), y: .value("RWF", point.collected),
          series: .value("Series", "Collected"))
          .foregroundStyle(collectedColor)
          .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [1, 5]))
        if point.sales > 0 || values.count <= 24 {
          PointMark(x: .value("Date", point.id), y: .value("Sales", point.sales))
            .foregroundStyle(accent).symbolSize(24)
        }
        if point.collected > 0 || values.count <= 24 {
          PointMark(x: .value("Date", point.id), y: .value("Collected", point.collected))
            .foregroundStyle(collectedColor).symbol(.diamond).symbolSize(24)
        }
      }
      if let selected {
        RuleMark(x: .value("Selected", selected.id))
          .foregroundStyle(accent.opacity(0.35))
        PointMark(x: .value("Date", selected.id), y: .value("Sales", selected.sales))
          .foregroundStyle(accent).symbolSize(75)
        PointMark(x: .value("Date", selected.id), y: .value("Collected", selected.collected))
          .foregroundStyle(collectedColor).symbol(.diamond).symbolSize(75)
      }
    }
    .chartXSelection(value: $selection)
    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
    .chartYScale(domain: 0...max(1, values.map { max($0.sales, $0.collected) }.max() ?? 1))
    .frame(height: 180)
    .accessibilityIdentifier("business.trend.chart")
  }
}

private struct StaffReportFormat: View {
  var body: some View {
    Form {
      Section("Send a sale report") {
        Text("A staff member sends this as SMS or WhatsApp. Copy the message, then use Paste message in Transactions.")
        Text("SALE REPORT\nReference: SHOP-20261228-001\nDate: 2026-12-28 14:30\nCustomer: Aline\nRecorded by: Jean\nServed by: Aline\nItems: Haircut @ 5000; Shampoo x 1 @ 3000\nTotal: RWF 8000\nPayment: MTN MoMo")
          .font(.footnote.monospaced()).textSelection(.enabled)
        Text("For a service, use its name and price. For products, include the quantity. Served by is optional; Seller still works instead of Recorded by. Use a unique, stable reference for each sale and its local sale date (YYYY-MM-DD HH:mm). Repeating a reference cannot create a second sale. Confirm the actual date for older reports without one. Existing quantity-based reports also work.")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("Payment confirmation") {
        Text("Copy an incoming MTN MoMo payment SMS into the same Paste action. PayTrail will offer to match it to an unpaid sale.")
      }
    }
    .navigationTitle("Message format")
  }
}

struct BusinessMenu: View {
  @Binding var tab: Int
  var catalogMode: BusinessCatalogMode = .empty
  private var items: [(String, String)] {
    [("Overview", "chart.pie.fill"), ("Transactions", "list.bullet"),
      ("New", "plus"), (catalogMode.title, catalogMode.icon), ("Settings", "gearshape.fill")]
  }
  var body: some View {
    BottomMenu(tab: $tab, items: items, accessibilityPrefix: "business.menu")
  }
}

struct BusinessFormButton: View {
  let title: String
  let enabled: Bool
  let action: () -> Void

  init(_ title: String, enabled: Bool, action: @escaping () -> Void) {
    self.title = title
    self.enabled = enabled
    self.action = action
  }

  var body: some View {
    WorkspaceFormButton(title: title, enabled: enabled, action: action)
  }
}

private struct SaleDraftLine: Identifiable, Equatable {
  var id = UUID()
  var productID: UUID
  var quantity = "1"
  var price = ""
  var showStockCorrection = false
  var correctedStock = ""
  var performerID: UUID? = nil
}

private struct SaleForm: View {
  @ObservedObject var store: BusinessStore
  let close: () -> Void
  let cancel: () -> Void
  let openExpense: (Bool) -> Void
  @AppStorage("maskNumbers") private var maskNumbers = true
  @State private var lines = [SaleDraftLine]()
  @State private var stagedProducts = [ShopProduct]()
  @State private var query = ""
  @State private var addingProduct = false
  @State private var newItem = BusinessProductDraft(product: ShopProduct(), new: true)
  @State private var customer = ""
  @State private var customerPhone = ""
  @State private var customerID: UUID?
  @State private var sellerID: UUID?
  @State private var payment = "Cash"
  @State private var paidNow = ""
  @State private var salePage = 0
  @State private var cartPresented = false

  private var products: [ShopProduct] { store.book.enabledCatalogItems + stagedProducts }

  private func product(_ line: SaleDraftLine) -> ShopProduct? {
    products.first { $0.id == line.productID }
  }

  private func number(_ text: String) -> Double? {
    let value = Double(text.replacingOccurrences(of: ",", with: "."))
    return value.map { $0.isFinite && $0 > 0 ? $0 : nil } ?? nil
  }

  private func quantityText(_ value: Double) -> String {
    value.rounded() == value && value < Double(Int.max) ? String(Int(value)) : String(value)
  }

  private func lineAmount(_ line: SaleDraftLine) -> Int? {
    guard let count = saleQuantity(line),
      let price = BusinessSaleMath.parseRWF(line.price) else { return nil }
    return BusinessSaleMath.amount(quantity: count, price: price)
  }

  private func saleQuantity(_ line: SaleDraftLine) -> Double? {
    guard let item = product(line) else { return nil }
    return item.tracksStock ? number(line.quantity) : 1
  }

  private var total: Int? {
    guard !lines.isEmpty else { return nil }
    var sum = 0
    for line in lines {
      guard product(line) != nil, let value = lineAmount(line), sum <= Int.max - value else {
        return nil
      }
      sum += value
    }
    return sum > 0 ? sum : nil
  }

  private func shortage(_ line: SaleDraftLine) -> Bool {
    guard let product = product(line), product.tracksStock,
      let count = number(line.quantity) else { return false }
    return product.stockNeedsCount == true || count > product.quantity
  }

  private func correctedCount(_ line: SaleDraftLine) -> Double? {
    let value = Double(line.correctedStock.replacingOccurrences(of: ",", with: "."))
    return value.map { $0.isFinite && $0 >= 0 ? $0 : nil } ?? nil
  }

  private var canAddProduct: Bool {
    store.book.permitsNewItem(newItem.product) && newItem.validated(against: store.book.products + stagedProducts) != nil
  }

  private var canSave: Bool {
    guard !addingProduct, let total, store.book.teamMembers.contains(where: { $0.id == sellerID }) else { return false }
    if payment == "Credit" && (customer.clean.isEmpty ||
      customer.clean.localizedCaseInsensitiveCompare("Walk-in") == .orderedSame) { return false }
    if payment == "Credit" && !paidNow.isEmpty {
      guard let paid = BusinessSaleMath.parseRWF(paidNow), paid < total else { return false }
    }
    for line in lines {
      guard product(line) != nil, saleQuantity(line) != nil, lineAmount(line) != nil,
        line.performerID == nil || store.book.teamMembers.contains(where: { $0.id == line.performerID }) else {
        return false
      }
      if !line.correctedStock.isEmpty {
        guard let corrected = correctedCount(line), let count = number(line.quantity),
          corrected >= count else { return false }
      }
    }
    return true
  }

  private var saleCatalogMode: BusinessCatalogMode { store.book.catalogMode }

  private var suggestions: [ShopProduct] {
    let text = query.clean
    if !text.isEmpty {
      return Array(products.filter { $0.name.localizedCaseInsensitiveContains(text) }.prefix(6))
    }
    let recentIDs = store.book.sales.filter { !$0.isCancelled }.sorted { $0.date > $1.date }
      .flatMap { $0.items ?? [] }.compactMap(\.productID)
    var ordered = [ShopProduct]()
    for id in recentIDs {
      if let found = products.first(where: { $0.id == id }),
        !ordered.contains(where: { $0.id == id }) { ordered.append(found) }
    }
    for item in products where !ordered.contains(where: { $0.id == item.id }) {
      ordered.append(item)
    }
    return Array(ordered.prefix(9))
  }

  private var customerSuggestions: [ShopCustomer] {
    let text = customer.clean
    return Array(store.book.recentCustomers.filter {
      text.isEmpty || $0.name.localizedCaseInsensitiveContains(text)
        || $0.phone.localizedCaseInsensitiveContains(text)
    }.prefix(3))
  }

  var body: some View {
    Form {
        Section {
          BusinessNewTypeControl(kind: .sale) {
            openExpense(!lines.isEmpty || !query.clean.isEmpty || addingProduct || !customer.clean.isEmpty
              || !customerPhone.clean.isEmpty || payment != "Cash" || !paidNow.isEmpty)
          }
        }
        if saleCatalogMode == .empty {
          Section { Text("Enable products or services in Business Settings before recording a sale.").foregroundStyle(.secondary) }
        } else { saleSearchSection }

        Section("Sale") {
          HStack {
            Text("Total").font(.headline)
            Spacer()
            Text(total.map(money) ?? "—").font(.title3.bold()).monospacedDigit()
          }
          Picker("Payment", selection: $payment) {
            ForEach(["Cash", "MTN MoMo", "Credit"], id: \.self) { Text($0) }
          }.pickerStyle(.segmented)
          if payment == "Credit" {
            LabeledContent("Paid now · RWF") {
              TextField("0", text: $paidNow).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.semibold)).monospacedDigit()
            }
            Text("The remaining amount is added to this customer's credit.")
              .font(.footnote).foregroundStyle(.secondary)
          } else if payment == "MTN MoMo" {
            Text("Match the incoming MTN receipt in Transactions to confirm payment.")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }

        Section("Customer and staff") {
          TextField(payment == "Credit" ? "Customer name · required" : "Customer name · optional",
                    text: $customer).textInputAutocapitalization(.words)
          TextField("Phone · optional", text: $customerPhone).keyboardType(.phonePad)
          BusinessContactButton { choice in
            customer = choice.name
            customerPhone = choice.phone
            customerID = nil
          }
          if !customerSuggestions.isEmpty {
            ForEach(customerSuggestions) { known in
              Button {
                customer = known.name
                customerPhone = known.phone
                customerID = known.id
              } label: {
                HStack {
                  Text(known.name).foregroundStyle(.primary)
                  Spacer()
                  Text(privateLabel(known.phone, masked: maskNumbers)).font(.caption).foregroundStyle(.secondary)
                }
              }.buttonStyle(.plain)
            }
          }
          Picker("Recorded by", selection: $sellerID) {
            Text("Choose team member").tag(UUID?.none)
            ForEach(store.book.teamMembers) { member in
              Text(member.name).tag(Optional(member.id))
            }
          }
        }
      }
      .navigationTitle("New sale").navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden(true)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: cancel) }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") {
            UIApplication.shared.sendAction(
              #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        if lines.isEmpty {
          BusinessFormButton("Add products to start sale", enabled: false, action: {})
        } else {
          Button { cartPresented = true } label: {
            HStack {
              Label("Cart · \(lines.count) items", systemImage: "cart.fill")
              Spacer()
              Text(total.map(money) ?? "—").fontWeight(.bold).monospacedDigit()
              Image(systemName: "chevron.right")
            }.font(.subheadline.weight(.semibold)).foregroundStyle(.white)
              .padding(16).background(pine, in: RoundedRectangle(cornerRadius: 16))
              .padding(.horizontal, 16).padding(.vertical, 6)
          }.buttonStyle(.plain)
        }
      }
      .sheet(isPresented: $cartPresented) { cartReview }
      .onChange(of: query) { _, _ in salePage = 0 }
      .onAppear {
        if sellerID == nil { sellerID = store.book.defaultTeamMemberID }
      }
  }

  @ViewBuilder private var saleItemsSection: some View {
        if !lines.isEmpty {
          Section("Items sold") {
            ForEach($lines) { $line in
              if let selected = product(line) {
                VStack(alignment: .leading, spacing: 9) {
                  HStack {
                    Text(selected.name).font(.headline)
                    Spacer()
                    Button(role: .destructive) {
                      lines.removeAll { $0.id == line.id }
                    } label: {
                      Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).accessibilityLabel("Remove \(selected.name)")
                  }
                  if selected.tracksStock {
                  HStack(spacing: 8) {
                    Text("Quantity")
                    Spacer()
                    Button { changeQuantity(line.id, by: -1) } label: {
                      Image(systemName: "minus.circle")
                    }.font(.title3).frame(minWidth: 36, minHeight: 36)
                      .buttonStyle(.plain).accessibilityLabel("Decrease quantity")
                    TextField("1", text: $line.quantity)
                      .keyboardType(.decimalPad).multilineTextAlignment(.center)
                      .font(.title3.weight(.semibold)).monospacedDigit()
                      .frame(width: 64)
                    Button { changeQuantity(line.id, by: 1) } label: {
                      Image(systemName: "plus.circle")
                    }.font(.title3).frame(minWidth: 36, minHeight: 36)
                      .buttonStyle(.plain).accessibilityLabel("Increase quantity")
                    Text(selected.unit).font(.caption).foregroundStyle(.secondary)
                  }
                  }
                  LabeledContent(selected.tracksStock ? "Unit price · RWF" : "Price · RWF") {
                    TextField("Price", text: $line.price).keyboardType(.numberPad)
                      .multilineTextAlignment(.trailing)
                      .font(.title3.weight(.semibold)).monospacedDigit()
                  }
                  if selected.tracksStock {
                    HStack {
                      Text(shortage(line) ? "Stock needs update" :
                        "\(selected.quantity.formatted()) \(selected.unit) on hand")
                        .font(.caption)
                        .foregroundStyle(shortage(line) ? Color.orange : Color.secondary)
                      Spacer()
                      if let amount = lineAmount(line) {
                        Text(money(amount)).font(.subheadline.bold()).monospacedDigit()
                      }
                    }
                  } else {
                    if let duration = selected.durationMinutes {
                      Label("\(duration) min", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                    }
                    if store.book.teamMembers.count > 1 {
                      Picker("Served by", selection: $line.performerID) {
                        Text("Same as recorder").tag(UUID?.none)
                        ForEach(store.book.teamMembers) { member in
                          Text(member.name).tag(Optional(member.id))
                        }
                      }
                    }
                  }
                  if shortage(line) {
                    Button(line.showStockCorrection ? "Hide stock update" : "Update stock now") {
                      line.showStockCorrection.toggle()
                    }.font(.subheadline)
                    if line.showStockCorrection {
                      LabeledContent("Available before sale") {
                        TextField("Quantity", text: $line.correctedStock)
                          .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                      }
                      if let corrected = correctedCount(line), let count = number(line.quantity) {
                        Text(corrected >= count
                          ? "\((corrected - count).formatted()) \(selected.unit) remaining after sale"
                          : "Enter at least \(count.formatted()) \(selected.unit).")
                          .font(.caption).foregroundStyle(corrected >= count ? Color.secondary : Color.orange)
                      }
                    }
                  }
                }.padding(.vertical, 4)
              }
            }
          }
        }

  }

  @ViewBuilder private var saleSearchSection: some View {
        Section(saleCatalogMode == .services ? "Services" : saleCatalogMode == .products ? "Products" : "Products & services") {
          BusinessProductSearch(query: $query, canAdd: !query.clean.isEmpty && suggestions.isEmpty && !addingProduct,
            prompt: saleCatalogMode.searchPrompt) {
            newItem = BusinessProductDraft(product: ShopProduct(name: query.clean,
              unit: saleCatalogMode.prefersService ? "service" : "piece",
              isService: saleCatalogMode.prefersService ? true : nil), new: true)
            addingProduct = true
          }
          if !suggestions.isEmpty { saleGrid }
          if !query.clean.isEmpty && suggestions.isEmpty && !addingProduct {
            Text("No matching item. Tap + to add it.")
              .font(.caption).foregroundStyle(.secondary)
          }
        }

        if addingProduct {
          Section {
            BusinessProductFields(draft: $newItem, allowsTypeSelection: saleCatalogMode == .mixed)
            HStack {
              Button("Cancel") { addingProduct = false }.buttonStyle(.borderless)
              Spacer()
              Button("Add to sale") { addStagedProduct() }.buttonStyle(.borderless)
                .fontWeight(.semibold).disabled(!canAddProduct)
            }
          } header: {
            Text("New item")
          } footer: {
            Text(newItem.product.tracksStock ? "The product and sale save together. Stock can be counted now or after the sale." :
              "The service and sale save together. No inventory is changed.")
          }
        }

  }

  private var saleGrid: some View {
    let pages = max(1, Int(ceil(Double(suggestions.count) / 9.0)))
    return VStack(spacing: 5) {
      TabView(selection: $salePage) {
        ForEach(0..<pages, id: \.self) { page in
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
            ForEach(Array(suggestions.dropFirst(page * 9).prefix(9))) { item in
              let selected = lines.contains { $0.productID == item.id }
              Button { addLine(item) } label: {
                VStack(alignment: .leading, spacing: 5) {
                  HStack(alignment: .top) {
                    Text(item.name).font(.caption.weight(.semibold)).lineLimit(2).foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle.fill").foregroundStyle(pine)
                  }
                  Text(money(item.price)).font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(pine)
                  if item.tracksStock { Text("\(item.quantity.formatted()) \(item.unit)").font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }.padding(8).frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
                  .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                  .overlay(RoundedRectangle(cornerRadius: 12).stroke(pine.opacity(selected ? 0.65 : 0.12), lineWidth: selected ? 1.5 : 1))
              }.buttonStyle(.plain)
            }
          }.tag(page).padding(.vertical, 3)
        }
      }.tabViewStyle(.page(indexDisplayMode: pages > 1 ? .always : .never))
        .frame(height: 3 * 88 + 2 * 7 + 6)
      if pages > 1 { Text("\(salePage + 1) / \(pages)").font(.caption).foregroundStyle(.secondary) }
    }.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
  }

  private var cartReview: some View {
    NavigationStack {
      Form {
        saleItemsSection
        Section("Total") { LabeledContent("Sale total", value: total.map(money) ?? "—") }
        Section("Payment") {
          Picker("Paid by", selection: $payment) {
            ForEach(["Cash", "MTN MoMo", "Credit"], id: \.self) { Text($0) }
          }.pickerStyle(.segmented)
          if payment == "Credit" {
            TextField("Customer name · required", text: $customer).textInputAutocapitalization(.words)
            TextField("Phone · optional", text: $customerPhone).keyboardType(.phonePad)
            BusinessContactButton { choice in customer = choice.name; customerPhone = choice.phone; customerID = nil }
            if !paidNow.isEmpty { TextField("Paid now · RWF", text: $paidNow).keyboardType(.numberPad) }
            Text("Credit needs a customer name; payments can be recorded later.").font(.caption).foregroundStyle(.secondary)
          }
          if payment == "MTN MoMo" { Text("Match the incoming MTN receipt to confirm payment.").font(.caption).foregroundStyle(.secondary) }
        }
        Section("Recorded by") {
          Picker("Seller", selection: $sellerID) {
            ForEach(store.book.teamMembers) { Text($0.name).tag(Optional($0.id)) }
          }
        }
      }
      .navigationTitle("Review sale").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Back") { cartPresented = false } } }
      .safeAreaInset(edge: .bottom) { BusinessFormButton("Save sale", enabled: canSave) { cartPresented = false; save() } }
    }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
  }

  private func addLine(_ item: ShopProduct) {
    if item.tracksStock, let index = lines.firstIndex(where: { $0.productID == item.id }) {
      let count = number(lines[index].quantity) ?? 0
      lines[index].quantity = quantityText(count + 1)
    } else {
      lines.append(SaleDraftLine(productID: item.id, price: String(item.price)))
    }
    query = ""
  }

  private func changeQuantity(_ id: UUID, by change: Double) {
    guard let index = lines.firstIndex(where: { $0.id == id }), product(lines[index])?.tracksStock == true else { return }
    let next = max(1, (number(lines[index].quantity) ?? 1) + change)
    lines[index].quantity = quantityText(next)
  }

  private func addStagedProduct() {
    guard store.book.permitsNewItem(newItem.product),
      let created = newItem.validated(against: store.book.products + stagedProducts) else { return }
    stagedProducts.append(created)
    addLine(created)
    addingProduct = false
    newItem = BusinessProductDraft(product: ShopProduct(), new: true)
  }

  private func save() {
    guard canSave, let total,
      let seller = store.book.teamMembers.first(where: { $0.id == sellerID }) else { return }
    var next = store.book
    let saleID = UUID()
    var saleItems = [ShopSaleItem]()
    var corrections = [UUID: Double]()
    for line in lines {
      guard let selected = product(line), let quantity = saleQuantity(line),
        let price = BusinessSaleMath.parseRWF(line.price) else { return }
      let performer = selected.tracksStock ? nil :
        (store.book.teamMembers.first { $0.id == line.performerID } ?? seller)
      saleItems.append(ShopSaleItem(productID: selected.id, productName: selected.name,
                                    quantity: quantity, unitPrice: price,
                                    performerID: performer?.id, performerName: performer?.name))
      if !line.correctedStock.isEmpty {
        guard let count = correctedCount(line) else { return }
        corrections[selected.id] = count
      }
    }
    guard BusinessSaleMath.total(saleItems) == total,
      next.recordSaleStock(&saleItems, stagedProducts: stagedProducts,
        corrections: corrections, actor: seller, saleID: saleID) else { return }

    var linkedCustomerID: UUID?
    let name = customer.clean
    let phone = customerPhone.clean
    if !name.isEmpty {
      if let known = (next.customers ?? []).first(where: {
        ($0.id == customerID || (!phone.isEmpty && $0.name == name && $0.phone == phone))
          && $0.name == name && $0.phone == phone
      }) {
        linkedCustomerID = known.id
      } else {
        let created = ShopCustomer(name: name, phone: phone)
        next.customers = (next.customers ?? []) + [created]
        linkedCustomerID = created.id
      }
    }
    let paid: Int
    if payment == "Cash" { paid = total }
    else if payment == "Credit" { paid = BusinessSaleMath.parseRWF(paidNow) ?? 0 }
    else { paid = 0 }
    let initialReceipts: [SalePaymentReceipt]? =
      payment == "Credit" && paid > 0
      ? [SalePaymentReceipt(amount: paid, method: "Cash")] : nil
    next.sales.append(ShopSale(id: saleID, customer: name.isEmpty ? "Walk-in" : name,
      seller: seller.name, payment: payment, total: total, paid: paid,
      items: saleItems, paymentReceipts: initialReceipts,
      customerID: linkedCustomerID, customerPhone: phone.isEmpty ? nil : phone))
    if store.save(next) { close() }
  }
}
