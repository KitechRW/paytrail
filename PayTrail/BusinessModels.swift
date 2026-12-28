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
  var archivedAt: Date? = nil
  var isArchived: Bool { archivedAt != nil }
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
  var cancellation: ShopSaleCancellation? = nil
  var edits: [ShopSaleEdit]? = nil
  var staffReportReference: String? = nil

  var isCancelled: Bool { cancellation != nil }
  // Only sales awaiting payment may change. A successful or partial payment is immutable.
  var canEdit: Bool {
    !isCancelled && total > 0 && paid == 0 && (paymentReceipts ?? []).isEmpty &&
      (payment == "Credit" || payment == "MTN MoMo")
  }
  var balanceDue: Int { isCancelled ? 0 : max(0, total - paid) }
  var paymentStatus: BusinessPaymentStatus { balanceDue == 0 ? .paid : paid > 0 ? .partial : .unpaid }
}

struct ShopSaleCancellation: Codable, Equatable {
  let date: Date
  let actorID: UUID
  let actorName: String
  let reason: String
}

struct ShopSaleEdit: Codable, Identifiable, Equatable {
  var id = UUID()
  let date: Date
  let actorID: UUID
  let actorName: String
  let detail: String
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
  // A sale-time purchase cost snapshot, never recalculated from the current catalog.
  // Nil means the historical product cost was unknown. Services have no inventory COGS.
  var purchaseUnitCost: Int? = nil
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
  // Legacy encrypted or local Business records decode without expenses.
  var expenses: [ShopExpense]? = nil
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
  var inventoryProducts: [ShopProduct] { products.filter { $0.tracksStock && !$0.isArchived } }
  var services: [ShopProduct] { products.filter { !$0.tracksStock && !$0.isArchived } }
  var productsEnabled: Bool { sellsProducts ?? !inventoryProducts.isEmpty }
  var servicesEnabled: Bool { sellsServices ?? !services.isEmpty }
  var enabledCatalogItems: [ShopProduct] { products.filter { !$0.isArchived && ($0.tracksStock ? productsEnabled : servicesEnabled) } }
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
    !item.isArchived && (item.tracksStock ? sellsProducts != false : sellsServices != false)
  }
  func isUnlinkedCredit(_ sale: ShopSale) -> Bool {
    !sale.isCancelled && sale.payment == "Credit" && !(customers ?? []).contains { $0.id == sale.customerID }
  }
  func sales(for itemID: UUID) -> [ShopSale] {
    sales.filter { sale in !sale.isCancelled && (sale.items ?? []).contains { $0.productID == itemID } }
      .sorted { $0.date > $1.date }
  }
  func revenue(for itemID: UUID, in sale: ShopSale) -> Int {
    guard !sale.isCancelled else { return 0 }
    return (sale.items ?? []).filter { $0.productID == itemID }.reduce(0) { total, item in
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

  func saleHistory(in timeline: Filters, now: Date = Date()) -> [ShopSale] {
    sales.filter { timeline.includesBusinessDate($0.date, now: now) }.sorted { $0.date > $1.date }
  }
  func sales(in timeline: Filters, now: Date = Date()) -> [ShopSale] {
    saleHistory(in: timeline, now: now).filter { !$0.isCancelled }
  }
  func salesTotal(in timeline: Filters, now: Date = Date()) -> Int {
    sales(in: timeline, now: now).reduce(0) { $0 + $1.total }
  }
  // Repayments count when actually received, even if the sale is from an earlier period.
  func collected(in timeline: Filters, now: Date = Date()) -> Int {
    sales.reduce(0) { result, sale in
      guard !sale.isCancelled else { return result }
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
  func hasStaffReportReference(_ reference: String) -> Bool {
    let canonical = reference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return !canonical.isEmpty && sales.contains {
      $0.staffReportReference?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == canonical
    }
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
      guard !sales[saleIndex].isCancelled, var items = sales[saleIndex].items else { continue }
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
        products.contains(where: { $0.id == id && !$0.isArchived }) else { return false }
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
    case created, edited, received, counted, sold, pending, serviceSold, archived, reactivated, saleCancelled, serviceCancelled
    var label: String {
      switch self {
      case .created: return "Product created"
      case .edited: return "Product edited"
      case .received: return "Stock received"
      case .counted: return "Stock adjusted"
      case .sold: return "Sale recorded"
      case .serviceSold: return "Service sold"
      case .pending: return "Stock needs count"
      case .archived: return "Item archived"
      case .reactivated: return "Item reactivated"
      case .saleCancelled: return "Sale cancelled"
      case .serviceCancelled: return "Service sale cancelled"
      }
    }
    var affectsStock: Bool { self != .created && self != .edited && self != .serviceSold && self != .archived && self != .reactivated && self != .serviceCancelled }
    var icon: String {
      switch self {
      case .created: return "plus.circle.fill"
      case .edited: return "pencil.circle.fill"
      case .received: return "arrow.down.circle.fill"
      case .counted: return "checkmark.circle.fill"
      case .sold: return "cart.fill"
      case .serviceSold: return "checkmark.seal.fill"
      case .pending: return "exclamationmark.circle.fill"
      case .archived: return "archivebox.fill"
      case .reactivated: return "arrow.uturn.backward.circle.fill"
      case .saleCancelled, .serviceCancelled: return "arrow.uturn.backward.circle.fill"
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
      guard !old.isArchived, old.tracksStock == value.tracksStock,
        (old.quantity == 0 && !removalPreservesHistory(old)) || old.unit == value.unit else { return false }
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
        next.products[index].tracksStock, !next.products[index].isArchived else { return false }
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
    actor: ShopTeamMember, saleID: UUID, snapshotPurchaseCost: Bool = true) -> Bool {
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
    // Zero in older catalogs means no known purchase cost. A delayed report
    // cannot use today's catalog cost as its historical cost without evidence.
    for index in prepared.indices {
      let product = before.first { $0.id == prepared[index].productID }
      if snapshotPurchaseCost, let product, product.tracksStock, product.cost > 0,
         BusinessSaleMath.amount(quantity: prepared[index].quantity, price: product.cost) != nil {
        prepared[index].purchaseUnitCost = product.cost
      } else {
        prepared[index].purchaseUnitCost = nil
      }
    }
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
      guard let index = next.sales.firstIndex(where: { $0.id == id && !$0.isCancelled && $0.payment == "Credit" }),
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



extension BusinessBook {
  // A stocked product cannot silently disappear. Historical items retain their
  // stable ID and all stock/activity/sale history, but no longer appear for sale.
  func productRemovalBlock(_ product: ShopProduct) -> String? {
    if product.isArchived { return "This item is already archived." }
    if sales.contains(where: { $0.canEdit && ($0.items ?? []).contains { $0.productID == product.id } }) {
      return "An unpaid sale uses this item. Resolve that sale before removing it."
    }
    if product.tracksStock && (product.quantity != 0 || product.stockNeedsCount == true) {
      return "Confirm and adjust stock to zero before removing this product."
    }
    return nil
  }

  func removalPreservesHistory(_ product: ShopProduct) -> Bool {
    sales.contains { sale in (sale.items ?? []).contains { $0.productID == product.id } } ||
      (product.activity ?? []).contains { $0.kind.affectsStock || $0.saleID != nil }
  }

  @discardableResult mutating func removeCatalogItem(_ id: UUID,
    actor: ShopTeamMember, date: Date = Date()) -> Bool {
    guard let index = products.firstIndex(where: { $0.id == id }),
      productRemovalBlock(products[index]) == nil else { return false }
    // Keep activation independent of removing the last item in a legacy shop.
    let hadProducts = productsEnabled, hadServices = servicesEnabled
    if removalPreservesHistory(products[index]) {
      let before = products[index].quantity
      products[index].archivedAt = date
      products[index].log(.archived, before: before, actor: actor,
        detail: "Removed from active catalog", date: date)
    } else {
      products.remove(at: index)
    }
    sellsProducts = hadProducts; sellsServices = hadServices
    return true
  }

  @discardableResult mutating func restoreCatalogItem(_ id: UUID,
    actor: ShopTeamMember, date: Date = Date()) -> Bool {
    guard let index = products.firstIndex(where: { $0.id == id && $0.isArchived }) else { return false }
    var item = products[index]
    item.archivedAt = nil
    guard !products.contains(where: { $0.id != id && !$0.isArchived &&
      $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame }) else { return false }
    item.log(.reactivated, before: item.quantity, actor: actor,
      detail: "Restored to catalog", date: date)
    // Explicitly activate this item type because a catalog restore is intentional.
    setCatalogEnabled(true, service: !item.tracksStock)
    products[index] = item
    return true
  }

  // Use the original sale-linked stock audit, never today's item stockPending
  // flag (a later count may clear that flag even when no stock was deducted).
  // An authoritative physical count after the sale supersedes its movement.
  private func cancellationPlan(_ sale: ShopSale) -> [UUID: Double]? {
    guard sale.canEdit, let items = sale.items, !items.isEmpty else { return nil }
    var restored = [UUID: Double]()
    var grouped = [UUID: [ShopSaleItem]]()
    for item in items {
      guard let id = item.productID, item.quantity.isFinite, item.quantity > 0 else { return nil }
      grouped[id, default: []].append(item)
    }
    for (id, lines) in grouped {
      guard let product = products.first(where: { $0.id == id }), !product.isArchived else { return nil }
      let amount = lines.reduce(0.0) { $0 + $1.quantity }
      guard amount.isFinite else { return nil }
      let history = product.activity ?? []
      let movementIndices = history.indices.filter { index in
        let event = history[index]
        return event.saleID == sale.id &&
          (event.kind == .sold || event.kind == .pending || event.kind == .serviceSold)
      }
      guard movementIndices.count == 1, let position = movementIndices.first else { return nil }
      let event = history[position]
      if !product.tracksStock {
        guard event.kind == .serviceSold else { return nil }
        restored[id] = 0
      } else {
        guard !history.dropFirst(position + 1).contains(where: { $0.kind == .counted }) else { return nil }
        if event.kind == .sold {
          let deduction = event.before - event.after
          guard deduction >= 0, abs(deduction - amount) <= max(1e-9, amount * 1e-9),
            (product.quantity + deduction).isFinite else { return nil }
          restored[id] = deduction
        } else if event.kind == .pending {
          guard event.before == event.after else { return nil }
          restored[id] = 0
        } else { return nil }
      }
    }
    return restored
  }

  func cancellationBlock(_ sale: ShopSale) -> String? {
    if sale.isCancelled { return "This sale is cancelled." }
    if !sale.canEdit { return "Paid, partially paid and successful sales cannot be cancelled." }
    if cancellationPlan(sale) == nil {
      return "Stock history cannot safely be reversed. A later stock count or missing legacy activity may require reconciliation first."
    }
    return nil
  }

  @discardableResult mutating func cancelSale(_ id: UUID, reason: String,
    actor: ShopTeamMember, date: Date = Date()) -> Bool {
    let detail = reason.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !detail.isEmpty, let index = sales.firstIndex(where: { $0.id == id }),
      let restore = cancellationPlan(sales[index]) else { return false }
    var next = self
    for (productID, amount) in restore {
      guard let p = next.products.firstIndex(where: { $0.id == productID }) else { return false }
      let before = next.products[p].quantity
      next.products[p].quantity += amount
      let kind: ShopProductActivity.Kind = next.products[p].tracksStock ? .saleCancelled : .serviceCancelled
      next.products[p].log(kind,
        before: before, actor: actor, detail: detail, saleID: id, date: date)
    }
    // If stock was already unverified, leave that independent warning intact.
    next.sales[index].cancellation = ShopSaleCancellation(date: date, actorID: actor.id,
      actorName: actor.name, reason: detail)
    self = next
    return true
  }

  // Edit only sale metadata before successful payment; snapshot financial
  // and item details, payment references, stock movements, and original identity.
  @discardableResult mutating func editUnpaidSale(_ id: UUID, saleDate: Date,
    customer: String, phone: String, recordedBy: String,
    actor: ShopTeamMember, date: Date = Date()) -> Bool {
    let name = customer.trimmingCharacters(in: .whitespacesAndNewlines)
    let number = phone.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, saleDate <= date, saleDate.timeIntervalSince1970.isFinite,
      let index = sales.firstIndex(where: { $0.id == id }), sales[index].canEdit else { return false }
    let old = sales[index]
    guard old.payment != "Credit" || name.localizedCaseInsensitiveCompare("Walk-in") != .orderedSame else { return false }
    var next = self
    var sale = old
    var changes = [String]()
    if old.date != saleDate { changes.append("Date: \(old.date.formatted()) → \(saleDate.formatted())") }
    if old.customer != name { changes.append("Customer: \(old.customer) → \(name)") }
    if (old.customerPhone ?? "") != number { changes.append("Customer phone updated") }
    if old.seller != recordedBy { changes.append("Recorded by: \(old.seller) → \(recordedBy)") }
    guard !changes.isEmpty else { return true }
    sale.date = saleDate; sale.customer = name
    sale.customerPhone = number.isEmpty ? nil : number
    sale.seller = recordedBy
    if old.customer != name || (old.customerPhone ?? "") != number {
      // Never mutate a shared customer record or merge an ambiguous name.
      let matches = (next.customers ?? []).filter {
        !number.isEmpty && $0.name == name && $0.phone == number
      }
      if matches.count == 1 { sale.customerID = matches[0].id }
      else if old.payment == "Credit" {
        let new = ShopCustomer(name: name, phone: number)
        next.customers = (next.customers ?? []) + [new]
        sale.customerID = new.id
      } else { sale.customerID = nil }
    }
    sale.edits = (old.edits ?? []) + [ShopSaleEdit(date: date, actorID: actor.id,
      actorName: actor.name, detail: changes.joined(separator: " · "))]
    next.sales[index] = sale
    self = next
    return true
  }
}


extension BusinessBook {
  static func validStaffReportReference(_ reference: String) -> Bool {
    let value = reference.trimmingCharacters(in: .whitespacesAndNewlines)
    return !value.isEmpty && value.utf8.count <= 80 &&
      value.utf8.allSatisfy { byte in
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) ||
          [UInt8(45), 95, 46, 58, 47].contains(byte)
      }
  }
  // Validate identity and accounting before touching inventory. Legacy reports
  // without a reference are reviewed separately in the capture flow.
  @discardableResult mutating func recordStaffSale(_ sale: ShopSale,
    stagedProducts: [ShopProduct], corrections: [UUID: Double], actor: ShopTeamMember) -> Bool {
    guard !sale.isCancelled, !sales.contains(where: { $0.id == sale.id }),
      let input = sale.items, BusinessSaleMath.total(input) == sale.total,
      sale.date.timeIntervalSince1970.isFinite, (sale.paymentReceipts ?? []).isEmpty
    else { return false }
    if let reference = sale.staffReportReference {
      guard Self.validStaffReportReference(reference), !hasStaffReportReference(reference) else { return false }
    }
    switch sale.payment {
    case "Cash": guard sale.paid == sale.total else { return false }
    case "Credit", "MTN MoMo": guard sale.paid == 0 else { return false }
    default: return false
    }
    var next = self
    var prepared = input
    guard next.recordSaleStock(&prepared, stagedProducts: stagedProducts, corrections: corrections,
      actor: actor, saleID: sale.id,
      snapshotPurchaseCost: Calendar.current.isDateInToday(sale.date)) else { return false }
    var accepted = sale
    accepted.items = prepared
    accepted.staffReportReference = sale.staffReportReference?.trimmingCharacters(in: .whitespacesAndNewlines)
    next.sales.append(accepted)
    self = next
    return true
  }
}

enum ShopExpenseCategory: String, Codable, CaseIterable, Hashable {
  case inventory = "Inventory purchase"
  case salaries = "Salaries"
  case commission = "Commission"
  case rent = "Rent"
  case utilities = "Utilities"
  case supplies = "Supplies"
  case transport = "Transport"
  case marketing = "Marketing"
  case maintenance = "Maintenance"
  case fees = "Fees"
  case other = "Other"

  var isInventory: Bool { self == .inventory }
}

enum ShopExpensePayment: String, Codable, CaseIterable, Hashable {
  case cash = "Cash"
  case momo = "MTN MoMo"
  case bank = "Bank"
  case other = "Other"
}

struct ShopExpenseDetails: Codable, Equatable {
  var date = Date()
  var amount = 0
  var category: ShopExpenseCategory = .other
  var payee = ""
  var payment: ShopExpensePayment = .cash
  var recorderID: UUID? = nil
  var recordedBy = ""
  var note = ""

  var valid: Bool {
    date.timeIntervalSince1970.isFinite && abs(date.timeIntervalSince1970) < 253_402_300_800
      && amount > 0 && !payee.clean.isEmpty && payee.count <= 160
      && !recordedBy.clean.isEmpty && recordedBy.count <= 160 && note.count <= 2000
  }
}

struct ShopExpenseRevision: Codable, Identifiable, Equatable {
  var id = UUID()
  let date: Date
  let actorID: UUID
  let actorName: String
  let previous: ShopExpenseDetails
  let receiptAdded: Bool
}

struct ShopExpenseVoid: Codable, Equatable {
  let date: Date
  let actorID: UUID
  let actorName: String
  let reason: String
}

struct ShopExpense: Codable, Identifiable, Equatable {
  var id = UUID()
  var details: ShopExpenseDetails
  var createdAt = Date()
  var receipt: Data? = nil
  var revisions: [ShopExpenseRevision]? = nil
  var voided: ShopExpenseVoid? = nil

  var isVoided: Bool { voided != nil }
  var date: Date { details.date }
  var amount: Int { details.amount }
  var valid: Bool {
    func validDate(_ date: Date) -> Bool {
      date.timeIntervalSince1970.isFinite && abs(date.timeIntervalSince1970) < 253_402_300_800
    }
    let history = revisions ?? []
    guard details.valid, validDate(createdAt), (receipt?.count ?? 0) <= 2_000_000,
      Set(history.map(\.id)).count == history.count,
      history.allSatisfy({ validDate($0.date) && !$0.actorName.clean.isEmpty && $0.previous.valid })
    else { return false }
    if let voided {
      return validDate(voided.date) && !voided.actorName.clean.isEmpty && !voided.reason.clean.isEmpty
        && voided.reason.count <= 500
    }
    return true
  }
}

extension BusinessBook {
  func expenseHistory(in period: Filters, now: Date = Date()) -> [ShopExpense] {
    (expenses ?? []).filter { period.includesBusinessDate($0.date, now: now) }
      .sorted { $0.date > $1.date }
  }

  func expenses(in period: Filters, now: Date = Date()) -> [ShopExpense] {
    expenseHistory(in: period, now: now).filter { !$0.isVoided }
  }

  // All expense revisions and voids retain the original record and receipt.
  // Never use these operations to change stock, payment receipts or sales.
  var validExpenseRecords: Bool {
    let records = expenses ?? []
    guard Set(records.map(\.id)).count == records.count,
      records.allSatisfy(\.valid) else { return false }
    var total = 0
    for expense in records {
      guard expense.amount <= Int.max - total else { return false }
      total += expense.amount
    }
    return true
  }

  @discardableResult mutating func addExpense(_ details: ShopExpenseDetails,
    receipt: Data?, actor: ShopTeamMember, now: Date = Date()) -> Bool {
    guard teamMembers.contains(where: { $0.id == actor.id }),
      details.recorderID == actor.id, details.recordedBy == actor.name,
      details.date <= now, details.valid else { return false }
    var next = self
    next.expenses = (next.expenses ?? []) + [ShopExpense(details: details, createdAt: now, receipt: receipt)]
    guard next.validExpenseRecords else { return false }
    self = next
    return true
  }

  @discardableResult mutating func editExpense(_ id: UUID, details: ShopExpenseDetails,
    receipt: Data?, actor: ShopTeamMember, now: Date = Date()) -> Bool {
    guard var records = expenses, let index = records.firstIndex(where: { $0.id == id }),
      !records[index].isVoided, teamMembers.contains(where: { $0.id == actor.id }),
      details.date <= now, details.valid else { return false }
    let old = records[index]
    let sameRecorder = details.recorderID == old.details.recorderID && details.recordedBy == old.details.recordedBy
    guard sameRecorder || teamMembers.contains(where: { $0.id == details.recorderID && $0.name == details.recordedBy }),
      old.receipt == nil || receipt == old.receipt else { return false }
    if details == old.details && receipt == old.receipt { return true }
    let event = ShopExpenseRevision(date: now, actorID: actor.id, actorName: actor.name,
      previous: old.details, receiptAdded: old.receipt == nil && receipt != nil)
    records[index].details = details
    records[index].receipt = receipt
    records[index].revisions = (old.revisions ?? []) + [event]
    var next = self; next.expenses = records
    guard next.validExpenseRecords else { return false }
    self = next
    return true
  }

  @discardableResult mutating func voidExpense(_ id: UUID, reason: String,
    actor: ShopTeamMember, now: Date = Date()) -> Bool {
    guard var records = expenses, let index = records.firstIndex(where: { $0.id == id }),
      !records[index].isVoided, teamMembers.contains(where: { $0.id == actor.id }),
      !reason.clean.isEmpty, reason.clean.count <= 500 else { return false }
    records[index].voided = ShopExpenseVoid(date: now, actorID: actor.id,
      actorName: actor.name, reason: reason.clean)
    var next = self; next.expenses = records
    guard next.validExpenseRecords else { return false }
    self = next
    return true
  }
}
