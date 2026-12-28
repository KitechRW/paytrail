import Foundation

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

// Optional on ShopProduct, so pre-history books decode without migration.
struct ShopProductActivity: Codable, Identifiable, Equatable {
  enum Kind: String, Codable {
    case created, edited, received, counted, sold, pending, serviceSold
    var label: String {
      switch self {
      case .created: return "Product created"
      case .edited: return "Product edited"
      case .received: return "Stock received"
      case .counted: return "Stock adjusted"
      case .sold: return "Sale recorded"
      case .serviceSold: return "Service sold"
      case .pending: return "Stock needs count"
      }
    }
    var affectsStock: Bool { self != .created && self != .edited && self != .serviceSold }
    var icon: String {
      switch self {
      case .created: return "plus.circle.fill"
      case .edited: return "pencil.circle.fill"
      case .received: return "arrow.down.circle.fill"
      case .counted: return "checkmark.circle.fill"
      case .sold: return "cart.fill"
      case .serviceSold: return "checkmark.seal.fill"
      case .pending: return "exclamationmark.circle.fill"
      }
    }
  }
  var id = UUID()
  let kind: Kind
  let date: Date
  let actorID: UUID
  let actorName: String
  let before: Double
  let after: Double
  let needsCount: Bool
  let detail: String
  var saleID: UUID? = nil
}

enum BusinessStockMode: String, CaseIterable, Hashable {
  case receive = "Receive"
  case count = "Adjust"
  var title: String { self == .receive ? "Receive stock" : "Stock adjustment" }
}

enum BusinessAdjustmentReason: String, CaseIterable {
  case physicalCount = "Physical count"
  case damaged = "Damaged"
  case expired = "Expired"
  case missing = "Missing / lost"
  case customerReturn = "Customer return"
  case other = "Other"

  func detail(note: String) -> String? {
    let cleaned = note.trimmingCharacters(in: .whitespacesAndNewlines)
    guard self != .other || !cleaned.isEmpty else { return nil }
    return cleaned.isEmpty ? rawValue : "\(rawValue): \(cleaned)"
  }
}

struct BusinessStockInput {
  let productID: UUID
  let quantity: Double
}

extension ShopProduct {
  var latestStockActivity: ShopProductActivity? {
    tracksStock ? activity?.last(where: { $0.kind.affectsStock }) : nil
  }
  mutating func log(_ kind: ShopProductActivity.Kind, before: Double,
                    actor: ShopTeamMember, detail: String = "", saleID: UUID? = nil,
                    date: Date = Date()) {
    var history = activity ?? []
    history.append(ShopProductActivity(kind: kind, date: date, actorID: actor.id,
      actorName: actor.name, before: before, after: quantity,
      needsCount: stockNeedsCount == true, detail: detail, saleID: saleID))
    activity = history
  }
}

extension BusinessBook {
  var defaultTeamMember: ShopTeamMember {
    teamMembers.first(where: { $0.id == defaultTeamMemberID }) ?? teamMembers[0]
  }

  // Preserve stock and the full history when editing metadata.
  @discardableResult mutating func saveProduct(_ value: ShopProduct, actor: ShopTeamMember,
                                               editing: Bool) -> Bool {
    guard !value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !value.unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          value.cost >= 0, value.price > 0, value.lowStock.isFinite, value.lowStock >= 0,
          value.durationMinutes.map({ (1...1440).contains($0) && !value.tracksStock }) ?? true,
          !products.contains(where: { $0.id != value.id &&
            $0.name.localizedCaseInsensitiveCompare(value.name) == .orderedSame })
    else { return false }
    if editing {
      guard let index = products.firstIndex(where: { $0.id == value.id }) else { return false }
      let old = products[index]
      // Item type is immutable to preserve inventory and historical records.
      guard old.tracksStock == value.tracksStock else { return false }
      var updated = old
      updated.name = value.name; updated.unit = value.unit; updated.cost = value.cost
      updated.price = value.price; updated.lowStock = old.tracksStock ? value.lowStock : 0
      updated.durationMinutes = old.tracksStock ? nil : value.durationMinutes
      var changes = [String]()
      if old.name != updated.name { changes.append("Name: \(old.name) → \(updated.name)") }
      if old.unit != updated.unit { changes.append("Unit: \(old.unit) → \(updated.unit)") }
      if old.cost != updated.cost { changes.append("Cost: \(old.cost) → \(updated.cost) RWF") }
      if old.price != updated.price { changes.append("Price: \(old.price) → \(updated.price) RWF") }
      if old.durationMinutes != updated.durationMinutes {
        changes.append("Duration: \(old.durationMinutes.map(String.init) ?? "Not set") → \(updated.durationMinutes.map(String.init) ?? "Not set") min")
      }
      if old.lowStock != updated.lowStock { changes.append("Low stock: \(old.lowStock.formatted()) → \(updated.lowStock.formatted())") }
      if !changes.isEmpty { updated.log(.edited, before: old.quantity, actor: actor, detail: changes.joined(separator: " · ")) }
      products[index] = updated
    } else {
      guard permitsNewItem(value), !products.contains(where: { $0.id == value.id }) else { return false }
      var created = value
      created.quantity = 0; created.stockNeedsCount = nil; created.activity = nil
      if !created.tracksStock { created.lowStock = 0 }
      created.log(.created, before: 0, actor: actor)
      products.append(created)
    }
    return true
  }

  // Bulk receiving is incremental. Adjustments are individual, require a reason,
  // and clear earlier pending stock flags only for that product.
  @discardableResult mutating func applyStockBatch(_ inputs: [BusinessStockInput],
    mode: BusinessStockMode, stagedProducts: [ShopProduct] = [],
    actor: ShopTeamMember, reason: BusinessAdjustmentReason? = nil,
    note: String = "") -> Bool {
    guard sellsProducts != false else { return false }
    let adjustmentDetail: String?
    if mode == .count {
      guard inputs.count == 1, stagedProducts.isEmpty,
        let detail = reason?.detail(note: note) else { return false }
      adjustmentDetail = detail
    } else {
      adjustmentDetail = nil
    }
    let stagedIDs = Set(stagedProducts.map(\.id))
    let ids = Set(inputs.map(\.productID))
    guard !inputs.isEmpty, ids.count == inputs.count, stagedIDs.isSubset(of: ids) else { return false }
    var next = self
    for product in stagedProducts {
      guard product.tracksStock, next.saveProduct(product, actor: actor, editing: false) else { return false }
    }
    let date = Date()
    for input in inputs {
      guard input.quantity.isFinite, input.quantity >= 0,
        let index = next.products.firstIndex(where: { $0.id == input.productID }),
        next.products[index].tracksStock else { return false }
      let before = next.products[index].quantity
      if mode == .receive {
        guard input.quantity > 0, next.products[index].stockNeedsCount != true,
          (before + input.quantity).isFinite else { return false }
        next.products[index].quantity += input.quantity
        next.products[index].log(.received, before: before, actor: actor, date: date)
      } else {
        next.products[index].quantity = input.quantity
        next.products[index].stockNeedsCount = false
        next.products[index].log(.counted, before: before, actor: actor,
          detail: adjustmentDetail ?? "", date: date)
      }
    }
    if mode == .count { next.resolveStockFlags(for: ids) }
    self = next
    return true
  }

  // Manual and imported sales use the same atomic stock-and-audit operation.
  @discardableResult mutating func recordSaleStock(_ items: inout [ShopSaleItem],
    stagedProducts: [ShopProduct], corrections: [UUID: Double],
    actor: ShopTeamMember, saleID: UUID) -> Bool {
    var next = self
    var prepared = items
    let ids = Set(items.compactMap(\.productID))
    for product in stagedProducts where ids.contains(product.id) {
      guard next.saveProduct(product, actor: actor, editing: false) else { return false }
    }
    let before = next.products
    guard ids.allSatisfy({ id in next.products.first(where: { $0.id == id }).map(next.permitsNewItem) == true }) else { return false }
    guard BusinessSaleMath.applyStock(&prepared, to: &next.products,
      correctedBeforeSale: corrections) else { return false }
    let date = Date()
    for id in ids {
      guard let index = next.products.firstIndex(where: { $0.id == id }),
            let original = before.first(where: { $0.id == id }) else { return false }
      let pending = prepared.contains { $0.productID == id && $0.stockPending == true }
      let amount = prepared.filter { $0.productID == id }.reduce(0) { $0 + $1.quantity }
      if !original.tracksStock {
        // Keep the recording actor and performer distinct; preserve reported multi-session quantities.
        let serviceLines = prepared.filter { $0.productID == id }
        let performers = Array(Set(serviceLines.compactMap(\.performerName))).sorted()
        let detail = (amount == 1 ? "Service recorded" : "\(amount.formatted()) sessions recorded")
          + (performers.isEmpty ? "" : " · " + performers.joined(separator: ", "))
        next.products[index].log(.serviceSold, before: original.quantity, actor: actor,
          detail: detail, saleID: saleID, date: date)
        continue
      }
      if let corrected = corrections[id] {
        // Record the intermediate physical count using the confirmed value,
        // not the post-sale quantity.
        var counted = original
        counted.quantity = corrected; counted.stockNeedsCount = false
        counted.log(.counted, before: original.quantity, actor: actor,
          detail: "Count before sale", saleID: saleID, date: date)
        next.products[index].activity = counted.activity
      }
      next.products[index].log(pending ? .pending : .sold,
        before: corrections[id] ?? original.quantity, actor: actor,
        detail: "Sold \(amount.formatted()) \(original.unit)", saleID: saleID, date: date)
    }
    next.resolveStockFlags(for: Set(corrections.keys))
    self = next; items = prepared
    return true
  }
}

extension BusinessBook {
  // Credit repayments are ledger changes, not sales or inventory movements.
  @discardableResult mutating func repayCreditCash(saleIDs: [UUID], amount: Int,
    date: Date = Date()) -> Bool {
    guard amount > 0, !saleIDs.isEmpty, Set(saleIDs).count == saleIDs.count else { return false }
    var next = self
    var left = amount
    for id in saleIDs where left > 0 {
      guard let index = next.sales.firstIndex(where: { $0.id == id && $0.payment == "Credit" }),
        next.sales[index].balanceDue > 0 else { return false }
      let applied = min(left, next.sales[index].balanceDue)
      next.sales[index].paid += applied
      next.sales[index].paymentReceipts = (next.sales[index].paymentReceipts ?? [])
        + [SalePaymentReceipt(amount: applied, date: date, method: "Cash")]
      left -= applied
    }
    guard left == 0 else { return false }
    self = next
    return true
  }
}

