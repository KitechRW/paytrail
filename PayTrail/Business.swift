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
  // Optional so existing Business snapshots remain readable.
  var team: [ShopTeamMember]? = nil
  var defaultSellerID: UUID? = nil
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
        .navigationTitle(tab == 0 ? "Business" : ["", "Sales", "", "Products", "Settings"][tab])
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
          Section {
            BusinessSalesTrend(sales: store.book.sales)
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
          .frame(maxWidth: .infinity, minHeight: 34)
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
  @State private var showDetails = false
  @State private var detent: PresentationDetent = .medium

  private var valid: Bool {
    guard !product.name.clean.isEmpty, !product.unit.clean.isEmpty,
      let price = Int(priceText), price > 0,
      costText.isEmpty || (Int(costText).map { $0 >= 0 } ?? false),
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
        Section("Price") {
          LabeledContent("Selling price · RWF") {
            TextField("Amount", text: $priceText)
              .keyboardType(.numberPad).multilineTextAlignment(.trailing)
          }
        }
        Section {
          DisclosureGroup("More details", isExpanded: $showDetails) {
            LabeledContent("Purchase cost · RWF") {
              TextField("Optional", text: $costText)
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
            }
            LabeledContent("Low stock alert") {
              TextField("Optional", text: $lowStockText)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
            }
          }
        } footer: {
          Text("New products start with zero on hand. Use Receive stock to add quantities.")
        }
      }
      .navigationTitle("New product").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Create product", enabled: valid, action: save)
      }
      .onChange(of: showDetails) { _, expanded in if expanded { detent = .large } }
    }.presentationDetents([.medium, .large], selection: $detent)
  }

  private func save() {
    guard valid, let price = Int(priceText) else { return }
    var next = store.book
    var created = product
    created.name = product.name.clean
    created.unit = product.unit.clean
    created.quantity = 0
    created.price = price
    created.cost = Int(costText) ?? 0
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

  private var product: ShopProduct? {
    store.book.products.first { $0.id == productID }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Product") {
          NavigationLink {
            BusinessProductPicker(products: store.book.products) { selected in
              productID = selected.id
            }
          } label: {
            LabeledContent("Product", value: product?.name ?? "Choose a product")
          }
          if let product {
            LabeledContent("Currently on hand", value: "\(product.quantity.formatted()) \(product.unit)")
          }
        }
        Section("Quantity received") {
          LabeledContent("Add") {
            TextField("0", text: $quantity).keyboardType(.decimalPad)
              .multilineTextAlignment(.trailing)
          }
          if let product, let validQuantity {
            LabeledContent("On hand after", value: "\((product.quantity + validQuantity).formatted()) \(product.unit)")
              .fontWeight(.semibold)
          }
        }
      }
      .navigationTitle("Receive stock").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton("Receive stock", enabled: product.map { item in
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
    guard (next.products[index].quantity + amount).isFinite else { return }
    next.products[index].quantity += amount
    if store.save(next) { dismiss() }
  }
}

private struct BusinessProductPicker: View {
  let products: [ShopProduct]
  let onSelect: (ShopProduct) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""

  private var matches: [ShopProduct] {
    let text = query.clean
    return text.isEmpty ? products : products.filter {
      $0.name.localizedCaseInsensitiveContains(text)
    }
  }

  var body: some View {
    List {
      ForEach(matches) { product in
        Button {
          onSelect(product)
          dismiss()
        } label: {
          HStack {
            Text(product.name).foregroundStyle(.primary)
            Spacer()
            Text("\(product.quantity.formatted()) \(product.unit)")
              .font(.subheadline).foregroundStyle(.secondary)
          }
        }.buttonStyle(.plain)
      }
    }
    .navigationTitle("Choose product")
    .searchable(text: $query, prompt: "Search products")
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

private struct SaleDraftLine: Identifiable, Equatable {
  var id = UUID()
  var productID: UUID
  var quantity = "1"
}

private struct SaleForm: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var saleMode = "Products"
  @State private var lines = [SaleDraftLine]()
  @State private var customer = ""
  @State private var sellerID: UUID?
  @State private var amount = ""
  @State private var payment = "Cash"
  @State private var detent: PresentationDetent = .medium

  private var usesProducts: Bool {
    saleMode == "Products" && !store.book.products.isEmpty
  }

  private func product(for line: SaleDraftLine) -> ShopProduct? {
    store.book.products.first { $0.id == line.productID }
  }

  private func quantity(for line: SaleDraftLine) -> Double? {
    guard let value = Double(line.quantity.replacingOccurrences(of: ",", with: ".")),
      value.isFinite, value > 0 else { return nil }
    return value
  }

  private func lineAmount(_ line: SaleDraftLine) -> Int? {
    guard let product = product(for: line), let quantity = quantity(for: line) else { return nil }
    let value = (Double(product.price) * quantity).rounded()
    guard value.isFinite, value >= 0, value < Double(Int.max) else { return nil }
    return Int(value)
  }

  private var canSave: Bool {
    guard let total = Int(amount), total > 0,
      store.book.teamMembers.contains(where: { $0.id == sellerID }) else { return false }
    if usesProducts {
      guard !lines.isEmpty else { return false }
      var quantities = [UUID: Double]()
      for line in lines {
        guard let product = product(for: line), let count = quantity(for: line),
          lineAmount(line) != nil else { return false }
        quantities[product.id, default: 0] += count
      }
      for (id, count) in quantities {
        guard count.isFinite, let product = store.book.products.first(where: { $0.id == id }),
          count <= product.quantity else { return false }
      }
    }
    return true
  }

  var body: some View {
    NavigationStack {
      Form {
        if !store.book.products.isEmpty {
          Section {
            Picker("Record", selection: $saleMode) {
              Text("Products").tag("Products")
              Text("Amount only").tag("Amount only")
            }.pickerStyle(.segmented)
          }
        }
        if usesProducts {
          Section {
            ForEach($lines) { $line in
              if let selected = product(for: line) {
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
                  HStack {
                    Text("\(money(selected.price)) / \(selected.unit)")
                    Spacer()
                    Text("\(selected.quantity.formatted()) available")
                  }.font(.caption).foregroundStyle(.secondary)
                  HStack {
                    Text("Quantity")
                    Spacer()
                    TextField("1", text: $line.quantity)
                      .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                      .frame(width: 65)
                    Text(selected.unit).foregroundStyle(.secondary)
                    if let lineTotal = lineAmount(line) {
                      Text(money(lineTotal)).fontWeight(.semibold)
                        .frame(minWidth: 85, alignment: .trailing)
                    }
                  }
                }.padding(.vertical, 3)
              }
            }
            NavigationLink {
              BusinessProductPicker(products: store.book.products) { selected in
                lines.append(SaleDraftLine(productID: selected.id))
                detent = .large
              }
            } label: {
              Label("Add product", systemImage: "plus.circle.fill")
            }
          } header: {
            Text("Items")
          } footer: {
            Text("The quantities you sell are deducted from stock when you save.")
          }
        }
        Section("Sale") {
          LabeledContent("Total · RWF") {
            TextField("Amount", text: $amount).keyboardType(.numberPad)
              .multilineTextAlignment(.trailing).fontWeight(.semibold)
          }
          Picker("Paid by", selection: $payment) {
            ForEach(["Cash", "MTN MoMo", "Credit"], id: \.self) { Text($0) }
          }.pickerStyle(.segmented)
        }
        Section("People") {
          TextField("Customer (optional)", text: $customer)
            .textInputAutocapitalization(.words)
          Picker("Sold by", selection: $sellerID) {
            Text("Choose team member").tag(UUID?.none)
            ForEach(store.book.teamMembers) { member in
              Text(member.name).tag(Optional(member.id))
            }
          }
        }
        if payment == "MTN MoMo" {
          Section {
            Text("Paste the incoming MTN receipt in Sales to confirm this payment.")
              .font(.footnote).foregroundStyle(.secondary)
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
      .onChange(of: lines) { _, _ in suggestAmount() }
      .onChange(of: saleMode) { _, _ in
        if usesProducts { suggestAmount() } else { amount = "" }
      }
      .onAppear {
        sellerID = store.book.defaultTeamMemberID
        if store.book.products.isEmpty { saleMode = "Amount only" }
      }
    }.presentationDetents([.medium, .large], selection: $detent)
  }

  private func suggestAmount() {
    guard usesProducts, !lines.isEmpty else { amount = ""; return }
    var total = 0
    for line in lines {
      guard let value = lineAmount(line), total <= Int.max - value else {
        amount = ""
        return
      }
      total += value
    }
    amount = String(total)
  }

  private func save() {
    guard canSave, let total = Int(amount),
      let seller = store.book.teamMembers.first(where: { $0.id == sellerID }) else { return }
    var next = store.book
    var saleItems: [ShopSaleItem]?
    if usesProducts {
      saleItems = []
      for line in lines {
        guard let count = quantity(for: line),
          let index = next.products.firstIndex(where: { $0.id == line.productID })
        else { return }
        next.products[index].quantity -= count
        let selected = next.products[index]
        saleItems?.append(ShopSaleItem(productID: selected.id,
          productName: selected.name, quantity: count, unitPrice: selected.price))
      }
    }
    let isOutstanding = payment == "Credit" || payment == "MTN MoMo"
    next.sales.append(ShopSale(customer: customer.clean.isEmpty ? "Walk-in" : customer.clean,
                              seller: seller.name, payment: payment, total: total,
                              paid: isOutstanding ? 0 : total, items: saleItems))
    if store.save(next) { dismiss() }
  }
}
