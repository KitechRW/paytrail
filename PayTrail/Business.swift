import Charts
import SwiftData
import SwiftUI
import UIKit

struct ShopProduct: Codable, Identifiable, Equatable {
  var id = UUID()
  var name = ""
  var unit = "piece"
  var quantity = 0.0
  var cost = 0
  var price = 0
  var lowStock = 0.0
  // A shortage leaves the last count unverified until a physical count is entered.
  var stockNeedsCount: Bool? = nil
  // Older snapshots have no activity history; do not invent historical events.
  var activity: [ShopProductActivity]? = nil
  // Older products remain stock-tracked when this field is absent.
  var isService: Bool? = nil
  // Optional for both legacy records and services with no specified duration.
  var durationMinutes: Int? = nil
  var tracksStock: Bool { isService != true }
  var typeLabel: String { tracksStock ? "Product" : "Service" }
}

struct ShopCustomer: Codable, Identifiable, Equatable {
  var id = UUID()
  var name = ""
  var phone = ""
}

struct ShopTeamMember: Codable, Identifiable, Equatable {
  var id = UUID()
  var name = ""
  var role = "Staff"
}

struct ShopSale: Codable, Identifiable, Equatable {
  var id = UUID()
  var date = Date()
  var customer = "Walk-in"
  var seller = ""
  var payment = "Cash"
  var total = 0
  var paid = 0
  // Optional for older Business snapshots.
  var items: [ShopSaleItem]? = nil
  var paymentReceipts: [SalePaymentReceipt]? = nil
  var customerID: UUID? = nil
  var customerPhone: String? = nil

  var balanceDue: Int { max(0, total - paid) }
  var paymentStatus: BusinessPaymentStatus { balanceDue == 0 ? .paid : paid > 0 ? .partial : .unpaid }
}

enum BusinessPaymentStatus: String, Hashable {
  case unpaid = "Unpaid"
  case partial = "Partially paid"
  case paid = "Paid"
  var icon: String {
    switch self {
    case .unpaid: return "exclamationmark.circle.fill"
    case .partial: return "clock.fill"
    case .paid: return "checkmark.circle.fill"
    }
  }
}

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

struct ShopSaleItem: Codable, Identifiable, Equatable {
  var id = UUID()
  var productID: UUID?
  var productName = ""
  var quantity = 1.0
  var unitPrice: Int?
  var stockPending: Bool? = nil
  // Snapshot the type and optional performer at the time of sale.
  var isService: Bool? = nil
  var performerID: UUID? = nil
  var performerName: String? = nil
}

struct SalePaymentReceipt: Codable, Identifiable, Equatable {
  var id = UUID()
  var amount = 0
  var date = Date()
  var transactionID: String?
  var reference: String?
  var method: String? = nil
  var payerName: String? = nil
  var sourceAmount: Int? = nil
}

enum BusinessCatalogMode: String, Hashable {
  case empty, products, services, mixed
  var title: String { "Catalog" }
  var icon: String { "square.grid.2x2.fill" }
  var searchPrompt: String {
    switch self {
    case .products: return "Search products"
    case .services: return "Search services"
    case .empty, .mixed: return "Search products or services"
    }
  }
  var prefersService: Bool { self == .services }
}

enum BusinessCatalogFilter: String, CaseIterable, Hashable {
  case products = "Products"
  case services = "Services"
  func includes(_ item: ShopProduct) -> Bool {
    self == .products ? item.tracksStock : !item.tracksStock
  }
}

struct BusinessBook: Codable {
  var shopName = ""
  var products = [ShopProduct]()
  var sales = [ShopSale]()
  // Optional so existing Business snapshots remain readable.
  var team: [ShopTeamMember]? = nil
  var defaultSellerID: UUID? = nil
  var customers: [ShopCustomer]? = nil
  var unassignedPayments: [Entry]? = nil
  var ready = false
  // Nil means a legacy snapshot: infer activation from existing item types.
  var sellsProducts: Bool? = nil
  var sellsServices: Bool? = nil
  private static let originalOwner = ShopTeamMember(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
    name: "Owner", role: "Owner")
  var teamMembers: [ShopTeamMember] {
    if let team, !team.isEmpty { return team }
    return [Self.originalOwner]
  }
  var defaultTeamMemberID: UUID {
    let members = teamMembers
    return members.first(where: { $0.id == defaultSellerID })?.id ?? members[0].id
  }
  var salesToday: Int { salesTotal(in: Filters()) }
  var inventoryProducts: [ShopProduct] { products.filter(\.tracksStock) }
  var services: [ShopProduct] { products.filter { !$0.tracksStock } }
  var productsEnabled: Bool { sellsProducts ?? !inventoryProducts.isEmpty }
  var servicesEnabled: Bool { sellsServices ?? !services.isEmpty }
  var enabledCatalogItems: [ShopProduct] { products.filter { $0.tracksStock ? productsEnabled : servicesEnabled } }
  var catalogMode: BusinessCatalogMode {
    if !productsEnabled { return servicesEnabled ? .services : .empty }
    return servicesEnabled ? .mixed : .products
  }
  mutating func setCatalogEnabled(_ enabled: Bool, service: Bool) {
    let currentProducts = productsEnabled, currentServices = servicesEnabled
    sellsProducts = service ? currentProducts : enabled
    sellsServices = service ? enabled : currentServices
  }
  // Old snapshots allow migration and direct model operations; explicit disabled types reject new transactions.
  func permitsNewItem(_ item: ShopProduct) -> Bool {
    item.tracksStock ? sellsProducts != false : sellsServices != false
  }
  func isUnlinkedCredit(_ sale: ShopSale) -> Bool {
    sale.payment == "Credit" && !(customers ?? []).contains { $0.id == sale.customerID }
  }
  func sales(for itemID: UUID) -> [ShopSale] {
    sales.filter { sale in (sale.items ?? []).contains { $0.productID == itemID } }
      .sorted { $0.date > $1.date }
  }
  func revenue(for itemID: UUID, in sale: ShopSale) -> Int {
    (sale.items ?? []).filter { $0.productID == itemID }.reduce(0) { total, item in
      guard let price = item.unitPrice,
        let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price)
      else { return total }
      return total <= Int.max - amount ? total + amount : Int.max
    }
  }
  func revenue(for itemID: UUID) -> Int {
    sales(for: itemID).reduce(0) { total, sale in
      let value = revenue(for: itemID, in: sale)
      return total <= Int.max - value ? total + value : Int.max
    }
  }
  var lowStock: [ShopProduct] { inventoryProducts.filter { $0.quantity <= $0.lowStock } }
  var stockToCount: [ShopProduct] { inventoryProducts.filter { $0.stockNeedsCount == true } }
  var recentCustomers: [ShopCustomer] {
    (customers ?? []).sorted { left, right in
      let leftDate = sales.filter { $0.customerID == left.id }.map(\.date).max() ?? .distantPast
      let rightDate = sales.filter { $0.customerID == right.id }.map(\.date).max() ?? .distantPast
      return leftDate > rightDate
    }
  }
  var creditDue: Int { sales.filter { $0.payment == "Credit" }.reduce(0) { $0 + $1.balanceDue } }
  var collectedToday: Int { collected(in: Filters()) }

  func sales(in timeline: Filters, now: Date = Date()) -> [ShopSale] {
    sales.filter { timeline.includesBusinessDate($0.date, now: now) }.sorted { $0.date > $1.date }
  }
  func salesTotal(in timeline: Filters, now: Date = Date()) -> Int {
    sales(in: timeline, now: now).reduce(0) { $0 + $1.total }
  }
  // Repayments count when actually received, even if the sale is from an earlier period.
  func collected(in timeline: Filters, now: Date = Date()) -> Int {
    sales.reduce(0) { result, sale in
      let receipts = sale.paymentReceipts ?? []
      let initial = max(0, sale.paid - receipts.reduce(0) { $0 + $1.amount })
      let initialInPeriod = timeline.includesBusinessDate(sale.date, now: now) ? initial : 0
      let later = receipts.filter { timeline.includesBusinessDate($0.date, now: now) }
        .reduce(0) { $0 + $1.amount }
      return result + initialInPeriod + later
    }
  }
  // This is the current outstanding balance of sales originating in the chosen period,
  // not an as-of historical balance. The full credit register remains unfiltered.
  func creditDue(in timeline: Filters, now: Date = Date()) -> Int {
    sales(in: timeline, now: now).filter { $0.payment == "Credit" }.reduce(0) { $0 + $1.balanceDue }
  }
  func hasPaymentReceipt(transactionID: String?, reference: String?, amount: Int,
                         date: Date, payerName: String) -> Bool {
    sales.flatMap { $0.paymentReceipts ?? [] }.contains { linked in
      if let transactionID { return linked.transactionID == transactionID }
      if let reference {
        return linked.reference == reference && (linked.sourceAmount ?? linked.amount) == amount
      }
      return (linked.sourceAmount ?? linked.amount) == amount && linked.payerName == payerName
        && abs(linked.date.timeIntervalSince(date)) < 1
    }
  }

  mutating func resolveStockFlags(for ids: Set<UUID>) {
    for saleIndex in sales.indices {
      guard var items = sales[saleIndex].items else { continue }
      for itemIndex in items.indices where items[itemIndex].productID.map(ids.contains) == true {
        items[itemIndex].stockPending = false
      }
      sales[saleIndex].items = items
    }
  }
}

extension Filters {
  func includesBusinessDate(_ date: Date, now: Date = Date()) -> Bool {
    if period == "All time" { return true }
    let cal = Calendar.current
    if period == "Custom" {
      return date >= cal.startOfDay(for: start) && cal.startOfDay(for: date) <= end
    }
    let interval = window(now)
    return date >= interval.start && date < interval.end
  }
}

enum BusinessSaleMath {
  static func parseRWF(_ text: String) -> Int? {
    let cleaned = text.replacingOccurrences(of: ",", with: "")
      .replacingOccurrences(of: " ", with: "")
    guard !cleaned.isEmpty, cleaned.allSatisfy(\.isNumber) else { return nil }
    return Int(cleaned)
  }

  static func amount(quantity: Double, price: Int) -> Int? {
    guard quantity.isFinite, quantity > 0, price >= 0 else { return nil }
    let value = (quantity * Double(price)).rounded()
    guard value.isFinite, value >= 0, value < Double(Int.max) else { return nil }
    return Int(value)
  }

  static func total(_ items: [ShopSaleItem]) -> Int? {
    guard !items.isEmpty else { return nil }
    var sum = 0
    for item in items {
      guard let price = item.unitPrice,
        let amount = amount(quantity: item.quantity, price: price), sum <= Int.max - amount
      else { return nil }
      sum += amount
    }
    return sum > 0 ? sum : nil
  }

  static func applyStock(_ items: inout [ShopSaleItem], to products: inout [ShopProduct],
                         correctedBeforeSale: [UUID: Double] = [:]) -> Bool {
    var quantities = [UUID: Double]()
    for item in items {
      guard let id = item.productID, item.quantity.isFinite, item.quantity > 0,
        products.contains(where: { $0.id == id }) else { return false }
      quantities[id, default: 0] += item.quantity
    }
    // Validate all totals and corrections before changing stock or sale items.
    guard quantities.values.allSatisfy(\.isFinite) else { return false }
    for (id, corrected) in correctedBeforeSale {
      guard let count = quantities[id], corrected.isFinite, corrected >= count,
        products.first(where: { $0.id == id })?.tracksStock == true else { return false }
    }
    for (id, count) in quantities {
      guard let index = products.firstIndex(where: { $0.id == id }) else { return false }
      if !products[index].tracksStock {
        for itemIndex in items.indices where items[itemIndex].productID == id {
          items[itemIndex].isService = true
          items[itemIndex].stockPending = false
        }
        continue
      }
      if let corrected = correctedBeforeSale[id] {
        products[index].quantity = corrected
        products[index].stockNeedsCount = false
      }
      let pending = products[index].stockNeedsCount == true || products[index].quantity < count
      if pending { products[index].stockNeedsCount = true }
      else { products[index].quantity -= count }
      for itemIndex in items.indices where items[itemIndex].productID == id {
        items[itemIndex].stockPending = pending
        items[itemIndex].isService = false
      }
    }
    return true
  }
}

@MainActor final class BusinessStore: ObservableObject {
  @Published var book = BusinessBook()
  @Published var error: String?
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
  @State private var modal: BusinessModal?
  @State private var path = [BusinessRoute]()
  @State private var lastTab = 0
  @State private var pendingNavigation: Int?
  @State private var confirmNavigation = false
  @State private var productQuery = ""
  @State private var serviceQuery = ""
  @State private var catalogFilter: BusinessCatalogFilter = .products
  @State private var timeline = Filters()
  @State private var selectedPayment: Entry?
  @ObservedObject private var capture = BusinessCaptureInbox.shared

  var body: some View {
    if !store.book.ready {
      ContentUnavailableView {
        Label("Set up your shop", systemImage: "storefront")
      } description: {
        Text("Create a separate local workspace for shop sales and stock.")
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
      ZStack {
      NavigationStack(path: $path) {
        Group {
        if tab == 0 { overview }
        else if tab == 1 { salesList }
        else if tab == 3 { stockList }
        else { businessSettings }
        }
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(tab == 0 ? "Business" : tab == 1 ? "Sales" : tab == 3 ? "Catalog" : "Settings")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: BusinessRoute.self) { route in
          switch route {
          case .sale(let id): BusinessSaleDetail(store: store, saleID: id)
          case .product(let id):
            BusinessProductDetail(store: store, productID: id) { modal = $0 }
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
        .onChange(of: tab) { _, selected in
          if selected == lastTab { return }
          if modal != nil {
            if selected == 2 && modal == .sale { tab = lastTab; return }
            pendingNavigation = selected
            tab = lastTab
            confirmNavigation = true
          } else if selected == 2 {
            modal = .sale
            tab = lastTab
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
      .blur(radius: modal == nil ? 0 : 5)
      .allowsHitTesting(modal == nil)
      .accessibilityHidden(modal != nil)
      if let modal {
        BusinessModalCard {
          switch modal {
          case .sale: SaleForm(store: store, close: closeModal)
          case .newProduct(let name, let service):
            ProductForm(store: store, name: name, service: service, close: closeModal) { id in
              if service { serviceQuery = "" } else { productQuery = "" }
              catalogFilter = service ? .services : .products
              path.append(.product(id))
            }
          case .editProduct(let id):
            ProductForm(store: store, productID: id, close: closeModal)
          case .stock(let id, let mode):
            BusinessStockForm(store: store, productID: id, initialMode: mode, close: closeModal)
          case .bulk:
            BusinessStockForm(store: store, close: closeModal)
          }
        }.id(modal)
      }
      }
      .animation(.easeInOut(duration: 0.18), value: modal)
      .confirmationDialog("Leave this form?", isPresented: $confirmNavigation, titleVisibility: .visible) {
        Button("Discard and continue", role: .destructive) {
          let destination = pendingNavigation
          pendingNavigation = nil
          closeModal()
          if let destination {
            if destination == 2 { modal = .sale }
            else { tab = destination }
          }
        }
        Button("Keep editing", role: .cancel) { pendingNavigation = nil }
      } message: {
        Text("Unsaved changes will be discarded.")
      }
      .onAppear { if tab != 2 { lastTab = tab } }
    }
  }

  private func closeModal() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    modal = nil
  }

  private var overview: some View {
    let now = Date()
    let rows = store.book.sales(in: timeline, now: now)
    let outstanding = store.book.creditDue(in: timeline, now: now)
    let low = store.book.productsEnabled ? store.book.lowStock.filter { $0.stockNeedsCount != true } : []
    return List {
      Section { PeriodControls(f: $timeline, accessibilityID: "business.filters.period") }
      Section { financialCard(now: now) }.listRowBackground(pine)
      Section {
        BusinessSalesTrend(sales: rows, timeline: timeline, now: now)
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
      Section("Recent sales") {
        if rows.isEmpty {
          Text("No sales in this period.").foregroundStyle(.secondary)
        }
        ForEach(rows.prefix(10)) { sale in
          NavigationLink(value: BusinessRoute.sale(sale.id)) { saleRow(sale) }
        }
        if rows.count > 10 { Button("View all sales") { tab = 1 } }
      }
    }
  }

  private func financialCard(now: Date) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Text(store.book.shopName).font(.subheadline.weight(.semibold))
          .foregroundStyle(.white.opacity(0.85))
        Spacer()
        FinancialVisibilityButton(hidden: $hideBalances, subject: "period amounts")
          .foregroundStyle(.white.opacity(0.9))
      }
      Text(timeline.period).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
      HStack(alignment: .firstTextBaseline) {
        Text("Sales").font(.subheadline).foregroundStyle(.white.opacity(0.85))
        Spacer()
        Text(hideBalances ? "••••" : money(store.book.salesTotal(in: timeline, now: now)))
          .font(.title2.bold()).minimumScaleFactor(0.7)
          .accessibilityIdentifier("business.overview.salesToday")
      }
      HStack {
        Text("Collected").font(.subheadline).foregroundStyle(.white.opacity(0.85))
        Spacer()
        Text(hideBalances ? "••••" : money(store.book.collected(in: timeline, now: now)))
          .font(.subheadline.bold())
          .accessibilityIdentifier("business.overview.collectedToday")
      }
    }.foregroundStyle(.white).padding(.vertical, 8)
  }

  private var salesList: some View {
    List {
      Section("Capture from a message") {
        SMSPaste(title: "Paste report or MTN SMS", compact: true) { capture.receive($0) }
      }
      if let receipts = store.book.unassignedPayments, !receipts.isEmpty {
        Section("Unassigned MTN receipts") {
          ForEach(receipts) { receipt in
            Button { selectedPayment = receipt } label: {
              HStack {
                VStack(alignment: .leading) {
                  Text(receipt.payee.isEmpty ? "MTN payment" : receipt.payee)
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
      Section { PeriodControls(f: $timeline, accessibilityID: "business.filters.period") }
      Section("Sales") {
        let rows = store.book.sales(in: timeline)
        if rows.isEmpty { Text("No sales in this period.").foregroundStyle(.secondary) }
        ForEach(rows) { sale in
          NavigationLink(value: BusinessRoute.sale(sale.id)) { saleRow(sale) }
        }
      }
    }
  }

  private func paymentLine(_ sale: ShopSale) -> String {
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
      HStack { Text(sale.customer).font(.headline); Spacer(); Text(money(sale.total)).bold() }
      HStack(spacing: 6) {
        if sale.payment == "Credit" {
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
      if sale.items?.contains(where: { $0.stockPending == true }) == true {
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
      !effectiveCatalogFilter.includes($0) && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
    }
  }
  private var catalogSearchPrompt: String { catalogPrefersService ? "Search services" : "Search products" }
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
            prompt: catalogSearchPrompt) {
            modal = .newProduct(catalogQuery.wrappedValue.clean, catalogPrefersService)
          }
          if stockMatches.isEmpty {
            if catalogQuery.wrappedValue.clean.isEmpty {
              Text(catalogPrefersService ? "Search to add your first service." : "Search to add your first product.")
                .font(.subheadline).foregroundStyle(.secondary)
            } else if nameConflict {
              Text("That name already belongs to another catalog item.")
                .font(.subheadline).foregroundStyle(.secondary)
            } else {
              Text("No matching item. Tap + to add it.")
                .font(.subheadline).foregroundStyle(.secondary)
            }
          }
          ForEach(stockMatches) { product in
            NavigationLink(value: BusinessRoute.product(product.id)) { BusinessProductRow(product: product) }
              .accessibilityIdentifier("business.stock.product.\(product.name)")
          }
        }
      }
    }
    .toolbar {
      if store.book.catalogMode != .empty {
        ToolbarItem(placement: .topBarTrailing) {
          Button { modal = .newProduct("", catalogPrefersService) } label: {
            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(pine)
          }.accessibilityLabel(catalogPrefersService ? "Add service" : "Add product")
            .accessibilityIdentifier("business.catalog.add")
        }
      }
    }
    .onChange(of: store.book.catalogMode) { _, mode in
      if mode == .services { catalogFilter = .services }
      if mode == .products { catalogFilter = .products }
    }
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
          Label("\(store.book.lowStock.count) low", systemImage: "exclamationmark.circle")
          if !store.book.stockToCount.isEmpty {
            Label("\(store.book.stockToCount.count) to count", systemImage: "arrow.triangle.2.circlepath")
          }
        }.font(.caption.weight(.semibold)).opacity(0.92)
      }
    }.foregroundStyle(.white).padding(.vertical, 8)
  }

  private var bulkReceiveAction: some View {
    Button { modal = .bulk } label: {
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
      Section("Shop profile") {
        LabeledContent("Shop name") { TextField("Shop name", text: Binding(get: { store.book.shopName }, set: { value in
          var next = store.book
          next.shopName = value
          store.save(next)
        })).multilineTextAlignment(.trailing) }
        NavigationLink {
          BusinessTeamSettings(store: store)
        } label: {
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
      Section("Financial privacy") {
        FinancialVisibilitySetting()
      }
      Section("Message capture") {
        NavigationLink("Staff report format") { StaffReportFormat() }
      }
      Section("Data") {
        Text("Business records are stored separately on this iPhone.")
        Text("Business records are not yet included in the Personal encrypted backup.")
          .foregroundStyle(.secondary)
      }
    }
  }
}

struct BusinessTeamSettings: View {
  @ObservedObject var store: BusinessStore
  @State private var editing: ShopTeamMember?

  var body: some View {
    List {
      Section {
        ForEach(store.book.teamMembers) { member in
          Button { editing = member } label: {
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
        Button { editing = ShopTeamMember() } label: {
          Label("Add team member", systemImage: "plus.circle.fill")
        }
      } footer: {
        Text("Choose the default person for sales entered on this iPhone. Team names help attribute sales; they do not verify who sent a message.")
      }
    }
    .navigationTitle("Team")
    .sheet(item: $editing) { member in TeamMemberForm(store: store, member: member) }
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
  @Environment(\.dismiss) private var dismiss
  let member: ShopTeamMember
  @State private var name: String
  @State private var role: String
  @State private var makeDefault: Bool

  init(store: BusinessStore, member: ShopTeamMember) {
    self.store = store
    self.member = member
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
    NavigationStack {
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
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Save") { save() }.fontWeight(.semibold).disabled(!valid)
        }
      }
    }.presentationDetents([.medium, .large])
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
    if store.save(next) { dismiss() }
  }
}

private struct BusinessSalesPoint: Identifiable {
  let id: Date
  let amount: Int
}

private struct BusinessSalesTrend: View {
  let sales: [ShopSale]
  let timeline: Filters
  let now: Date
  @State private var selection: Date?
  @Environment(\.colorScheme) private var scheme

  private var calendar: Calendar { .current }
  private var interval: DateInterval {
    if timeline.period == "Custom" {
      let lower = calendar.startOfDay(for: timeline.start)
      let upper = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: timeline.end)) ?? lower
      return DateInterval(start: lower, end: max(lower, upper))
    }
    if timeline.period == "All time", let first = sales.map(\.date).min(), let last = sales.map(\.date).max() {
      let lower = calendar.startOfDay(for: first)
      let upper = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
      return DateInterval(start: lower, end: max(lower, upper))
    }
    return timeline.window(now)
  }
  private var bucket: Calendar.Component {
    let days = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0
    return days <= 1 ? .hour : days <= 62 ? .day : days <= 1461 ? .month : .year
  }
  private var points: [BusinessSalesPoint] {
    var totals = [Date: Int]()
    for sale in sales {
      if let key = calendar.dateInterval(of: bucket, for: sale.date)?.start {
        totals[key, default: 0] += sale.total
      }
    }
    var cursor = calendar.dateInterval(of: bucket, for: interval.start)?.start ?? interval.start
    var result = [BusinessSalesPoint]()
    while cursor < interval.end && result.count < 100 {
      result.append(BusinessSalesPoint(id: cursor, amount: totals[cursor] ?? 0))
      guard let next = calendar.date(byAdding: bucket, value: 1, to: cursor), next > cursor else { break }
      cursor = next
    }
    if cursor < interval.end {
      return totals.keys.sorted().map { BusinessSalesPoint(id: $0, amount: totals[$0] ?? 0) }
    }
    return result
  }

  var body: some View {
    let values = points
    let total = values.reduce(0) { $0 + $1.amount }
    let accent = scheme == .dark ? Color.mint : pine
    let selected = selection.flatMap { date in
      values.min { abs($0.id.timeIntervalSince(date)) < abs($1.id.timeIntervalSince(date)) }
    }
    let peak = values.max { $0.amount < $1.amount }
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label { Text("Sales over time") } icon: {
          Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(accent)
        }.font(.headline)
        Spacer()
        Text(timeline.period).font(.caption).foregroundStyle(.secondary)
      }
      if let point = selected ?? peak, total > 0 {
        HStack {
          Text(selected == nil ? "Peak" : "Selected")
            .font(.caption.bold()).foregroundStyle(accent)
          Text(point.id, format: bucket == .hour ? .dateTime.hour().minute()
            : .dateTime.day().month().year()).font(.caption)
          Spacer()
          Text(money(point.amount)).bold().monospacedDigit()
        }
      }
      if total == 0 {
        Text("Sales recorded in this period will appear here.")
          .font(.subheadline).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 105)
      } else {
        Chart {
          ForEach(values) { point in
            AreaMark(x: .value("Date", point.id), y: .value("RWF", point.amount))
              .foregroundStyle(LinearGradient(
                colors: [accent.opacity(0.28), accent.opacity(0.015)],
                startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Date", point.id), y: .value("RWF", point.amount))
              .foregroundStyle(accent)
              .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            if point.amount > 0 {
              PointMark(x: .value("Date", point.id), y: .value("RWF", point.amount))
                .foregroundStyle(accent).symbolSize(24)
            }
          }
          if let selected {
            RuleMark(x: .value("Selected", selected.id))
              .foregroundStyle(accent.opacity(0.5))
            PointMark(x: .value("Date", selected.id), y: .value("RWF", selected.amount))
              .foregroundStyle(accent).symbolSize(85)
          }
        }
        .chartXSelection(value: $selection)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
        .frame(height: 175)
      }
      Text("Touch the chart for amounts in RWF.").font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 8)
      .onChange(of: timeline) { _, _ in selection = nil }
  }
}

private struct StaffReportFormat: View {
  var body: some View {
    Form {
      Section("Send a sale report") {
        Text("A staff member sends this as SMS or WhatsApp. Copy the message, then use Paste report or MTN SMS in Sales.")
        Text("SALE REPORT\nCustomer: Aline\nRecorded by: Jean\nServed by: Aline\nItems: Haircut @ 5000; Shampoo x 1 @ 3000\nTotal: RWF 8000\nPayment: MTN MoMo")
          .font(.footnote.monospaced()).textSelection(.enabled)
        Text("For a service, use its name and price. For products, include the quantity. Served by is optional; Seller still works instead of Recorded by. Existing quantity-based reports also work.")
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
  @Environment(\.colorScheme) private var scheme
  var catalogMode: BusinessCatalogMode = .empty
  private var items: [(String, String)] {
    [("Overview", "chart.pie.fill"), ("Sales", "list.bullet"),
      ("New sale", "plus"), (catalogMode.title, catalogMode.icon), ("Settings", "gearshape.fill")]
  }
  var body: some View {
    let accent = scheme == .dark ? Color.mint : pine
    HStack(alignment: .bottom, spacing: 0) {
      ForEach(items.indices, id: \.self) { i in
        let selected = tab == i
        Button {
          UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          tab = i
        } label: {
          VStack(spacing: 2) {
            Image(systemName: items[i].1)
              .font(.system(size: i == 2 ? 18 : 19, weight: .semibold))
              .foregroundStyle(i == 2 ? Color.white : selected ? accent : Color.secondary)
              .frame(width: 44, height: 30)
              .background {
                if i == 2 { Capsule().fill(pine) }
                else if selected { Capsule().fill(accent.opacity(0.13)) }
              }
            Text(items[i].0).font(.caption2.weight(selected ? .bold : .medium))
              .foregroundStyle(selected ? accent : Color.secondary)
              .lineLimit(1).minimumScaleFactor(0.72)
          }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(items[i].0)
        .accessibilityIdentifier("business.menu.\(i)")
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .padding(.vertical, 5).background(.regularMaterial).overlay(alignment: .top) { Divider() }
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
    Button(action: action) {
      Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 48)
    }
    .buttonStyle(.borderedProminent).tint(pine).disabled(!enabled)
    .padding(.horizontal, 20).padding(.vertical, 10)
    .background(.regularMaterial)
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
    let recentIDs = store.book.sales.sorted { $0.date > $1.date }
      .flatMap { $0.items ?? [] }.compactMap(\.productID)
    var ordered = [ShopProduct]()
    for id in recentIDs {
      if let found = products.first(where: { $0.id == id }),
        !ordered.contains(where: { $0.id == id }) { ordered.append(found) }
    }
    for item in products where !ordered.contains(where: { $0.id == item.id }) {
      ordered.append(item)
    }
    return Array(ordered.prefix(3))
  }

  private var customerSuggestions: [ShopCustomer] {
    let text = customer.clean
    return Array(store.book.recentCustomers.filter {
      text.isEmpty || $0.name.localizedCaseInsensitiveContains(text)
        || $0.phone.localizedCaseInsensitiveContains(text)
    }.prefix(3))
  }

  var body: some View {
    NavigationStack {
      Form {
        saleItemsSection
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
            Text("Match the incoming MTN receipt in Sales to confirm payment.")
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
                  Text(known.phone).font(.caption).foregroundStyle(.secondary)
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
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: close) }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") {
            UIApplication.shared.sendAction(
              #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Save sale", enabled: canSave, action: save)
      }
      .onAppear {
        if sellerID == nil { sellerID = store.book.defaultTeamMemberID }
      }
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
          ForEach(suggestions) { item in
            Button { addLine(item) } label: {
              HStack {
                VStack(alignment: .leading, spacing: 3) {
                  Text(item.name).foregroundStyle(.primary)
                  if !item.tracksStock {
                    Text(item.durationMinutes.map { "\($0) min" } ?? "Service").font(.caption).foregroundStyle(.secondary)
                  }
                }
                Spacer()
                Text(money(item.price)).foregroundStyle(.secondary)
                Image(systemName: "plus.circle.fill").foregroundStyle(pine)
              }
            }.buttonStyle(.plain)
          }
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
