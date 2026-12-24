import SwiftData
import SwiftUI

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
  @State private var showingProduct = false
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
      }
    }
  }

  private var overview: some View {
        List {
          Section {
            VStack(alignment: .leading, spacing: 9) {
              Text(store.book.shopName).font(.headline)
              Text("Sales today").font(.subheadline)
              Text(money(store.book.salesToday)).font(.largeTitle.bold()).minimumScaleFactor(0.6)
              Text("Sales are entered locally on this iPhone.")
                .font(.footnote).foregroundStyle(.white.opacity(0.8))
            }.foregroundStyle(.white).padding(.vertical, 12)
              .listRowBackground(pine)
          }
          Section {
            HStack(spacing: 10) {
              Button { showingSale = true } label: {
                Label("New sale", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 42)
              }.buttonStyle(.borderedProminent).tint(pine)
              Button { showingProduct = true } label: {
                Label("Add stock", systemImage: "shippingbox").frame(maxWidth: .infinity, minHeight: 42)
              }.buttonStyle(.bordered).tint(pine)
            }.listRowBackground(Color.clear)
          }
          Section("Capture a sale") {
            Text("Paste a staff report copied from SMS or WhatsApp, then check its details before saving.")
              .font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("Staff report format") {
              Text("SALE REPORT\nCustomer: Aline\nSeller: Jean\nItems: Cement x 2; Nails x 1\nTotal: RWF 20,000\nPayment: MTN MoMo")
                .font(.footnote.monospaced()).textSelection(.enabled)
              Text("To share directly from WhatsApp, use a Share Sheet Shortcut that passes the selected text to “Capture shop sale report.”")
                .font(.footnote).foregroundStyle(.secondary)
            }
            SMSPaste(title: "Paste staff sale report") { capture.receiveReport($0) }
            SMSPaste(title: "Paste MTN payment SMS") { capture.receivePayment($0) }
          }
          Section("Stock overview") {
            if store.book.products.isEmpty {
              ContentUnavailableView("No products yet", systemImage: "shippingbox",
                description: Text("Add products to start recording shop stock."))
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
              Text("Sales you record will appear here.").foregroundStyle(.secondary)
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
        Text("Paste a staff report from SMS or WhatsApp, or match an MTN payment confirmation to a sale.")
          .font(.footnote).foregroundStyle(.secondary)
        DisclosureGroup("Staff report format") {
          Text("SALE REPORT\nCustomer: Aline\nSeller: Jean\nItems: Cement x 2; Nails x 1\nTotal: RWF 20,000\nPayment: MTN MoMo")
            .font(.footnote.monospaced()).textSelection(.enabled)
          Text("For the WhatsApp Share Sheet, create a Shortcut that receives text and sends it to “Capture shop sale report.”")
            .font(.footnote).foregroundStyle(.secondary)
        }
        SMSPaste(title: "Paste staff sale report") { capture.receiveReport($0) }
        SMSPaste(title: "Paste MTN payment SMS") { capture.receivePayment($0) }
      }
      Section("Sales") {
        if store.book.sales.isEmpty { ContentUnavailableView("No sales yet", systemImage: "list.bullet.rectangle") }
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
        Button { showingProduct = true } label: { Label("Add product", systemImage: "plus.circle.fill").font(.headline) }
      }
      Section("Inventory") {
        if store.book.products.isEmpty { ContentUnavailableView("No products yet", systemImage: "shippingbox") }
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

  private var businessSettings: some View {
    Form {
      Section("Shop profile") {
        TextField("Shop name", text: Binding(get: { store.book.shopName }, set: { value in
          var next = store.book
          next.shopName = value
          store.save(next)
        }))
      }
      Section("Data") {
        Text("Business records are stored separately on this iPhone.")
        Text("Use PayTrail encrypted backup from Personal Settings to protect the full app data.")
      }
    }
  }
}

struct BusinessMenu: View {
  @Binding var tab: Int
  private let items = [("Overview", "chart.pie.fill"), ("Sales", "list.bullet"),
                       ("New sale", "plus"), ("Stock", "shippingbox.fill"), ("Settings", "gearshape.fill")]
  var body: some View {
    HStack(spacing: 0) {
      ForEach(items.indices, id: \.self) { i in
        Button { tab = i } label: {
          VStack(spacing: 2) {
            Image(systemName: items[i].1)
              .foregroundStyle(i == 2 ? .white : (tab == i ? pine : .secondary))
              .frame(width: 44, height: 30)
              .background(i == 2 ? pine : (tab == i ? pine.opacity(0.1) : .clear),
                          in: i == 2 ? AnyShape(Capsule()) : AnyShape(Circle()))
            Text(items[i].0).font(.caption2).foregroundStyle(tab == i ? pine : .secondary)
              .lineLimit(1).minimumScaleFactor(0.7)
          }.frame(maxWidth: .infinity, minHeight: 48)
        }.buttonStyle(.plain).accessibilityIdentifier("business.menu.\(i)")
      }
    }.padding(.vertical, 5).background(.regularMaterial).overlay(alignment: .top) { Divider() }
  }
}

private struct ProductForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var product = ShopProduct()
  var body: some View {
    NavigationStack {
      Form {
        TextField("Product name", text: $product.name)
        TextField("Unit (bag, kg, metre)", text: $product.unit)
        TextField("Quantity in stock", value: $product.quantity, format: .number).keyboardType(.decimalPad)
        TextField("Purchase cost (RWF)", value: $product.cost, format: .number).keyboardType(.numberPad)
        TextField("Selling price (RWF)", value: $product.price, format: .number).keyboardType(.numberPad)
        TextField("Low stock at", value: $product.lowStock, format: .number).keyboardType(.decimalPad)
        Button("Save product") {
          guard !product.name.clean.isEmpty, product.quantity >= 0, product.cost >= 0, product.price >= 0 else { return }
          var next = store.book
          next.products.append(product)
          store.save(next)
          dismiss()
        }.disabled(product.name.clean.isEmpty)
      }.navigationTitle("Add product").toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
    }.presentationDetents([.medium, .large])
  }
}

private struct SaleForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var customer = ""
  @State private var seller = ""
  @State private var amount = ""
  @State private var payment = "Cash"
  var body: some View {
    NavigationStack {
      Form {
        TextField("Customer (optional)", text: $customer)
        TextField("Seller", text: $seller)
        TextField("Sale total (RWF)", text: $amount).keyboardType(.numberPad)
        Picker("Paid by", selection: $payment) {
          ForEach(["Cash", "MTN MoMo", "Credit"], id: \.self) { Text($0) }
        }
        Button("Save sale") {
          guard let total = Int(amount), total > 0 else { return }
          var next = store.book
          let isOutstanding = payment == "Credit" || payment == "MTN MoMo"
          next.sales.append(ShopSale(customer: customer.clean.isEmpty ? "Walk-in" : customer.clean,
                                    seller: seller.clean, payment: payment, total: total,
                                    paid: isOutstanding ? 0 : total))
          store.save(next)
          dismiss()
        }.disabled(Int(amount) == nil || Int(amount) == 0)
      }.navigationTitle("New sale").toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
    }.presentationDetents([.medium, .large])
  }
}
