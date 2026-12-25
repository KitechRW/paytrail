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
}

struct ShopSaleItem: Codable, Identifiable, Equatable {
  var id = UUID()
  var productID: UUID?
  var productName = ""
  var quantity = 1.0
  var unitPrice: Int?
  var stockPending: Bool? = nil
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
  var salesToday: Int { sales.filter { Calendar.current.isDateInToday($0.date) }.reduce(0) { $0 + $1.total } }
  var lowStock: [ShopProduct] { products.filter { $0.quantity <= $0.lowStock } }
  var stockToCount: [ShopProduct] { products.filter { $0.stockNeedsCount == true } }
  var recentCustomers: [ShopCustomer] {
    (customers ?? []).sorted { left, right in
      let leftDate = sales.filter { $0.customerID == left.id }.map(\.date).max() ?? .distantPast
      let rightDate = sales.filter { $0.customerID == right.id }.map(\.date).max() ?? .distantPast
      return leftDate > rightDate
    }
  }
  var creditDue: Int { sales.filter { $0.payment == "Credit" }.reduce(0) { $0 + $1.balanceDue } }
  var collectedToday: Int {
    sales.reduce(0) { result, sale in
      let initial = sale.paid - (sale.paymentReceipts ?? []).reduce(0) { $0 + $1.amount }
      let initialToday = Calendar.current.isDateInToday(sale.date) ? max(0, initial) : 0
      let later = (sale.paymentReceipts ?? []).filter { Calendar.current.isDateInToday($0.date) }
        .reduce(0) { $0 + $1.amount }
      return result + initialToday + later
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
      guard var items = sales[saleIndex].items else { continue }
      for itemIndex in items.indices where items[itemIndex].productID.map(ids.contains) == true {
        items[itemIndex].stockPending = false
      }
      sales[saleIndex].items = items
    }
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
    for (id, count) in quantities {
      guard count.isFinite, let index = products.firstIndex(where: { $0.id == id }) else { return false }
      if let corrected = correctedBeforeSale[id] {
        guard corrected.isFinite, corrected >= count else { return false }
        products[index].quantity = corrected
        products[index].stockNeedsCount = false
      }
      let pending = products[index].stockNeedsCount == true || products[index].quantity < count
      if pending { products[index].stockNeedsCount = true }
      else { products[index].quantity -= count }
      for itemIndex in items.indices where items[itemIndex].productID == id {
        items[itemIndex].stockPending = pending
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
  @AppStorage("paytrailWorkspace") private var workspace = "Personal"
  @State private var showingProduct = false
  @State private var showingStock = false
  @State private var showingSale = false
  @State private var countProduct: ShopProduct?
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
          store.save(next)
        }.buttonStyle(.borderedProminent).tint(pine)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(uiColor: .systemGroupedBackground))
    } else {
      NavigationStack {
        Group {
        if tab == 0 { overview }
        else if tab == 1 { salesList }
        else if tab == 3 { stockList }
        else { businessSettings }
        }
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(tab == 0 ? "Business" : ["", "Sales", "", "Products", "Settings"][tab])
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingProduct) { ProductForm(store: store) }
        .sheet(isPresented: $showingStock) { StockForm(store: store) }
        .sheet(isPresented: $showingSale) { SaleForm(store: store) }
        .sheet(item: $countProduct) { product in
          StockCountForm(store: store, productID: product.id)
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
          if selected == 2 {
            showingSale = true
            tab = 0
          }
        }
        .alert("Business", isPresented: Binding(
          get: { store.error != nil || capture.issue != nil },
          set: { if !$0 { store.error = nil; capture.issue = nil } })) {
          Button("OK") { store.error = nil; capture.issue = nil }
        } message: { Text(store.error ?? capture.issue ?? "") }
      }
    }
  }

  private var overview: some View {
        List {
          Section {
            VStack(alignment: .leading, spacing: 10) {
              Text(store.book.shopName).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
              HStack(alignment: .firstTextBaseline) {
                Text("Sales today").font(.subheadline).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(money(store.book.salesToday)).font(.title2.bold()).minimumScaleFactor(0.7)
              }
              HStack {
                Text("Collected today").font(.subheadline).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(money(store.book.collectedToday)).font(.subheadline.bold())
              }
            }.foregroundStyle(.white).padding(.vertical, 8)
              .listRowBackground(pine)
          }
          if !store.book.stockToCount.isEmpty {
            Section {
              ForEach(store.book.stockToCount) { product in
                Button { countProduct = product } label: {
                  HStack {
                    Label(product.name + " needs a stock count", systemImage: "exclamationmark.triangle.fill")
                      .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                  }
                }
              }
            } header: { Text("Update stock") } footer: {
              Text("These sales were saved. Count what is on hand now to confirm stock.")
            }
          }
          Section {
            BusinessSalesTrend(sales: store.book.sales)
          }
          Section("Customer credit") {
            HStack {
              Text("Outstanding")
              Spacer()
              Text(money(store.book.creditDue)).bold()
            }
            NavigationLink("View customers and repayments") {
              BusinessCreditList(store: store)
            }
          }
          Section("Stock overview") {
            if store.book.products.isEmpty {
              Button("Set up products in Stock") { tab = 3 }
            }
            ForEach(store.book.products.prefix(5)) { product in
              VStack(alignment: .leading, spacing: 4) {
                HStack {
                  Text(product.name).font(.headline)
                  Spacer()
                  Text(product.stockNeedsCount == true ? "Needs count" :
                    product.quantity.formatted() + " " + product.unit).bold()
                }
                Text("Cost " + money(product.cost) + " · Sell " + money(product.price))
                  .font(.subheadline).foregroundStyle(.secondary)
                if product.stockNeedsCount != true && product.quantity <= product.lowStock {
                  Label("Low stock", systemImage: "exclamationmark.circle.fill")
                    .font(.caption).foregroundStyle(.orange)
                }
              }
            }
            if store.book.products.count > 5 {
              Button("View all products") { tab = 3 }
            }
          }
          Section("Recent sales") {
            if store.book.sales.isEmpty {
              Text("No sales yet. Record a sale or capture a staff report.").foregroundStyle(.secondary)
            }
            ForEach(store.book.sales.sorted { $0.date > $1.date }.prefix(5)) { sale in
              VStack(alignment: .leading, spacing: 4) {
                HStack { Text(sale.customer).font(.headline); Spacer(); Text(money(sale.total)).bold() }
                Text(sale.payment + " · " + (sale.seller.isEmpty ? "Shop" : sale.seller))
                  .font(.subheadline).foregroundStyle(.secondary)
                Text(paymentLine(sale)).font(.caption).foregroundStyle(.secondary)
                if sale.items?.contains(where: { $0.stockPending == true }) == true {
                  Text("Stock needs update").font(.caption).foregroundStyle(.orange)
                }
              }
            }
          }
        }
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
      Section("Sales") {
        if store.book.sales.isEmpty { Text("No sales yet. Record one to see it here.").foregroundStyle(.secondary) }
        ForEach(store.book.sales.sorted { $0.date > $1.date }) { sale in
          VStack(alignment: .leading, spacing: 5) {
            HStack { Text(sale.customer).font(.headline); Spacer(); Text(money(sale.total)).bold() }
            Text(sale.payment + " · " + (sale.seller.isEmpty ? "Shop" : sale.seller))
              .font(.subheadline).foregroundStyle(.secondary)
            Text(paymentLine(sale)).font(.caption).foregroundStyle(.secondary)
            if sale.items?.contains(where: { $0.stockPending == true }) == true {
              Text("Stock needs update").font(.caption).foregroundStyle(.orange)
            }
            Text(sale.date.formatted(date: .abbreviated, time: .shortened))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    }
  }

  private func paymentLine(_ sale: ShopSale) -> String {
    let left = sale.balanceDue
    let confirmed = sale.paymentReceipts?.contains(where: { $0.method == "MTN MoMo" ||
      $0.transactionID != nil }) == true
    return (left == 0 ? "Paid" : "Paid \(money(sale.paid)) · Due \(money(left))")
      + (confirmed ? " · MTN SMS matched" : "")
  }

  private var stockList: some View {
    List {
      Section {
        if !store.book.products.isEmpty {
          Button { showingStock = true } label: {
            Label("Receive stock", systemImage: "shippingbox.and.arrow.down.fill").font(.headline)
          }
        }
        Button { showingProduct = true } label: {
          Label("New product", systemImage: "plus.circle.fill")
            .font(store.book.products.isEmpty ? .headline : .body)
        }
      }
      Section("Products") {
        if store.book.products.isEmpty {
          Text("Create a product first. Then you can receive its stock and record sales.")
            .foregroundStyle(.secondary)
        }
        ForEach(store.book.products) { product in
          VStack(alignment: .leading, spacing: 4) {
            HStack { Text(product.name).font(.headline); Spacer();
              Text(product.stockNeedsCount == true ? "Needs count" :
                product.quantity.formatted() + " " + product.unit).bold() }
            Text("Cost " + money(product.cost) + " · Sell " + money(product.price)).font(.subheadline).foregroundStyle(.secondary)
            if product.stockNeedsCount == true {
              Button("Update stock now") { countProduct = product }
            } else if product.quantity <= product.lowStock {
              Label("Low stock", systemImage: "exclamationmark.circle.fill")
                .font(.caption).foregroundStyle(.orange)
            }
          }
        }.onDelete { offsets in
          var next = store.book
          let sorted = next.products
          let ids = offsets.map { sorted[$0].id }
          guard !ids.contains(where: { id in
            next.sales.contains { sale in sale.items?.contains(where: { $0.productID == id }) == true }
          }) else {
            store.error = "A product used in a sale cannot be deleted. Its sale and stock history must stay linked."
            return
          }
          next.products.removeAll { ids.contains($0.id) }
          store.save(next)
        }
      }
    }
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
  @State private var period = "Today"
  @State private var selection: Date?
  @Environment(\.colorScheme) private var scheme

  private var calendar: Calendar { .current }
  private var bucket: Calendar.Component { period == "Today" ? .hour : .day }
  private var interval: DateInterval {
    let component: Calendar.Component = period == "Today" ? .day : period == "This week" ? .weekOfYear : .month
    return calendar.dateInterval(of: component, for: Date())
      ?? DateInterval(start: calendar.startOfDay(for: Date()), duration: 86_400)
  }
  private var points: [BusinessSalesPoint] {
    var result: [BusinessSalesPoint] = []
    var cursor = interval.start
    while cursor < interval.end && result.count < 32 {
      let next = calendar.date(byAdding: bucket, value: 1, to: cursor) ?? interval.end
      let amount = sales.filter { $0.date >= cursor && $0.date < next }
        .reduce(0) { $0 + $1.total }
      result.append(BusinessSalesPoint(id: cursor, amount: amount))
      cursor = next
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
        Menu {
          ForEach(["Today", "This week", "This month"], id: \.self) { option in
            Button(option) { period = option; selection = nil }
          }
        } label: {
          Label(period, systemImage: "chevron.down").font(.subheadline)
        }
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
  }
}

private struct StaffReportFormat: View {
  var body: some View {
    Form {
      Section("Send a sale report") {
        Text("A staff member sends this as SMS or WhatsApp. Copy the message, then use Paste report or MTN SMS in Sales.")
        Text("SALE REPORT\nCustomer: Aline\nSeller: Jean\nItems: Cement x 2; Nails x 1\nTotal: RWF 20,000\nPayment: MTN MoMo")
          .font(.footnote.monospaced()).textSelection(.enabled)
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
  private let items = [("Overview", "chart.pie.fill"), ("Sales", "list.bullet"),
                       ("New sale", "plus"), ("Products", "shippingbox.fill"), ("Settings", "gearshape.fill")]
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

private struct ProductForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var product = ShopProduct()
  @State private var priceText = ""
  @State private var costText = ""
  @State private var lowStockText = ""
  @State private var detent: PresentationDetent = .medium

  private var valid: Bool {
    guard !product.name.clean.isEmpty, !product.unit.clean.isEmpty,
      let price = BusinessSaleMath.parseRWF(priceText), price > 0,
      BusinessSaleMath.parseRWF(costText) != nil,
      lowStockText.isEmpty || (Double(lowStockText.replacingOccurrences(of: ",", with: "."))
        .map { $0.isFinite && $0 >= 0 } ?? false)
    else { return false }
    return !store.book.products.contains {
      $0.name.localizedCaseInsensitiveCompare(product.name.clean) == .orderedSame
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Product") {
          TextField("Product name, e.g. Cement", text: $product.name)
            .textInputAutocapitalization(.words)
          LabeledContent("Unit") {
            TextField("piece, bag or kg", text: $product.unit).multilineTextAlignment(.trailing)
          }
        }
        Section("Prices in RWF") {
          LabeledContent("Selling price · RWF") {
            TextField("Amount", text: $priceText)
              .keyboardType(.numberPad).multilineTextAlignment(.trailing)
              .font(.title3.weight(.semibold)).monospacedDigit()
          }
          LabeledContent("Purchase cost · RWF") {
            TextField("Amount", text: $costText)
              .keyboardType(.numberPad).multilineTextAlignment(.trailing)
              .font(.title3.weight(.semibold)).monospacedDigit()
          }
        }
        Section {
          LabeledContent("Low stock alert") {
            TextField("0", text: $lowStockText)
              .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
          }
        } footer: {
          Text("New products start with zero on hand. Use Receive stock to add quantities.")
        }
      }
      .navigationTitle("New product").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") {
            UIApplication.shared.sendAction(
              #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Create product", enabled: valid, action: save)
      }
    }.presentationDetents([.medium, .large], selection: $detent)
  }

  private func save() {
    guard valid, let price = BusinessSaleMath.parseRWF(priceText) else { return }
    var next = store.book
    var created = product
    created.name = product.name.clean
    created.unit = product.unit.clean
    created.quantity = 0
    created.price = price
    created.cost = BusinessSaleMath.parseRWF(costText) ?? 0
    created.lowStock = Double(lowStockText.replacingOccurrences(of: ",", with: ".")) ?? 0
    next.products.append(created)
    if store.save(next) { dismiss() }
  }
}

private struct StockForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var productID: UUID?
  @State private var quantity = ""
  @State private var query = ""

  private var product: ShopProduct? {
    store.book.products.first { $0.id == productID }
  }
  private var suggestions: [ShopProduct] {
    let term = query.clean
    let matches = store.book.products.filter {
      term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
    }
    let recent = store.book.sales.sorted { $0.date > $1.date }
      .flatMap { $0.items ?? [] }.compactMap(\.productID)
    return Array(matches.sorted { left, right in
      let leftRank = recent.firstIndex(of: left.id) ?? Int.max
      let rightRank = recent.firstIndex(of: right.id) ?? Int.max
      return leftRank == rightRank ? left.name < right.name : leftRank < rightRank
    }.prefix(6))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Product") {
          if let product {
            HStack {
              Text(product.name).font(.headline)
              Spacer()
              Button("Change") { productID = nil }
            }
            LabeledContent("Currently on hand", value: "\(product.quantity.formatted()) \(product.unit)")
            if product.stockNeedsCount == true {
              Text("Count this product first in Products before receiving more stock.")
                .font(.footnote).foregroundStyle(.orange)
            }
          } else {
            TextField("Search products", text: $query)
            ForEach(suggestions) { item in
              Button {
                productID = item.id
                query = ""
              } label: {
                HStack { Text(item.name); Spacer(); Text(item.unit).foregroundStyle(.secondary) }
              }
            }
          }
        }
        Section("Quantity received") {
          LabeledContent("Add") {
            TextField("0", text: $quantity).keyboardType(.decimalPad)
              .multilineTextAlignment(.trailing)
              .font(.title3.weight(.semibold)).monospacedDigit()
          }
          if let product, let validQuantity {
            LabeledContent("On hand after", value: "\((product.quantity + validQuantity).formatted()) \(product.unit)")
              .fontWeight(.semibold)
          }
        }
      }
      .navigationTitle("Receive stock").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") {
            UIApplication.shared.sendAction(
              #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Receive stock", enabled: product.map { item in
          item.stockNeedsCount != true && (validQuantity.map { (item.quantity + $0).isFinite } ?? false)
        } ?? false, action: save)
      }
    }.presentationDetents([.medium, .large])
  }

  private var validQuantity: Double? {
    guard let value = Double(quantity.replacingOccurrences(of: ",", with: ".")),
      value.isFinite, value > 0 else { return nil }
    return value
  }

  private func save() {
    guard let productID, let amount = validQuantity else { return }
    var next = store.book
    guard let index = next.products.firstIndex(where: { $0.id == productID }) else { return }
    guard next.products[index].stockNeedsCount != true else { return }
    guard (next.products[index].quantity + amount).isFinite else { return }
    next.products[index].quantity += amount
    if store.save(next) { dismiss() }
  }
}

private struct StockCountForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  let productID: UUID
  @State private var count = ""

  private var product: ShopProduct? { store.book.products.first { $0.id == productID } }
  private var value: Double? {
    guard let parsed = Double(count.replacingOccurrences(of: ",", with: ".")),
      parsed.isFinite, parsed >= 0 else { return nil }
    return parsed
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Text(product?.name ?? "Product").font(.headline)
          Text("Count what is physically on hand now. Earlier sales awaiting a count are already recorded.")
            .font(.subheadline).foregroundStyle(.secondary)
        }
        Section("Current stock") {
          LabeledContent("On hand now") {
            TextField("0", text: $count).keyboardType(.decimalPad)
              .multilineTextAlignment(.trailing)
              .font(.title3.weight(.semibold)).monospacedDigit()
          }
          if let value, let product {
            LabeledContent("Confirmed after update", value: "\(value.formatted()) \(product.unit)")
          }
        }
      }
      .navigationTitle("Update stock").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") {
            UIApplication.shared.sendAction(
              #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Confirm stock count", enabled: value != nil, action: save)
      }
    }.presentationDetents([.medium, .large])
  }

  private func save() {
    guard let value else { return }
    var next = store.book
    guard let index = next.products.firstIndex(where: { $0.id == productID }) else { return }
    next.products[index].quantity = value
    next.products[index].stockNeedsCount = false
    for saleIndex in next.sales.indices {
      guard var items = next.sales[saleIndex].items else { continue }
      for itemIndex in items.indices where items[itemIndex].productID == productID {
        items[itemIndex].stockPending = false
      }
      next.sales[saleIndex].items = items
    }
    if store.save(next) { dismiss() }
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
}

private struct SaleForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var lines = [SaleDraftLine]()
  @State private var stagedProducts = [ShopProduct]()
  @State private var query = ""
  @State private var addingProduct = false
  @State private var newName = ""
  @State private var newUnit = "piece"
  @State private var newCost = ""
  @State private var newPrice = ""
  @State private var newLowStock = "0"
  @State private var customer = ""
  @State private var customerPhone = ""
  @State private var customerID: UUID?
  @State private var sellerID: UUID?
  @State private var payment = "Cash"
  @State private var paidNow = ""
  @State private var detent: PresentationDetent = .medium

  private var products: [ShopProduct] { store.book.products + stagedProducts }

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
    guard let count = number(line.quantity),
      let price = BusinessSaleMath.parseRWF(line.price) else { return nil }
    return BusinessSaleMath.amount(quantity: count, price: price)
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
    guard let product = product(line), let count = number(line.quantity) else { return false }
    return product.stockNeedsCount == true || count > product.quantity
  }

  private func correctedCount(_ line: SaleDraftLine) -> Double? {
    let value = Double(line.correctedStock.replacingOccurrences(of: ",", with: "."))
    return value.map { $0.isFinite && $0 >= 0 ? $0 : nil } ?? nil
  }

  private var canAddProduct: Bool {
    guard !newName.clean.isEmpty, !newUnit.clean.isEmpty,
      BusinessSaleMath.parseRWF(newCost) != nil,
      BusinessSaleMath.parseRWF(newPrice).map({ $0 > 0 }) == true,
      Double(newLowStock.replacingOccurrences(of: ",", with: "."))
        .map({ $0.isFinite && $0 >= 0 }) == true else { return false }
    return !products.contains {
      $0.name.localizedCaseInsensitiveCompare(newName.clean) == .orderedSame
    }
  }

  private var canSave: Bool {
    guard let total, store.book.teamMembers.contains(where: { $0.id == sellerID }) else { return false }
    if payment == "Credit" && (customer.clean.isEmpty ||
      customer.clean.localizedCaseInsensitiveCompare("Walk-in") == .orderedSame) { return false }
    if payment == "Credit" && !paidNow.isEmpty {
      guard let paid = BusinessSaleMath.parseRWF(paidNow), paid < total else { return false }
    }
    for line in lines {
      guard product(line) != nil, number(line.quantity) != nil, lineAmount(line) != nil else {
        return false
      }
      if !line.correctedStock.isEmpty {
        guard let corrected = correctedCount(line), let count = number(line.quantity),
          corrected >= count else { return false }
      }
    }
    return true
  }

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
                  LabeledContent("Unit price · RWF") {
                    TextField("Price", text: $line.price).keyboardType(.numberPad)
                      .multilineTextAlignment(.trailing)
                      .font(.title3.weight(.semibold)).monospacedDigit()
                  }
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

        Section("Products") {
          TextField("Search products", text: $query)
            .textInputAutocapitalization(.words)
          ForEach(suggestions) { item in
            Button { addLine(item) } label: {
              HStack {
                Text(item.name).foregroundStyle(.primary)
                Spacer()
                Text(money(item.price)).foregroundStyle(.secondary)
                Image(systemName: "plus.circle.fill").foregroundStyle(pine)
              }
            }.buttonStyle(.plain)
          }
          Button {
            newName = query.clean
            addingProduct = true
            detent = .large
          } label: {
            Label("Add new product", systemImage: "plus.circle")
          }
        }

        if addingProduct {
          Section {
            TextField("Product name", text: $newName).textInputAutocapitalization(.words)
            TextField("Unit, e.g. piece or bag", text: $newUnit)
            LabeledContent("Purchase · RWF") {
              TextField("Cost", text: $newCost).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing).monospacedDigit()
            }
            LabeledContent("Sell · RWF") {
              TextField("Price", text: $newPrice).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.semibold)).monospacedDigit()
            }
            LabeledContent("Low stock alert") {
              TextField("0", text: $newLowStock).keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
            }
            Button("Add to sale") { addStagedProduct() }
              .fontWeight(.semibold).disabled(!canAddProduct)
          } header: {
            Text("New product")
          } footer: {
            Text("The product and sale save together. Stock can be counted now or after the sale.")
          }
        }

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

        Section("Customer and seller") {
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
          Picker("Sold by", selection: $sellerID) {
            Text("Choose team member").tag(UUID?.none)
            ForEach(store.book.teamMembers) { member in
              Text(member.name).tag(Optional(member.id))
            }
          }
        }
      }
      .navigationTitle("New sale").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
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
        sellerID = store.book.defaultTeamMemberID
        addingProduct = products.isEmpty
      }
    }.presentationDetents([.medium, .large], selection: $detent)
  }

  private func addLine(_ item: ShopProduct) {
    if let index = lines.firstIndex(where: { $0.productID == item.id }) {
      let count = number(lines[index].quantity) ?? 0
      lines[index].quantity = quantityText(count + 1)
    } else {
      lines.append(SaleDraftLine(productID: item.id, price: String(item.price)))
    }
    query = ""
    detent = .large
  }

  private func changeQuantity(_ id: UUID, by change: Double) {
    guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
    let next = max(1, (number(lines[index].quantity) ?? 1) + change)
    lines[index].quantity = quantityText(next)
  }

  private func addStagedProduct() {
    guard canAddProduct, let cost = BusinessSaleMath.parseRWF(newCost),
      let price = BusinessSaleMath.parseRWF(newPrice),
      let threshold = Double(newLowStock.replacingOccurrences(of: ",", with: ".")) else { return }
    let created = ShopProduct(name: newName.clean, unit: newUnit.clean, quantity: 0,
                              cost: cost, price: price, lowStock: threshold)
    stagedProducts.append(created)
    addLine(created)
    addingProduct = false
    newName = ""
    newUnit = "piece"
    newCost = ""
    newPrice = ""
    newLowStock = "0"
  }

  private func save() {
    guard canSave, let total,
      let seller = store.book.teamMembers.first(where: { $0.id == sellerID }) else { return }
    var next = store.book
    next.products.append(contentsOf: stagedProducts)
    var saleItems = [ShopSaleItem]()
    var corrections = [UUID: Double]()
    for line in lines {
      guard let selected = product(line), let quantity = number(line.quantity),
        let price = BusinessSaleMath.parseRWF(line.price) else { return }
      saleItems.append(ShopSaleItem(productID: selected.id, productName: selected.name,
                                    quantity: quantity, unitPrice: price))
      if !line.correctedStock.isEmpty {
        guard let count = correctedCount(line) else { return }
        corrections[selected.id] = count
      }
    }
    guard BusinessSaleMath.total(saleItems) == total,
      BusinessSaleMath.applyStock(&saleItems, to: &next.products,
                                  correctedBeforeSale: corrections) else { return }
    next.resolveStockFlags(for: Set(corrections.keys))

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
    next.sales.append(ShopSale(customer: name.isEmpty ? "Walk-in" : name,
      seller: seller.name, payment: payment, total: total, paid: paid,
      items: saleItems, paymentReceipts: initialReceipts,
      customerID: linkedCustomerID, customerPhone: phone.isEmpty ? nil : phone))
    if store.save(next) { dismiss() }
  }
}
