import AppIntents
import Foundation
import SwiftUI

struct StaffSaleReport: Identifiable, Equatable {
  var id = UUID()
  var date = Date()
  var customer = "Walk-in"
  var seller = ""
  var payment = "Cash"
  var total = 0
  var items = [ShopSaleItem]()

  static func parse(_ message: String) -> StaffSaleReport? {
    guard message.count <= 4000 else { return nil }
    let lines = message.components(separatedBy: .newlines).map(\.clean).filter { !$0.isEmpty }
    guard let first = lines.first?.uppercased(), first == "SALE REPORT" || first == "SHOP SALE" else {
      return nil
    }

    var fields = [String: String]()
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let key = String(line[..<colon]).clean.lowercased()
      let value = String(line[line.index(after: colon)...]).clean
      if !value.isEmpty { fields[key] = value }
    }
    guard let seller = (fields["seller"] ?? fields["staff"])?.clean, !seller.isEmpty,
      let itemText = fields["items"],
      let total = parseAmount(fields["total"] ?? ""), total > 0
    else { return nil }

    let items = itemText.split(whereSeparator: { $0 == ";" || $0 == "|" })
      .compactMap { parseItem(String($0).clean) }
    guard !items.isEmpty, items.count <= 50 else { return nil }
    return StaffSaleReport(
      customer: fields["customer"]?.clean.isEmpty == false ? fields["customer"]!.clean : "Walk-in",
      seller: seller,
      payment: fields["payment"]?.clean.isEmpty == false ? fields["payment"]!.clean : "Cash",
      total: total,
      items: items
    )
  }

  private static func parseAmount(_ text: String) -> Int? {
    let digits = text.replacingOccurrences(of: ",", with: "")
      .replacingOccurrences(of: " ", with: "")
      .replacingOccurrences(of: "RWF", with: "", options: .caseInsensitive)
      .replacingOccurrences(of: "FRW", with: "", options: .caseInsensitive)
    return Int(digits)
  }

  private static func parseItem(_ text: String) -> ShopSaleItem? {
    let pattern = #"^(.+?)\s+[x×]\s*([0-9]+(?:\.[0-9]+)?)(?:\s*@\s*([0-9,]+))?$"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let nameRange = Range(match.range(at: 1), in: text),
      let quantityRange = Range(match.range(at: 2), in: text),
      let quantity = Double(text[quantityRange]), quantity > 0, quantity <= 100_000
    else { return nil }
    let price = Range(match.range(at: 3), in: text).flatMap { Int(text[$0].replacingOccurrences(of: ",", with: "")) }
    let name = String(text[nameRange]).clean
    guard !name.isEmpty else { return nil }
    return ShopSaleItem(productName: name, quantity: quantity, unitPrice: price)
  }
}

@MainActor final class BusinessCaptureInbox: ObservableObject {
  static let shared = BusinessCaptureInbox()
  @Published var pendingReport: StaffSaleReport?
  @Published var pendingPayment: Entry?
  @Published var issue: String?

  func receive(_ message: String) {
    if StaffSaleReport.parse(message) != nil {
      receiveReport(message)
    } else if MoneyMessage.parse(message) != nil {
      receivePayment(message)
    } else {
      issue = "This is not a supported staff sale report or incoming MTN payment SMS. Nothing was saved."
    }
  }

  func receiveReport(_ message: String) {
    guard pendingReport == nil, pendingPayment == nil else {
      issue = "Finish reviewing the current capture before importing another."
      return
    }
    guard let report = StaffSaleReport.parse(message) else {
      issue = "Use the sale report format shown in Business → Sales. No sale was saved."
      return
    }
    pendingReport = report
  }

  func receivePayment(_ message: String) {
    guard pendingReport == nil, pendingPayment == nil else {
      issue = "Finish reviewing the current capture before importing another."
      return
    }
    guard let receipt = MoneyMessage.parse(message), receipt.status == "Successful",
      receipt.direction == "Income", receipt.institution == .momo
    else {
      issue = "This is not a supported successful incoming MTN MoMo receipt. No sale was changed."
      return
    }
    pendingPayment = receipt
  }
}

struct ImportShopSaleReport: AppIntent {
  static var title: LocalizedStringResource = "Capture shop sale report"
  static var openAppWhenRun = true
  @Parameter(title: "Sale report text") var report: String

  @MainActor func perform() async throws -> some IntentResult {
    BusinessCaptureInbox.shared.receiveReport(report)
    return .result()
  }
}

struct PayTrailBusinessShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ImportShopSaleReport(),
      phrases: ["Capture a shop sale with \(.applicationName)", "Import a sale report with \(.applicationName)"],
      shortTitle: "Capture sale report",
      systemImageName: "storefront"
    )
  }
}

struct SaleReportReview: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @State private var report: StaffSaleReport
  @State private var sellerID: UUID?
  @State private var stagedProducts = [ShopProduct]()
  @State private var prices = [UUID: String]()
  @State private var stockCorrections = [UUID: String]()
  @State private var expandedStock = Set<UUID>()
  @State private var addingIndex: Int?
  @State private var newName = ""
  @State private var newUnit = "piece"
  @State private var newCost = ""
  @State private var newPrice = ""
  @State private var newLowStock = "0"
  @State private var customerPhone = ""
  @State private var customerID: UUID?

  private var products: [ShopProduct] { store.book.products + stagedProducts }
  private var selectedSeller: ShopTeamMember? {
    store.book.teamMembers.first { $0.id == sellerID }
  }
  private func product(_ id: UUID?) -> ShopProduct? {
    products.first { $0.id == id }
  }
  private func quantity(_ id: UUID) -> Double {
    report.items.filter { $0.productID == id }.reduce(0) { $0 + $1.quantity }
  }
  private var calculatedTotal: Int? {
    let items = report.items.map { item -> ShopSaleItem in
      var priced = item
      priced.unitPrice = BusinessSaleMath.parseRWF(prices[item.id] ?? "")
      return priced
    }
    return BusinessSaleMath.total(items)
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
    guard selectedSeller != nil, !report.items.isEmpty,
      let calculatedTotal, calculatedTotal == report.total,
      report.payment != "Credit" || (report.customer.clean != "Walk-in"
        && !report.customer.clean.isEmpty) else { return false }
    for item in report.items {
      guard product(item.productID) != nil, item.quantity.isFinite, item.quantity > 0 else {
        return false
      }
    }
    for (id, text) in stockCorrections where !text.isEmpty {
      guard let count = Double(text.replacingOccurrences(of: ",", with: ".")),
        count.isFinite, count >= quantity(id) else { return false }
    }
    return true
  }

  init(store: BusinessStore, report: StaffSaleReport) {
    self.store = store
    var suggested = report
    var initialPrices = [UUID: String]()
    for index in suggested.items.indices {
      let match = store.book.products.first {
        $0.name.localizedCaseInsensitiveCompare(suggested.items[index].productName) == .orderedSame
      }
      suggested.items[index].productID = match?.id
      if let value = suggested.items[index].unitPrice ?? match?.price {
        initialPrices[suggested.items[index].id] = String(value)
      }
    }
    let method = report.payment.lowercased()
    suggested.payment = method.contains("credit") ? "Credit" :
      method.contains("momo") ? "MTN MoMo" : "Cash"
    _report = State(initialValue: suggested)
    _prices = State(initialValue: initialPrices)
    _sellerID = State(initialValue: store.book.teamMembers.first {
      $0.name.localizedCaseInsensitiveCompare(report.seller.clean) == .orderedSame
    }?.id)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Report total") {
          LabeledContent("Reported", value: money(report.total))
          LabeledContent("From products", value: calculatedTotal.map(money) ?? "Check items")
          if let calculatedTotal, calculatedTotal != report.total {
            Label("Difference: \(money(abs(report.total - calculatedTotal))). Check quantities or unit prices.",
                  systemImage: "exclamationmark.circle.fill")
              .font(.footnote).foregroundStyle(.orange)
          }
        }
        Section("Products") {
          ForEach(report.items.indices, id: \.self) { index in
            let item = report.items[index]
            VStack(alignment: .leading, spacing: 8) {
              Text(item.productName).font(.headline)
              Picker("Product", selection: $report.items[index].productID) {
                Text("Choose a product").tag(UUID?.none)
                ForEach(products) { product in
                  Text(product.name).tag(Optional(product.id))
                }
              }
              if item.productID == nil {
                Button("Add \(item.productName) as a product") {
                  addingIndex = index
                  newName = item.productName
                  newPrice = prices[item.id] ?? ""
                }
              }
              LabeledContent("Quantity") {
                TextField("1", value: $report.items[index].quantity, format: .number)
                  .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
              }
              LabeledContent("Unit price · RWF") {
                TextField("Price", text: Binding(
                  get: { prices[item.id] ?? "" },
                  set: { prices[item.id] = $0 }
                )).keyboardType(.numberPad).multilineTextAlignment(.trailing)
              }
              if let product = product(item.productID) {
                let count = quantity(product.id)
                let short = product.stockNeedsCount == true || count > product.quantity
                if short {
                  Text("Stock needs update").font(.caption).foregroundStyle(.orange)
                  Button(expandedStock.contains(product.id) ? "Hide stock update" :
                    "Update stock now") {
                    if expandedStock.contains(product.id) {
                      expandedStock.remove(product.id)
                      stockCorrections[product.id] = nil
                    } else { expandedStock.insert(product.id) }
                  }
                  if expandedStock.contains(product.id) {
                    LabeledContent("Available before sale") {
                      TextField("Quantity", text: Binding(
                        get: { stockCorrections[product.id] ?? "" },
                        set: { stockCorrections[product.id] = $0 }
                      )).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    Text("At least \(count.formatted()) \(product.unit) before this sale.")
                      .font(.caption).foregroundStyle(.secondary)
                  }
                }
              }
            }.padding(.vertical, 3)
          }
        }
        if addingIndex != nil {
          Section("Add product") {
            TextField("Product name", text: $newName)
            TextField("Unit, e.g. piece", text: $newUnit)
            LabeledContent("Purchase · RWF") {
              TextField("Cost", text: $newCost).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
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
            Button("Add to report") { addProduct() }.disabled(!canAddProduct)
          }
        }
        Section("People and payment") {
          TextField("Customer name", text: $report.customer)
            .textInputAutocapitalization(.words)
          TextField("Customer phone · optional", text: $customerPhone).keyboardType(.phonePad)
          BusinessContactButton { choice in
            report.customer = choice.name
            customerPhone = choice.phone
            customerID = nil
          }
          ForEach(Array(store.book.recentCustomers.filter {
            report.customer.clean.isEmpty || $0.name.localizedCaseInsensitiveContains(report.customer.clean)
          }.prefix(3))) { known in
            Button(known.name + (known.phone.isEmpty ? "" : " · " + known.phone)) {
              report.customer = known.name
              customerPhone = known.phone
              customerID = known.id
            }
          }
          Picker("Sold by", selection: $sellerID) {
            Text("Choose team member").tag(UUID?.none)
            ForEach(store.book.teamMembers) { member in
              Text(member.name).tag(Optional(member.id))
            }
          }
          Picker("Payment", selection: $report.payment) {
            ForEach(["Cash", "MTN MoMo", "Credit"], id: \.self) { Text($0) }
          }.pickerStyle(.segmented)
        }
      }
      .navigationTitle("Review sale report").navigationBarTitleDisplayMode(.inline)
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
    }.presentationDetents([.large])
  }

  private func addProduct() {
    guard canAddProduct, let index = addingIndex,
      let cost = BusinessSaleMath.parseRWF(newCost),
      let price = BusinessSaleMath.parseRWF(newPrice),
      let lowStock = Double(newLowStock.replacingOccurrences(of: ",", with: ".")) else { return }
    let created = ShopProduct(name: newName.clean, unit: newUnit.clean,
      quantity: 0, cost: cost, price: price, lowStock: lowStock)
    stagedProducts.append(created)
    report.items[index].productID = created.id
    prices[report.items[index].id] = String(price)
    addingIndex = nil
    newName = ""
    newUnit = "piece"
    newCost = ""
    newPrice = ""
    newLowStock = "0"
  }

  private func save() {
    guard canSave, let seller = selectedSeller, let total = calculatedTotal else { return }
    var next = store.book
    next.products.append(contentsOf: stagedProducts)
    var items = report.items
    for index in items.indices {
      guard let price = BusinessSaleMath.parseRWF(prices[items[index].id] ?? "") else { return }
      items[index].unitPrice = price
    }
    var corrections = [UUID: Double]()
    for (id, text) in stockCorrections where !text.isEmpty {
      guard let count = Double(text.replacingOccurrences(of: ",", with: ".")) else { return }
      corrections[id] = count
    }
    guard BusinessSaleMath.total(items) == total,
      BusinessSaleMath.applyStock(&items, to: &next.products,
                                  correctedBeforeSale: corrections) else { return }
    next.resolveStockFlags(for: Set(corrections.keys))
    let name = report.customer.clean
    let phone = customerPhone.clean
    var linkedCustomerID: UUID?
    if !name.isEmpty && name != "Walk-in" {
      if let known = (next.customers ?? []).first(where: {
        ($0.id == customerID || (!phone.isEmpty && $0.name == name && $0.phone == phone))
          && $0.name == name && $0.phone == phone
      }) { linkedCustomerID = known.id }
      else {
        let created = ShopCustomer(name: name, phone: phone)
        next.customers = (next.customers ?? []) + [created]
        linkedCustomerID = created.id
      }
    }
    next.sales.append(ShopSale(date: report.date,
      customer: name.isEmpty ? "Walk-in" : name, seller: seller.name,
      payment: report.payment, total: total,
      paid: report.payment == "Cash" ? total : 0,
      items: items, customerID: linkedCustomerID,
      customerPhone: phone.isEmpty ? nil : phone))
    if store.save(next) { dismiss() }
  }
}

struct SalePaymentReview: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  let receipt: Entry
  @State private var selectedTarget: String?
  @State private var selectedCreditSaleID: UUID?
  @State private var partialCustomerName = ""
  @State private var partialCustomerPhone = ""

  private var reference: String? {
    receipt.paymentReference ?? (receipt.reference.isEmpty ? nil : receipt.reference)
  }

  private func sameReceipt(_ other: Entry) -> Bool {
    if let id = receipt.confirmationID { return other.confirmationID == id }
    if let reference { return other.paymentReference == reference && other.amount == receipt.amount }
    return other.amount == receipt.amount && other.payee == receipt.payee
      && abs(other.date.timeIntervalSince(receipt.date)) < 1
  }

  private var alreadyLinked: Bool {
    store.book.hasPaymentReceipt(transactionID: receipt.confirmationID,
      reference: reference, amount: receipt.amount, date: receipt.date,
      payerName: receipt.payee)
  }

  private var directSales: [ShopSale] {
    guard !alreadyLinked else { return [] }
    return store.book.sales.filter {
      $0.payment == "MTN MoMo" && $0.balanceDue >= receipt.amount
    }.sorted { $0.date > $1.date }
  }

  private func creditDue(_ customer: ShopCustomer) -> Int {
    store.book.sales.filter {
      $0.customerID == customer.id && $0.payment == "Credit"
    }.reduce(0) { $0 + $1.balanceDue }
  }

  private var creditCustomers: [ShopCustomer] {
    guard !alreadyLinked else { return [] }
    return (store.book.customers ?? []).filter {
      creditDue($0) >= receipt.amount
    }.sorted { $0.name < $1.name }
  }

  private var earlierCredits: [ShopSale] {
    guard !alreadyLinked else { return [] }
    return store.book.sales.filter {
      $0.payment == "Credit" && $0.customerID == nil
        && $0.balanceDue >= receipt.amount
    }.sorted { $0.date > $1.date }
  }

  private var selectedCustomer: ShopCustomer? {
    guard let selectedTarget, selectedTarget.hasPrefix("customer:"),
      let id = UUID(uuidString: String(selectedTarget.dropFirst("customer:".count)))
    else { return nil }
    return creditCustomers.first { $0.id == id }
  }

  private var selectedCustomerSales: [ShopSale] {
    guard let selectedCustomer else { return [] }
    return store.book.sales.filter {
      $0.customerID == selectedCustomer.id && $0.payment == "Credit" && $0.balanceDue > 0
    }.sorted { $0.date < $1.date }
  }

  private var strongTargets: [String] {
    guard receipt.confirmationID != nil || reference != nil,
      !receipt.payee.clean.isEmpty else { return [] }
    let name = receipt.payee.clean
    let direct = directSales.filter {
      $0.customer.localizedCaseInsensitiveCompare(name) == .orderedSame
        && $0.balanceDue == receipt.amount
        && abs($0.date.timeIntervalSince(receipt.date)) <= 1800
    }.map { "sale:" + $0.id.uuidString }
    let credit = creditCustomers.filter {
      $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
    }.map { "customer:" + $0.id.uuidString }
    let earlier = earlierCredits.filter {
      $0.customer.localizedCaseInsensitiveCompare(name) == .orderedSame
    }.map { "sale:" + $0.id.uuidString }
    return direct + credit + earlier
  }

  private var plausibleTargets: [String] {
    let name = receipt.payee.clean
    guard !name.isEmpty else { return [] }
    return directSales.filter {
      $0.customer.localizedCaseInsensitiveCompare(name) == .orderedSame
    }.map { "sale:" + $0.id.uuidString }
      + creditCustomers.filter {
        $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
      }.map { "customer:" + $0.id.uuidString }
      + earlierCredits.filter {
        $0.customer.localizedCaseInsensitiveCompare(name) == .orderedSame
      }.map { "sale:" + $0.id.uuidString }
  }

  private var canLink: Bool {
    guard let selectedTarget, !alreadyLinked else { return false }
    if selectedTarget.hasPrefix("customer:"),
      let id = UUID(uuidString: String(selectedTarget.dropFirst("customer:".count))),
      let customer = creditCustomers.first(where: { $0.id == id }) {
      return creditDue(customer) >= receipt.amount &&
        (selectedCreditSaleID == nil || selectedCustomerSales.contains {
          $0.id == selectedCreditSaleID && $0.balanceDue >= receipt.amount
        })
    }
    if selectedTarget.hasPrefix("sale:"),
      let id = UUID(uuidString: String(selectedTarget.dropFirst("sale:".count))),
      let sale = (directSales + earlierCredits).first(where: { $0.id == id }) {
      return sale.balanceDue >= receipt.amount
        && (sale.payment == "Credit" || sale.balanceDue == receipt.amount
          || sale.customerID != nil || (!partialCustomerName.clean.isEmpty
            && partialCustomerName.clean.localizedCaseInsensitiveCompare("Walk-in") != .orderedSame))
    }
    return false
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("MTN MoMo received") {
          LabeledContent("Amount", value: money(receipt.amount))
          LabeledContent("From", value: receipt.payee.isEmpty ? "Not named" : receipt.payee)
          if let id = receipt.confirmationID { LabeledContent("Transaction ID", value: id) }
          LabeledContent("Date", value: receipt.date.formatted(date: .abbreviated, time: .shortened))
        }
        if alreadyLinked {
          Section {
            Label("This receipt is already matched.", systemImage: "checkmark.circle.fill")
          }
        } else {
          Section("Apply payment to") {
            Picker("Match", selection: $selectedTarget) {
              Text("Choose a sale or credit").tag(String?.none)
              if !directSales.isEmpty {
                Section("Sales awaiting MTN") {
                  ForEach(directSales) { sale in
                    Text("\(sale.customer) · \(money(sale.balanceDue)) due")
                      .tag(Optional("sale:" + sale.id.uuidString))
                  }
                }
              }
              if !creditCustomers.isEmpty {
                Section("Customer credit") {
                  ForEach(creditCustomers) { customer in
                    Text("\(customer.name) · \(money(creditDue(customer))) owed")
                      .tag(Optional("customer:" + customer.id.uuidString))
                  }
                }
              }
              if !earlierCredits.isEmpty {
                Section("Earlier credit sales") {
                  ForEach(earlierCredits) { sale in
                    Text("\(sale.customer) · \(money(sale.balanceDue)) owed")
                      .tag(Optional("sale:" + sale.id.uuidString))
                  }
                }
              }
            }
            if selectedCustomerSales.count > 1 {
              Picker("Credit sale", selection: $selectedCreditSaleID) {
                Text("Oldest unpaid first").tag(UUID?.none)
                ForEach(selectedCustomerSales.filter { $0.balanceDue >= receipt.amount }) { sale in
                  Text("\(sale.date.formatted(date: .abbreviated, time: .omitted)) · \(money(sale.balanceDue)) due")
                    .tag(Optional(sale.id))
                }
              }
            }
            if let selectedTarget, selectedTarget.hasPrefix("sale:"),
              let id = UUID(uuidString: String(selectedTarget.dropFirst("sale:".count))),
              let sale = directSales.first(where: { $0.id == id }),
              receipt.amount < sale.balanceDue && sale.customerID == nil {
              Text("A partial payment needs a customer for the remaining credit.")
                .font(.footnote).foregroundStyle(.orange)
              TextField("Customer name", text: $partialCustomerName)
                .textInputAutocapitalization(.words)
              TextField("Customer phone · optional", text: $partialCustomerPhone)
                .keyboardType(.phonePad)
              BusinessContactButton { choice in
                partialCustomerName = choice.name
                partialCustomerPhone = choice.phone
              }
            }
            Text("The amount may be a partial credit repayment. Check the sender before applying it.")
              .font(.footnote).foregroundStyle(.secondary)
            Button("Apply payment") { link() }.disabled(!canLink)
          }
          Section {
            Button("Keep receipt unassigned") { keepUnassigned() }
              .disabled((store.book.unassignedPayments ?? []).contains(where: sameReceipt))
          } footer: {
            Text("You can match an unassigned receipt from Sales later. It does not create another sale.")
          }
        }
      }
      .navigationTitle("Match MTN payment").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
      .onAppear {
        if strongTargets.count == 1 && plausibleTargets.count == 1 {
          selectedTarget = strongTargets[0]
          if canLink { link(automatic: true) }
        }
      }
      .onChange(of: selectedTarget) { _, _ in selectedCreditSaleID = nil }
    }.presentationDetents([.medium, .large])
  }

  private func keepUnassigned() {
    guard !alreadyLinked,
      !(store.book.unassignedPayments ?? []).contains(where: sameReceipt) else { return }
    var next = store.book
    next.unassignedPayments = (next.unassignedPayments ?? []) + [receipt]
    if store.save(next) { dismiss() }
  }

  private func link(automatic: Bool = false) {
    guard canLink, let selectedTarget else { return }
    var next = store.book
    if selectedTarget.hasPrefix("sale:"),
      let id = UUID(uuidString: String(selectedTarget.dropFirst("sale:".count))),
      let index = next.sales.firstIndex(where: { $0.id == id }),
      next.sales[index].payment == "MTN MoMo",
      next.sales[index].balanceDue > receipt.amount && next.sales[index].customerID == nil {
      let name = partialCustomerName.clean
      let phone = partialCustomerPhone.clean
      guard !name.isEmpty, name.localizedCaseInsensitiveCompare("Walk-in") != .orderedSame else { return }
      let customer = (next.customers ?? []).first {
        !phone.isEmpty && $0.name == name && $0.phone == phone
      } ?? ShopCustomer(name: name, phone: phone)
      if !(next.customers ?? []).contains(where: { $0.id == customer.id }) {
        next.customers = (next.customers ?? []) + [customer]
      }
      next.sales[index].customerID = customer.id
      next.sales[index].customer = customer.name
      next.sales[index].customerPhone = phone.isEmpty ? nil : phone
    }
    var remaining = receipt.amount
    let saleIDs: [UUID]
    if selectedTarget.hasPrefix("customer:"),
      let id = UUID(uuidString: String(selectedTarget.dropFirst("customer:".count))) {
      let eligible = next.sales.filter {
        $0.customerID == id && $0.payment == "Credit" && $0.balanceDue > 0
      }.sorted { $0.date < $1.date }
      if let selectedCreditSaleID, eligible.contains(where: {
        $0.id == selectedCreditSaleID && $0.balanceDue >= receipt.amount
      }) { saleIDs = [selectedCreditSaleID] }
      else { saleIDs = eligible.map(\.id) }
    } else if selectedTarget.hasPrefix("sale:"),
      let id = UUID(uuidString: String(selectedTarget.dropFirst("sale:".count))) {
      saleIDs = [id]
    } else { return }
    for id in saleIDs where remaining > 0 {
      guard let index = next.sales.firstIndex(where: { $0.id == id }) else { continue }
      let applied = min(remaining, next.sales[index].balanceDue)
      guard applied > 0 else { continue }
      next.sales[index].paid += applied
      if next.sales[index].payment == "MTN MoMo" && next.sales[index].balanceDue > 0 {
        next.sales[index].payment = "Credit"
      }
      next.sales[index].paymentReceipts = (next.sales[index].paymentReceipts ?? [])
        + [SalePaymentReceipt(amount: applied, date: receipt.date,
          transactionID: receipt.confirmationID, reference: reference,
          method: "MTN MoMo", payerName: receipt.payee, sourceAmount: receipt.amount)]
      remaining -= applied
    }
    guard remaining == 0 else { return }
    next.unassignedPayments?.removeAll(where: sameReceipt)
    if store.save(next) {
      if automatic { BusinessCaptureInbox.shared.issue = "MTN payment matched to the open sale or customer credit." }
      dismiss()
    }
  }
}
