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
        .alert("Business", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
          Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
      }
    }
  }

  private var overview: some View {
        List {
          Section {
            VStack(alignment: .leading, spacing: 14) {
              Text(store.book.shopName).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
              HStack(alignment: .firstTextBaseline) {
                Text("Sales today").font(.subheadline).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(money(store.book.salesToday)).font(.title2.bold()).minimumScaleFactor(0.7)
              }
              Divider().overlay(.white.opacity(0.3))
              HStack(spacing: 12) {
                Button { showingSale = true } label: {
                  Label("New sale", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                }
                Button { showingProduct = true } label: {
                  Label("Add stock", systemImage: "shippingbox").frame(maxWidth: .infinity)
                }
              }.font(.subheadline.weight(.semibold)).buttonStyle(.plain)
            }.foregroundStyle(.white).padding(.vertical, 8)
              .listRowBackground(pine)
          }
          Section {
            Button { tab = 1 } label: {
              Label("Capture a message", systemImage: "square.and.arrow.down")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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
        SMSPaste(title: "Paste staff report", compact: true) { capture.receiveReport($0) }
        SMSPaste(title: "Paste MTN receipt", compact: true) { capture.receivePayment($0) }
        DisclosureGroup("Staff report format") {
          Text("SALE REPORT\nCustomer: Aline\nSeller: Jean\nItems: Cement x 2; Nails x 1\nTotal: RWF 20,000\nPayment: MTN MoMo")
            .font(.footnote.monospaced()).textSelection(.enabled)
          Text("Copy an SMS or WhatsApp report to enable Paste. A Share Sheet Shortcut can pass text to Capture shop sale report.")
            .font(.footnote).foregroundStyle(.secondary)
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

  private var businessSettings: some View {
    Form {
      Section("Shop profile") {
        LabeledContent("Shop name") { TextField("Shop name", text: Binding(get: { store.book.shopName }, set: { value in
          var next = store.book
          next.shopName = value
          store.save(next)
        })).multilineTextAlignment(.trailing) }
      }
      Section("Data") {
        Text("Business records are stored separately on this iPhone.")
        Text("Business records are not yet included in the Personal encrypted backup.")
          .foregroundStyle(.secondary)
      }
    }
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
          LabeledContent("Name") {
            TextField("e.g. Cement", text: $product.name).multilineTextAlignment(.trailing)
          }
          LabeledContent("Unit") {
            TextField("piece, bag or kg", text: $product.unit).multilineTextAlignment(.trailing)
          }
        }
        Section("Stock") {
          LabeledContent("Quantity") {
            TextField("0", value: $product.quantity, format: .number)
              .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
          }
          LabeledContent("Low stock alert") {
            TextField("0", value: $product.lowStock, format: .number)
              .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
          }
        }
        Section("Prices · RWF") {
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
      .navigationTitle("Add product").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Save") { save() }.fontWeight(.semibold)
            .disabled(product.name.clean.isEmpty || product.unit.clean.isEmpty || product.quantity < 0 || product.lowStock < 0 || product.cost < 0 || product.price < 0)
        }
      }
    }.presentationDetents([.medium, .large])
  }

  private func save() {
    var next = store.book
    next.products.append(product)
    if store.save(next) { dismiss() }
  }
}

private struct SaleForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var customer = ""
  @State private var seller = "Owner"
  @State private var amount = ""
  @State private var payment = "Cash"
  var body: some View {
    NavigationStack {
      Form {
        Section("Sale details") {
          LabeledContent("Customer") {
            TextField("Walk-in", text: $customer).multilineTextAlignment(.trailing)
          }
          LabeledContent("Seller") {
            TextField("Name", text: $seller).multilineTextAlignment(.trailing)
          }
          LabeledContent("Total · RWF") {
            TextField("Amount", text: $amount).keyboardType(.numberPad)
              .multilineTextAlignment(.trailing)
          }
        }
        Section("Payment") {
          Picker("Paid by", selection: $payment) {
            ForEach(["Cash", "MTN MoMo", "Credit"], id: \.self) { Text($0) }
          }
        } footer: {
          Text(payment == "MTN MoMo" ? "Paste the incoming MTN receipt in Sales to mark this payment confirmed." : "This sale will be saved on this iPhone.")
        }
      }
      .navigationTitle("New sale").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Save") { save() }.fontWeight(.semibold)
            .disabled(Int(amount) == nil || (Int(amount) ?? 0) <= 0 || seller.clean.isEmpty)
        }
      }
    }.presentationDetents([.medium, .large])
  }

  private func save() {
    guard let total = Int(amount), total > 0, !seller.clean.isEmpty else { return }
    var next = store.book
    let isOutstanding = payment == "Credit" || payment == "MTN MoMo"
    next.sales.append(ShopSale(customer: customer.clean.isEmpty ? "Walk-in" : customer.clean,
                              seller: seller.clean, payment: payment, total: total,
                              paid: isOutstanding ? 0 : total))
    if store.save(next) { dismiss() }
  }
}
