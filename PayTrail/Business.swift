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
}

struct ShopSaleItem: Codable, Identifiable, Equatable {
  var id = UUID()
  var productID: UUID?
  var productName = ""
  var quantity = 1.0
  var unitPrice: Int?
}

struct SalePaymentReceipt: Codable, Identifiable, Equatable {
  var id = UUID()
  var amount = 0
  var date = Date()
  var transactionID: String?
  var reference: String?
}

struct BusinessBook: Codable {
  var shopName = ""
  var products = [ShopProduct]()
  var sales = [ShopSale]()
  var ready = false
  var salesToday: Int { sales.filter { Calendar.current.isDateInToday($0.date) }.reduce(0) { $0 + $1.total } }
  var lowStock: [ShopProduct] { products.filter { $0.quantity <= $0.lowStock } }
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
        .navigationTitle(tab == 0 ? "Business" : ["", "Sales", "", "Stock", "Settings"][tab])
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingProduct) { ProductForm(store: store) }
        .sheet(isPresented: $showingStock) { StockForm(store: store) }
        .sheet(isPresented: $showingSale) { SaleForm(store: store) }
        .sheet(item: $capture.pendingReport) { report in
          SaleReportReview(store: store, report: report)
        }
        .sheet(item: $capture.pendingPayment) { receipt in
          SalePaymentReview(store: store, receipt: receipt)
        }
        .onChange(of: tab) { _, selected in
          if selected == 2 {
            showingSale = true
            tab = 0
          }
        }
        .alert("Business", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
          Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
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
            }.foregroundStyle(.white).padding(.vertical, 8)
              .listRowBackground(pine)
          }
          Section("Quick actions") {
            Button { showingSale = true } label: {
              Label("New sale", systemImage: "plus.circle.fill")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            Button { openStock() } label: {
              Label("Add stock", systemImage: "shippingbox")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { showingProduct = true } label: {
              Label("New product", systemImage: "tag")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          Section {
            BusinessSalesTrend(sales: store.book.sales)
          }
          Section("Stock overview") {
            if store.book.products.isEmpty {
              Text("No products yet. Add stock to get started.").foregroundStyle(.secondary)
            }
            ForEach(store.book.products) { product in
              VStack(alignment: .leading, spacing: 4) {
                HStack {
                  Text(product.name).font(.headline)
                  Spacer()
                  Text(product.quantity.formatted() + " " + product.unit).bold()
                }
                Text("Cost " + money(product.cost) + " · Sell " + money(product.price))
                  .font(.subheadline).foregroundStyle(.secondary)
                if product.quantity <= product.lowStock {
                  Label("Low stock", systemImage: "exclamationmark.circle.fill")
                    .font(.caption).foregroundStyle(.orange)
                }
              }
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
              }
            }
          }
        }
        }

  private var salesList: some View {
    List {
      Section {
        Button { showingSale = true } label: {
          Label("Record sale", systemImage: "plus.circle.fill").font(.headline)
        }
      }
      Section("Capture from a message") {
        SMSPaste(title: "Paste report or MTN SMS", compact: true) { capture.receive($0) }
      }
      Section("Sales") {
        if store.book.sales.isEmpty { Text("No sales yet. Record one to see it here.").foregroundStyle(.secondary) }
        ForEach(store.book.sales.sorted { $0.date > $1.date }) { sale in
          VStack(alignment: .leading, spacing: 5) {
            HStack { Text(sale.customer).font(.headline); Spacer(); Text(money(sale.total)).bold() }
            Text(sale.payment + " · " + (sale.seller.isEmpty ? "Shop" : sale.seller))
              .font(.subheadline).foregroundStyle(.secondary)
            Text(paymentLine(sale)).font(.caption).foregroundStyle(.secondary)
            Text(sale.date.formatted(date: .abbreviated, time: .shortened))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    }
  }

  private func paymentLine(_ sale: ShopSale) -> String {
    let left = max(0, sale.total - sale.paid)
    let confirmed = sale.paymentReceipts?.isEmpty == false
    return (left == 0 ? "Paid" : "Paid \(money(sale.paid)) · Due \(money(left))")
      + (confirmed ? " · MTN SMS matched" : "")
  }

  private var stockList: some View {
    List {
      Section {
        Button { openStock() } label: { Label("Add stock", systemImage: "plus.circle.fill").font(.headline) }
        Button { showingProduct = true } label: { Label("New product", systemImage: "tag") }
      }
      Section("Inventory") {
        if store.book.products.isEmpty { Text("No products yet. Add the first item above.").foregroundStyle(.secondary) }
        ForEach(store.book.products) { product in
          VStack(alignment: .leading, spacing: 4) {
            HStack { Text(product.name).font(.headline); Spacer(); Text(product.quantity.formatted() + " " + product.unit).bold() }
            Text("Cost " + money(product.cost) + " · Sell " + money(product.price)).font(.subheadline).foregroundStyle(.secondary)
            if product.quantity <= product.lowStock { Label("Low stock", systemImage: "exclamationmark.circle.fill").font(.caption).foregroundStyle(.orange) }
          }
        }.onDelete { offsets in
          var next = store.book
          let sorted = next.products
          for offset in offsets { next.products.removeAll { $0.id == sorted[offset].id } }
          store.save(next)
        }
      }
    }
  }

  private func openStock() {
    if store.book.products.isEmpty { showingProduct = true }
    else { showingStock = true }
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
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("Sales over time", systemImage: "chart.bar.fill").font(.headline)
        Spacer()
        Menu {
          ForEach(["Today", "This week", "This month"], id: \.self) { option in
            Button(option) { period = option; selection = nil }
          }
        } label: {
          Label(period, systemImage: "chevron.down").font(.subheadline)
        }
      }
      HStack {
        Text(selected == nil ? "Total sales" : "Selected")
          .font(.caption).foregroundStyle(.secondary)
        Spacer()
        Text(money(selected?.amount ?? total)).font(.subheadline.bold()).monospacedDigit()
      }
      if total == 0 {
        Text("Sales recorded in this period will appear here.")
          .font(.subheadline).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 90)
      } else {
        Chart(values) { point in
          BarMark(x: .value("Time", point.id), y: .value("Sales", point.amount))
            .foregroundStyle(accent)
            .cornerRadius(3)
        }
        .chartXSelection(value: $selection)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
        .frame(height: 145)
      }
    }.padding(.vertical, 7)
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
                       ("New sale", "plus"), ("Stock", "shippingbox.fill"), ("Settings", "gearshape.fill")]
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
        Section("Starting stock") {
          LabeledContent("On hand") {
            TextField("0", value: $product.quantity, format: .number)
              .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
          }
          LabeledContent("Low stock alert") {
            TextField("0", value: $product.lowStock, format: .number)
              .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
          }
        }
        Section("Prices in RWF") {
          LabeledContent("Cost") {
            TextField("0", value: $product.cost, format: .number)
              .keyboardType(.numberPad).multilineTextAlignment(.trailing)
          }
          LabeledContent("Selling price") {
            TextField("0", value: $product.price, format: .number)
              .keyboardType(.numberPad).multilineTextAlignment(.trailing)
          }
        }
      }
      .navigationTitle("New product").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Create product", enabled: product.name.clean.isEmpty == false
          && product.unit.clean.isEmpty == false && product.quantity.isFinite
          && product.quantity >= 0 && product.lowStock.isFinite && product.lowStock >= 0
          && product.cost >= 0 && product.price >= 0, action: save)
      }
    }.presentationDetents([.large])
  }

  private func save() {
    var next = store.book
    next.products.append(product)
    if store.save(next) { dismiss() }
  }
}

private struct StockForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var productID: UUID?
  @State private var quantity = ""

  private var product: ShopProduct? {
    store.book.products.first { $0.id == productID }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Product") {
          Picker("Add stock to", selection: $productID) {
            Text("Choose a product").tag(UUID?.none)
            ForEach(store.book.products) { item in
              Text(item.name).tag(Optional(item.id))
            }
          }
          if let product {
            LabeledContent("Currently on hand", value: "\(product.quantity.formatted()) \(product.unit)")
          }
        }
        Section("New stock") {
          LabeledContent("Quantity to add") {
            TextField("0", text: $quantity).keyboardType(.decimalPad)
              .multilineTextAlignment(.trailing)
          }
        }
      }
      .navigationTitle("Add stock").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Save stock", enabled: product.map { item in
          validQuantity.map { (item.quantity + $0).isFinite } ?? false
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
    next.products[index].quantity += amount
    if store.save(next) { dismiss() }
  }
}

private struct BusinessFormButton: View {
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

private struct SaleForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var productID: UUID?
  @State private var quantity = "1"
  @State private var customer = ""
  @State private var seller = "Owner"
  @State private var amount = ""
  @State private var payment = "Cash"

  private var product: ShopProduct? {
    store.book.products.first { $0.id == productID }
  }

  private var quantityValue: Double? {
    guard let value = Double(quantity.replacingOccurrences(of: ",", with: ".")),
      value.isFinite, value > 0 else { return nil }
    return value
  }

  private var canSave: Bool {
    guard let total = Int(amount), total > 0, !seller.clean.isEmpty else { return false }
    if let product {
      guard let quantityValue, quantityValue <= product.quantity else { return false }
    }
    return true
  }

  var body: some View {
    NavigationStack {
      Form {
        if !store.book.products.isEmpty {
          Section {
            Picker("Product", selection: $productID) {
              Text("Unlisted item").tag(UUID?.none)
              ForEach(store.book.products) { item in
                Text(item.name).tag(Optional(item.id))
              }
            }
            if let product {
              LabeledContent("Quantity") {
                TextField("1", text: $quantity).keyboardType(.decimalPad)
                  .multilineTextAlignment(.trailing)
              }
              LabeledContent("Available", value: "\(product.quantity.formatted()) \(product.unit)")
            }
          } header: {
            Text("What was sold")
          } footer: {
            Text("Selecting a product updates stock when you save the sale.")
          }
        }
        Section("Sale details") {
          LabeledContent("Total · RWF") {
            TextField("Amount", text: $amount).keyboardType(.numberPad)
              .multilineTextAlignment(.trailing)
          }
          LabeledContent("Customer") {
            TextField("Walk-in", text: $customer).multilineTextAlignment(.trailing)
          }
          LabeledContent("Seller") {
            TextField("Name", text: $seller).multilineTextAlignment(.trailing)
          }
        }
        Section {
          Picker("Paid by", selection: $payment) {
            ForEach(["Cash", "MTN MoMo", "Credit"], id: \.self) { Text($0) }
          }.pickerStyle(.segmented)
        } header: {
          Text("Payment")
        } footer: {
          if payment == "MTN MoMo" {
            Text("Paste the incoming MTN receipt in Sales to confirm this payment.")
          }
        }
      }
      .navigationTitle("New sale").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Save sale", enabled: canSave, action: save)
      }
      .onChange(of: productID) { _, _ in suggestAmount() }
      .onChange(of: quantity) { _, _ in suggestAmount() }
    }.presentationDetents([.large])
  }

  private func suggestAmount() {
    guard let product else { amount = ""; return }
    guard let quantityValue else { amount = ""; return }
    let suggested = Double(product.price) * quantityValue
    let rounded = suggested.rounded()
    guard rounded.isFinite, rounded >= 0, rounded < Double(Int.max) else {
      amount = ""
      return
    }
    amount = String(Int(rounded))
  }

  private func save() {
    guard canSave, let total = Int(amount) else { return }
    var next = store.book
    var saleItems: [ShopSaleItem]?
    if let productID, let quantityValue,
      let index = next.products.firstIndex(where: { $0.id == productID }) {
      next.products[index].quantity -= quantityValue
      let selected = next.products[index]
      saleItems = [ShopSaleItem(productID: productID, productName: selected.name,
                                quantity: quantityValue, unitPrice: selected.price)]
    }
    let isOutstanding = payment == "Credit" || payment == "MTN MoMo"
    next.sales.append(ShopSale(customer: customer.clean.isEmpty ? "Walk-in" : customer.clean,
                              seller: seller.clean, payment: payment, total: total,
                              paid: isOutstanding ? 0 : total, items: saleItems))
    if store.save(next) { dismiss() }
  }
}
