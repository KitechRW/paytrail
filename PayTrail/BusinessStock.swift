import SwiftUI
import UIKit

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

enum BusinessRoute: Hashable {
  case sale(UUID)
  case product(UUID)
}
enum BusinessModal: Hashable {
  case sale
  case newProduct(String, Bool)
  case editProduct(UUID)
  case stock(UUID, BusinessStockMode)
  case bulk
}

// Deliberately lives inside BusinessWorkspace, not over Root's persistent menu.
struct BusinessModalCard<Content: View>: View {
  let content: Content
  init(@ViewBuilder content: () -> Content) { self.content = content() }
  var body: some View {
    GeometryReader { geometry in
      ZStack {
        Rectangle().fill(.black.opacity(0.20)).accessibilityHidden(true)
        content
          .frame(width: max(1, min(geometry.size.width - 28, 520)),
            height: max(1, min(geometry.size.height - (geometry.size.height < 390 ? 12 : 36), 680)))
          .background(Color(uiColor: .systemGroupedBackground))
          .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
              .strokeBorder(.white.opacity(0.18), lineWidth: 1)
          }
          .shadow(color: .black.opacity(0.20), radius: 20, x: 0, y: 8)
          .accessibilityIdentifier("business.modal")
      }
    }
    .transition(.opacity.combined(with: .scale(scale: 0.98)))
  }
}

struct BusinessProductSearch: View {
  @Binding var query: String
  let canAdd: Bool
  var productsOnly = false
  var prompt: String? = nil
  let add: () -> Void
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(prompt ?? (productsOnly ? "Search products" : "Search products or services"), text: $query)
        .textInputAutocapitalization(.words)
        .accessibilityIdentifier("business.product.search")
      if canAdd {
        Button(action: add) {
          Image(systemName: "plus").font(.body.weight(.bold)).foregroundStyle(.white)
            .frame(width: 38, height: 38).background(pine, in: RoundedRectangle(cornerRadius: 11))
        }.buttonStyle(.plain).accessibilityLabel("Add \(query)")
          .accessibilityIdentifier("business.product.inlineAdd")
      } else if !query.isEmpty {
        Button { query = "" } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            .frame(width: 38, height: 38)
        }.buttonStyle(.plain).accessibilityLabel("Clear search")
      }
    }.padding(.horizontal, 10).padding(.vertical, 3)
      .frame(minHeight: 46)
      .background(Color(uiColor: .secondarySystemGroupedBackground),
        in: RoundedRectangle(cornerRadius: 12))
  }
}

struct BusinessProductRow: View {
  let product: ShopProduct
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline) {
        Text(product.name).font(.headline)
        Spacer()
        Text(!product.tracksStock ? money(product.price) : product.stockNeedsCount == true ? "Needs count" :
          "\(product.quantity.formatted()) \(product.unit)")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(product.tracksStock && product.stockNeedsCount == true ? Color.orange : Color.primary)
      }
      if product.tracksStock {
        Text("Cost \(money(product.cost)) · Sell \(money(product.price))")
          .font(.subheadline).foregroundStyle(.secondary)
      } else {
        Label(product.durationMinutes.map { "\($0) min" } ?? "Service", systemImage: "sparkles")
          .font(.caption).foregroundStyle(.secondary)
      }
      if product.tracksStock && product.quantity <= product.lowStock && product.stockNeedsCount != true {
        Label("Low stock", systemImage: "exclamationmark.circle.fill")
          .font(.caption).foregroundStyle(.orange)
      }
      if let latest = product.latestStockActivity {
        Text("Updated \(latest.date.formatted(date: .abbreviated, time: .shortened)) · \(latest.actorName)")
          .font(.caption2).foregroundStyle(.secondary)
      }
    }.padding(.vertical, 4)
  }
}

struct BusinessProductDetail: View {
  @ObservedObject var store: BusinessStore
  let productID: UUID
  let open: (BusinessModal) -> Void
  var body: some View {
    if let product = store.book.products.first(where: { $0.id == productID }) {
      List {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            Text(product.name).font(.headline).foregroundStyle(.white.opacity(0.88))
            Text(!product.tracksStock ? money(product.price) :
              product.stockNeedsCount == true ? "Needs count" :
              "\(product.quantity.formatted()) \(product.unit)")
              .font(.largeTitle.bold()).foregroundStyle(.white)
              .minimumScaleFactor(0.6)
            if !product.tracksStock {
              Label(product.durationMinutes.map { "\($0) min" } ?? "Service", systemImage: "sparkles")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
            } else if let latest = product.latestStockActivity {
              Text("Last stock update: \(latest.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
              Label(latest.actorName, systemImage: "person.crop.circle")
                .font(.caption.weight(.medium)).foregroundStyle(.white)
            } else {
              Text("No recorded stock activity yet.").font(.caption).foregroundStyle(.white.opacity(0.85))
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 9)
        }.listRowBackground(pine)
        if product.tracksStock && store.book.productsEnabled {
          Section {
            HStack(spacing: 10) {
              detailAction("Receive", icon: "arrow.down.to.line", enabled: product.stockNeedsCount != true) {
                open(.stock(product.id, .receive))
              }
              detailAction("Adjust stock", icon: "checkmark.circle", enabled: true) {
                open(.stock(product.id, .count))
              }
            }
            if product.stockNeedsCount == true {
              Text("Count actual stock before receiving more.").font(.caption).foregroundStyle(.orange)
            }
          }
        }
        Section(product.tracksStock ? "Product details" : "Service details") {
          if product.tracksStock {
            LabeledContent("Unit", value: product.unit)
            LabeledContent("Purchase cost", value: money(product.cost))
            LabeledContent("Low stock alert", value: product.lowStock.formatted())
          } else if let duration = product.durationMinutes {
            LabeledContent("Duration", value: "\(duration) min")
          }
          LabeledContent("Selling price", value: money(product.price))
          Button { open(.editProduct(product.id)) } label: {
            HStack(spacing: 10) {
              Image(systemName: "pencil").foregroundStyle(pine)
                .frame(width: 34, height: 34)
                .background(pine.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
              Text(product.tracksStock ? "Edit product" : "Edit service").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
              Spacer()
              Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
        if !product.tracksStock {
          serviceSales(product)
        }
        Section("Activity") {
          if (product.activity ?? []).isEmpty {
            Text(product.tracksStock ? "New product and stock changes will appear here. Earlier changes were not recorded." : "New service sales and edits will appear here.")
              .font(.subheadline).foregroundStyle(.secondary)
          }
          ForEach((product.activity ?? []).reversed()) { event in
            HStack(alignment: .top, spacing: 12) {
              Image(systemName: event.kind.icon).foregroundStyle(event.needsCount ? Color.orange : pine)
                .frame(width: 30, height: 32)
                .background(pine.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
              VStack(alignment: .leading, spacing: 4) {
                Text(!product.tracksStock && event.kind == .created ? "Service created" :
                  !product.tracksStock && event.kind == .edited ? "Service edited" : event.kind.label)
                  .font(.subheadline.weight(.semibold))
                if event.kind.affectsStock {
                  Text(event.needsCount ? "Recorded stock remains unverified" :
                    "\(event.before.formatted()) → \(event.after.formatted())")
                    .font(.subheadline)
                }
                if !event.detail.isEmpty { Text(event.detail).font(.caption).foregroundStyle(.secondary) }
                Text("\(event.actorName) · \(event.date.formatted(date: .abbreviated, time: .shortened))")
                  .font(.caption2).foregroundStyle(.secondary)
              }
              Spacer(minLength: 0)
              if let id = event.saleID, store.book.sales.contains(where: { $0.id == id }) {
                NavigationLink(value: BusinessRoute.sale(id)) {
                  Image(systemName: "arrow.up.right").font(.caption)
                }.accessibilityLabel("View sale")
              }
            }.padding(.vertical, 4)
          }
        }
      }.navigationTitle(product.typeLabel).navigationBarTitleDisplayMode(.inline)
    } else {
      ContentUnavailableView("Product not found", systemImage: "shippingbox")
    }
  }

  private func serviceSales(_ product: ShopProduct) -> some View {
    let sales = store.book.sales(for: product.id)
    return Section("Service sales") {
      LabeledContent("Recorded revenue", value: money(store.book.revenue(for: product.id)))
      if sales.isEmpty {
        Text("No sales recorded yet.").font(.subheadline).foregroundStyle(.secondary)
      }
      ForEach(sales) { sale in
        NavigationLink(value: BusinessRoute.sale(sale.id)) {
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text(sale.customer).font(.headline)
              Spacer()
              Text(money(store.book.revenue(for: product.id, in: sale))).font(.subheadline.bold())
            }
            let names = Array(Set((sale.items ?? []).filter { $0.productID == product.id }
              .compactMap(\.performerName))).sorted()
            Text(sale.date.formatted(date: .abbreviated, time: .shortened)
              + (names.isEmpty ? "" : " · " + names.joined(separator: ", ")))
              .font(.caption).foregroundStyle(.secondary)
          }.padding(.vertical, 3)
        }
      }
    }
  }

  private func detailAction(_ text: String, icon: String, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        Image(systemName: icon).font(.title3.weight(.semibold))
        Text(text).font(.caption.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
      }.frame(maxWidth: .infinity, minHeight: 60)
        .foregroundStyle(enabled ? pine : Color.secondary)
        .background(pine.opacity(enabled ? 0.12 : 0.04),
          in: RoundedRectangle(cornerRadius: 14))
    }.buttonStyle(.plain).disabled(!enabled)
  }
}

struct BusinessSaleDetail: View {
  @ObservedObject var store: BusinessStore
  let saleID: UUID
  var body: some View {
    if let sale = store.book.sales.first(where: { $0.id == saleID }) {
      List {
        Section {
          VStack(alignment: .leading, spacing: 8) {
            Text(sale.customer).font(.headline).foregroundStyle(.white.opacity(0.9))
            Text(money(sale.total)).font(.largeTitle.bold()).foregroundStyle(.white)
            HStack {
              Text("Paid \(money(sale.paid))")
              Spacer()
              Text("Due \(money(sale.balanceDue))").bold()
            }.font(.subheadline).foregroundStyle(.white)
          }.padding(.vertical, 8)
        }.listRowBackground(pine)
        Section("Sale details") {
          LabeledContent("Date", value: sale.date.formatted(date: .abbreviated, time: .shortened))
          LabeledContent("Recorded by", value: sale.seller.isEmpty ? "Not recorded" : sale.seller)
          LabeledContent("Payment") {
            if sale.payment == "Credit" { BusinessCreditBadge() }
            else { Text(sale.payment).foregroundStyle(.secondary) }
          }
          if let phone = sale.customerPhone, !phone.isEmpty { LabeledContent("Phone", value: phone) }
          if sale.payment == "Credit" {
            NavigationLink("Credit and repayments") {
              if let customer = (store.book.customers ?? []).first(where: { $0.id == sale.customerID }) {
                CustomerCreditHistory(store: store, customer: customer)
              } else {
                CustomerCreditHistory(store: store, legacySaleID: sale.id)
              }
            }
          }
        }
        Section("Items sold") {
          if (sale.items ?? []).isEmpty { Text("Item details were not recorded.").foregroundStyle(.secondary) }
          ForEach(sale.items ?? []) { item in
            VStack(alignment: .leading, spacing: 4) {
              HStack {
                Text(item.productName).font(.headline)
                Spacer()
                if let price = item.unitPrice, let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price) {
                  Text(money(amount)).bold()
                }
              }
              if item.isService == true {
                let sessions = item.quantity == 1 ? "Service" : "\(item.quantity.formatted()) sessions"
                Text(sessions + (item.performerName.map { " · Served by " + $0 } ?? ""))
                  .font(.caption).foregroundStyle(.secondary)
              } else {
                Text("\(item.quantity.formatted()) × \(item.unitPrice.map(money) ?? "Price not recorded")")
                  .font(.caption).foregroundStyle(.secondary)
                if item.stockPending == true { Text("Stock needs count").font(.caption).foregroundStyle(.orange) }
              }
            }
          }
        }
        Section("Payment history") {
          if (sale.paymentReceipts ?? []).isEmpty {
            Text("No separate payment receipts recorded.").font(.subheadline).foregroundStyle(.secondary)
          }
          ForEach(sale.paymentReceipts ?? []) { receipt in
            VStack(alignment: .leading, spacing: 4) {
              HStack { Text(receipt.method ?? "Payment"); Spacer(); Text(money(receipt.amount)).bold() }
              Text(receipt.date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
              if let reference = receipt.reference { Text(reference).font(.caption).foregroundStyle(.secondary) }
              if let transaction = receipt.transactionID { Text(transaction).font(.caption).foregroundStyle(.secondary) }
            }
          }
        }
      }.navigationTitle("Sale").navigationBarTitleDisplayMode(.inline)
    } else {
      ContentUnavailableView("Sale not found", systemImage: "cart")
    }
  }
}

// Shared product field model keeps create and edit validation consistent.
struct BusinessProductDraft {
  var product: ShopProduct
  var price: String
  var cost: String
  var low: String
  var duration: String
  init(product: ShopProduct, new: Bool) {
    self.product = product
    price = new ? "" : String(product.price)
    cost = new ? "" : String(product.cost)
    low = new ? "0" : String(product.lowStock)
    duration = product.durationMinutes.map(String.init) ?? ""
  }
  func validated(against products: [ShopProduct]) -> ShopProduct? {
    var value = product
    value.name = product.name.clean; value.unit = product.unit.clean
    let parsedCost = product.tracksStock ? BusinessSaleMath.parseRWF(cost) : product.cost
    if !product.tracksStock {
      if !duration.clean.isEmpty {
        guard let minutes = Int(duration.clean), (1...1440).contains(minutes) else { return nil }
        value.durationMinutes = minutes
      } else { value.durationMinutes = nil }
      if value.unit.isEmpty { value.unit = "service" }
    } else { value.durationMinutes = nil }
    let parsedLow = product.tracksStock ? Double(low.replacingOccurrences(of: ",", with: ".")) : 0
    guard !value.name.isEmpty, !value.unit.isEmpty, let p = BusinessSaleMath.parseRWF(price), p > 0,
          let c = parsedCost,
          let l = parsedLow, l.isFinite, l >= 0,
          !products.contains(where: { $0.id != value.id &&
            $0.name.localizedCaseInsensitiveCompare(value.name) == .orderedSame })
    else { return nil }
    value.price = p; value.cost = c; value.lowStock = l
    return value
  }
}

struct BusinessProductFields: View {
  @Binding var draft: BusinessProductDraft
  var allowsTypeSelection = false
  var body: some View {
    if allowsTypeSelection {
      Picker("Item type", selection: Binding(
        get: { !draft.product.tracksStock },
        set: { service in
          draft.product.isService = service ? true : nil
          if service && draft.product.unit == "piece" { draft.product.unit = "service" }
          if !service && draft.product.unit == "service" { draft.product.unit = "piece" }
        })) {
        Text("Product").tag(false)
        Text("Service").tag(true)
      }.pickerStyle(.segmented).accessibilityIdentifier("business.product.type")
    }
    TextField(draft.product.tracksStock ? "Product name" : "Service name", text: $draft.product.name).textInputAutocapitalization(.words)
      .accessibilityIdentifier("business.product.name")
    if draft.product.tracksStock {
      LabeledContent("Unit") {
        TextField("piece, bag or kg", text: $draft.product.unit).multilineTextAlignment(.trailing)
      }
    }
    LabeledContent("Selling price · RWF") {
      TextField("Amount", text: $draft.price).keyboardType(.numberPad)
        .multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit()
        .accessibilityIdentifier("business.product.price")
    }
    if draft.product.tracksStock {
      LabeledContent("Purchase cost · RWF") {
        TextField("Amount", text: $draft.cost).keyboardType(.numberPad)
          .multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit()
          .accessibilityIdentifier("business.product.cost")
      }
      LabeledContent("Low stock alert") {
        TextField("0", text: $draft.low).keyboardType(.decimalPad)
          .multilineTextAlignment(.trailing)
      }
    } else {
      LabeledContent("Duration · optional") {
        TextField("Minutes", text: $draft.duration).keyboardType(.numberPad)
          .multilineTextAlignment(.trailing)
          .accessibilityIdentifier("business.service.duration")
      }
    }
  }
}

struct ProductForm: View {
  @ObservedObject var store: BusinessStore
  let close: () -> Void
  let editing: Bool
  let onSaved: ((UUID) -> Void)?
  @State private var draft: BusinessProductDraft
  @State private var actorID: UUID
  init(store: BusinessStore, name: String = "", productID: UUID? = nil, service: Bool = false,
       close: @escaping () -> Void, onSaved: ((UUID) -> Void)? = nil) {
    self.store = store; self.close = close; self.onSaved = onSaved
    let isEditing = productID != nil
    editing = isEditing
    let product = store.book.products.first(where: { $0.id == productID }) ?? ShopProduct(name: name,
      unit: service ? "service" : "piece", isService: service ? true : nil)
    _draft = State(initialValue: BusinessProductDraft(product: product, new: !isEditing))
    _actorID = State(initialValue: store.book.defaultTeamMemberID)
  }
  var body: some View {
    NavigationStack {
      Form {
        Section(editing ? draft.product.typeLabel : "Item") {
          BusinessProductFields(draft: $draft, allowsTypeSelection: false)
        }
        Section("Activity") { actorPicker }
        if !editing {
          Section { Text(draft.product.tracksStock ? "New products start with zero on hand. Receive or adjust stock on the product page." : "Services can be sold immediately without stock.")
            .font(.caption).foregroundStyle(.secondary) }
        }
      }
      .navigationTitle(editing ? "Edit \(draft.product.typeLabel.lowercased())" : "New \(draft.product.typeLabel.lowercased())").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: close) }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer(); Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton(editing ? "Save changes" : "Create \(draft.product.typeLabel.lowercased())", enabled: draft.validated(against: store.book.products) != nil) { save() }
      }
    }
  }
  private var actorPicker: some View {
    Picker("Updated by", selection: $actorID) {
      ForEach(store.book.teamMembers) { Text($0.name).tag($0.id) }
    }
  }
  private func save() {
    guard let value = draft.validated(against: store.book.products),
      let actor = store.book.teamMembers.first(where: { $0.id == actorID }) else { return }
    var next = store.book
    guard next.saveProduct(value, actor: actor, editing: editing) else { return }
    if store.save(next) {
      close()
      onSaved?(value.id)
    }
  }
}

private struct BusinessStockDraftLine: Identifiable {
  var id: UUID { productID }
  let productID: UUID
  var quantity: String = ""
}

struct BusinessStockForm: View {
  @ObservedObject var store: BusinessStore
  let productID: UUID?
  let close: () -> Void
  private let mode: BusinessStockMode
  @State private var reason: BusinessAdjustmentReason? = nil
  @State private var note = ""
  @State private var lines: [BusinessStockDraftLine]
  @State private var actorID: UUID
  @State private var query = ""
  @State private var staged = [ShopProduct]()
  @State private var adding = false
  @State private var draft = BusinessProductDraft(product: ShopProduct(), new: true)

  init(store: BusinessStore, productID: UUID? = nil, initialMode: BusinessStockMode = .receive,
       close: @escaping () -> Void) {
    self.store = store; self.productID = productID; self.close = close
    self.mode = productID == nil ? .receive : initialMode
    _lines = State(initialValue: productID.map { [BusinessStockDraftLine(productID: $0)] } ?? [])
    _actorID = State(initialValue: store.book.defaultTeamMemberID)
  }
  private var products: [ShopProduct] { store.book.products + staged }
  private var matches: [ShopProduct] {
    products.filter { $0.tracksStock && (query.clean.isEmpty || $0.name.localizedCaseInsensitiveContains(query.clean)) }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
  private var serviceMatches: Bool {
    !query.clean.isEmpty && products.contains { !$0.tracksStock && $0.name.localizedCaseInsensitiveContains(query.clean) }
  }
  private func product(_ id: UUID) -> ShopProduct? { products.first(where: { $0.id == id && $0.tracksStock }) }
  private func amount(_ line: BusinessStockDraftLine) -> Double? {
    guard let amount = Double(line.quantity.replacingOccurrences(of: ",", with: ".")),
      amount.isFinite, amount >= 0, let selected = product(line.productID) else { return nil }
    if mode == .receive && (amount <= 0 || selected.stockNeedsCount == true || !(selected.quantity + amount).isFinite) { return nil }
    return amount
  }
  private var valid: Bool {
    !lines.isEmpty && lines.allSatisfy { amount($0) != nil }
      && store.book.teamMembers.contains(where: { $0.id == actorID })
      && !adding
      && (mode == .receive || reason?.detail(note: note) != nil)
  }
  var body: some View {
    NavigationStack {
      Form {
        if productID == nil {
          bulkSelectionSection
          if adding { creationSection }
        }
        quantitiesSection
        if mode == .count { adjustmentReasonSection }
        actorSection
      }
      .navigationTitle(productID == nil ? "Bulk stock receive" : mode.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: close) }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton(productID == nil ? "Receive stock" : (mode == .receive ? mode.title : "Save adjustment"),
          enabled: valid, action: save)
      }
    }
  }

  private var bulkSelectionSection: some View {
    Section {
      BusinessProductSearch(query: $query,
        canAdd: !query.clean.isEmpty && matches.isEmpty && !serviceMatches && !adding, productsOnly: true) {
        draft = BusinessProductDraft(product: ShopProduct(name: query.clean), new: true)
        adding = true
      }
      ForEach(Array(matches.prefix(8))) { item in
        matchRow(item)
      }
      if !query.clean.isEmpty && matches.isEmpty && !adding {
        Text(serviceMatches ? "Services do not have stock." : "No matching product. Tap + to add it.")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private func matchRow(_ item: ShopProduct) -> some View {
    let selected = lines.contains(where: { $0.productID == item.id })
    return Button { select(item) } label: {
      HStack {
        Text(item.name).foregroundStyle(.primary)
        Spacer()
        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle.fill")
          .foregroundStyle(pine)
      }
    }.buttonStyle(.plain).disabled(selected)
  }

  private var creationSection: some View {
    Section("New product") {
      BusinessProductFields(draft: $draft)
      HStack {
        Button("Cancel") { adding = false }.buttonStyle(.borderless)
        Spacer()
        Button("Add to batch") {
          if let value = draft.validated(against: products) {
            staged.append(value)
            select(value)
            adding = false
          }
        }.buttonStyle(.borderless).fontWeight(.semibold)
          .disabled(draft.validated(against: products) == nil)
      }
    }
  }

  private var quantitiesSection: some View {
    Section {
      if lines.isEmpty {
        Text("Search for products to add to the batch.").foregroundStyle(.secondary)
      }
      ForEach($lines) { $line in
        if let selected = product(line.productID) {
          quantityRow(line: $line, selected: selected)
        }
      }
    } header: {
      Text(mode == .receive ? "Quantities received" : "Actual quantity on hand")
    } footer: {
      Text(mode == .receive ? "Add received quantities to recorded stock." :
        "Enter the actual remaining quantity, not the difference. Earlier pending sales will not be deducted again.")
    }
  }

  private func quantityRow(line: Binding<BusinessStockDraftLine>, selected: ShopProduct) -> some View {
    let current = line.wrappedValue
    let needsCount = selected.stockNeedsCount == true
    let status = needsCount ? "Needs physical count" :
      "On hand: \(selected.quantity.formatted()) \(selected.unit)"
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(selected.name).font(.headline)
        Spacer()
        if productID == nil {
          Button(role: .destructive) { remove(current.productID) } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain).accessibilityLabel("Remove \(selected.name)")
        }
      }
      Text(status).font(.caption).foregroundStyle(needsCount ? Color.orange : Color.secondary)
      LabeledContent(mode == .receive ? "Receive" : "On hand now") {
        TextField("0", text: line.quantity).keyboardType(.decimalPad)
          .multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit()
          .accessibilityIdentifier("business.stock.quantity")
      }
      if let value = amount(current) {
        let result = mode == .receive ? selected.quantity + value : value
        Text("After update: \(result.formatted()) \(selected.unit)")
          .font(.caption.weight(.medium)).foregroundStyle(pine)
      } else if mode == .receive && needsCount {
        Text("Count this product before receiving stock.").font(.caption).foregroundStyle(.orange)
      }
    }.padding(.vertical, 4)
  }

  private var adjustmentReasonSection: some View {
    Section {
      Picker("Reason", selection: $reason) {
        Text("Select reason").tag(Optional<BusinessAdjustmentReason>.none)
        ForEach(BusinessAdjustmentReason.allCases, id: \.self) { item in
          Text(item.rawValue).tag(Optional(item))
        }
      }.accessibilityIdentifier("business.stock.adjustmentReason")
      TextField(reason == .other ? "Details (required)" : "Details (optional)", text: $note)
        .accessibilityIdentifier("business.stock.adjustmentNote")
    } header: {
      Text("Adjustment reason")
    } footer: {
      Text("This reason will appear in the product's activity history.")
    }
  }

  private var actorSection: some View {
    Section("Activity") {
      Picker("Updated by", selection: $actorID) {
        ForEach(store.book.teamMembers) { Text($0.name).tag($0.id) }
      }
    }
  }
  private func select(_ item: ShopProduct) {
    guard item.tracksStock, !lines.contains(where: { $0.productID == item.id }) else { return }
    lines.append(BusinessStockDraftLine(productID: item.id)); query = ""
  }
  private func remove(_ id: UUID) {
    lines.removeAll { $0.productID == id }; staged.removeAll { $0.id == id }
  }
  private func save() {
    guard valid, let actor = store.book.teamMembers.first(where: { $0.id == actorID }) else { return }
    let inputs = lines.compactMap { line in amount(line).map { BusinessStockInput(productID: line.productID, quantity: $0) } }
    var next = store.book
    guard inputs.count == lines.count, next.applyStockBatch(inputs, mode: mode,
      stagedProducts: staged, actor: actor, reason: reason, note: note) else { return }
    if store.save(next) { close() }
  }
}
