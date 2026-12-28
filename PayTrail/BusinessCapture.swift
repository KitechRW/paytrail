import AppIntents
import Foundation
import SwiftUI

@MainActor final class BusinessCaptureInbox: ObservableObject {
  static let shared = BusinessCaptureInbox()
  @Published var pendingReport: StaffSaleReport?
  @Published var pendingPayment: Entry?
  @Published var issue: String?

  func resetQueue() {
    pendingReport = nil; pendingPayment = nil; issue = nil
  }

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
      issue = "Check the sale report format in Business Settings. Use Date: YYYY-MM-DD HH:mm and a unique Reference, or review the actual date for older reports. No sale was saved."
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
  @AppStorage("maskNumbers") private var maskNumbers = true
  @State private var report: StaffSaleReport
  @State private var dateConfirmed = false
  @State private var distinctSaleConfirmed = false
  @State private var sellerID: UUID?
  @State private var stagedProducts = [ShopProduct]()
  @State private var prices = [UUID: String]()
  @State private var stockCorrections = [UUID: String]()
  @State private var expandedStock = Set<UUID>()
  @State private var addingIndex: Int?
  @State private var newItem = BusinessProductDraft(product: ShopProduct(), new: true)
  @State private var customerPhone = ""
  @State private var customerID: UUID?

  private var products: [ShopProduct] { store.book.enabledCatalogItems + stagedProducts }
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
    store.book.permitsNewItem(newItem.product) && newItem.validated(against: store.book.products + stagedProducts) != nil
  }
  private var activeStockIDs: Set<UUID> {
    Set(report.items.compactMap { item in
      guard let selected = product(item.productID), selected.tracksStock else { return nil }
      return selected.id
    })
  }
  private var referenceAlreadyRecorded: Bool {
    report.reference.map { store.book.hasStaffReportReference($0) } ?? false
  }
  private var dateNeedsConfirmation: Bool {
    report.requiresDateReview || report.reference == nil || (report.reportedDate.map { $0 != report.date } ?? true)
  }
  private var possibleDuplicates: Int {
    store.book.sales.filter {
      $0.total == report.total
        && Calendar.current.isDate($0.date, inSameDayAs: report.date)
        && $0.customer.clean.localizedCaseInsensitiveCompare(report.customer.clean) == .orderedSame
    }.count
  }
  private var canSave: Bool {
    guard !referenceAlreadyRecorded, report.date <= Date(),
      (!dateNeedsConfirmation || dateConfirmed),
      (report.reference != nil || distinctSaleConfirmed),
      addingIndex == nil, selectedSeller != nil, !report.items.isEmpty,
      let calculatedTotal, calculatedTotal == report.total,
      report.payment != "Credit" || (report.customer.clean != "Walk-in"
        && !report.customer.clean.isEmpty) else { return false }
    for item in report.items {
      guard product(item.productID) != nil, item.quantity.isFinite, item.quantity > 0 else {
        return false
      }
    }
    for (id, text) in stockCorrections where !text.isEmpty && activeStockIDs.contains(id) {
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
      let match = store.book.enabledCatalogItems.first {
        $0.name.localizedCaseInsensitiveCompare(suggested.items[index].productName) == .orderedSame
      }
      suggested.items[index].productID = match?.id
      if match?.tracksStock == false, let name = report.servedBy {
        suggested.items[index].performerID = store.book.teamMembers.first {
          $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }?.id
      }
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
        if store.book.catalogMode == .empty {
          Section { Text("Enable products or services from Business Settings before importing a report.").foregroundStyle(.orange) }
        }
        Section("Sale identity") {
          if let reference = report.reference {
            LabeledContent("Report reference", value: privateLabel(reference, masked: maskNumbers))
            if referenceAlreadyRecorded {
              Label("Already recorded. This reference cannot create another sale, even if the earlier sale was cancelled.",
                    systemImage: "checkmark.circle.fill")
                .font(.footnote).foregroundStyle(brandAccent)
            }
          } else {
            Text("This report has no unique reference. Check Transactions before saving; an identical message can describe a different sale.")
              .font(.footnote).foregroundStyle(.secondary)
            if possibleDuplicates > 0 {
              Label("\(possibleDuplicates) possible matching sale(s) on this date. Review before saving.",
                    systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle("I checked this is a distinct sale", isOn: $distinctSaleConfirmed)
              .accessibilityIdentifier("business.report.confirmDistinct")
          }
          DatePicker("Sale date and time", selection: $report.date,
                     displayedComponents: [.date, .hourAndMinute])
            .accessibilityIdentifier("business.report.date")
          if report.date > Date() {
            Text("Choose a sale time that is not in the future.")
              .font(.footnote).foregroundStyle(.secondary)
          }
          if !Calendar.current.isDateInToday(report.date) &&
              report.items.contains(where: { product($0.productID)?.tracksStock != false }) {
            Text("Historical product costs are not taken from today's catalog. Net profit remains incomplete for this report.")
              .font(.footnote).foregroundStyle(.secondary)
          }
          if dateNeedsConfirmation {
            Text(report.reportedDate == nil
              ? "No sale date was supplied. Choose when the sale actually happened, not when you received this message."
              : "Confirm when the sale actually happened.")
              .font(.footnote).foregroundStyle(.secondary)
            Toggle("Actual sale time confirmed", isOn: $dateConfirmed)
              .accessibilityIdentifier("business.report.confirmDate")
          }
        }
        Section("Report total") {
          LabeledContent("Reported", value: money(report.total))
          LabeledContent("From items", value: calculatedTotal.map(money) ?? "Check items")
          if let calculatedTotal, calculatedTotal != report.total {
            Label("Difference: \(money(abs(report.total - calculatedTotal))). Check quantities or unit prices.",
                  systemImage: "exclamationmark.circle.fill")
              .font(.footnote).foregroundStyle(.orange)
          }
        }
        reportedItemsSection
        if addingIndex != nil {
          Section("Add item") {
            BusinessProductFields(draft: $newItem, allowsTypeSelection: store.book.catalogMode == .mixed)
            HStack {
              Button("Cancel") { addingIndex = nil }.buttonStyle(.borderless)
              Spacer()
              Button("Add to report") { addProduct() }.buttonStyle(.borderless).disabled(!canAddProduct)
            }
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
            Button(known.name + (known.phone.isEmpty ? "" : " · " + privateLabel(known.phone, masked: maskNumbers))) {
              report.customer = known.name
              customerPhone = known.phone
              customerID = known.id
            }
          }
          Picker("Recorded by", selection: $sellerID) {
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
      .disabled(referenceAlreadyRecorded)
      .onChange(of: report.date) { _, _ in dateConfirmed = false; distinctSaleConfirmed = false }
      .onChange(of: report.customer) { _, _ in distinctSaleConfirmed = false }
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

  private var reportedItemsSection: some View {
        Section("Reported items") {
          ForEach(report.items.indices, id: \.self) { index in
            let item = report.items[index]
            VStack(alignment: .leading, spacing: 8) {
              Text(item.productName).font(.headline)
              Picker("Item", selection: $report.items[index].productID) {
                Text("Choose an item").tag(UUID?.none)
                ForEach(products) { product in
                  Text(product.tracksStock ? product.name : "\(product.name) · Service").tag(Optional(product.id))
                }
              }
              if item.productID == nil && store.book.catalogMode != .empty {
                Button("Add \(item.productName) to catalog") {
                  addingIndex = index
                  let service = store.book.catalogMode.prefersService
                  newItem = BusinessProductDraft(product: ShopProduct(name: item.productName,
                    unit: service ? "service" : "piece", isService: service ? true : nil), new: true)
                  newItem.price = prices[item.id] ?? ""
                }
              }
              if product(item.productID)?.tracksStock != false {
                LabeledContent("Quantity") {
                  TextField("1", value: $report.items[index].quantity, format: .number)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
              } else if item.quantity != 1 {
                Text("\(item.quantity.formatted()) sessions reported")
                  .font(.caption).foregroundStyle(.secondary)
              }
              LabeledContent(product(item.productID)?.tracksStock == false ? "Service price · RWF" : "Unit price · RWF") {
                TextField("Price", text: Binding(
                  get: { prices[item.id] ?? "" },
                  set: { prices[item.id] = $0 }
                )).keyboardType(.numberPad).multilineTextAlignment(.trailing)
              }
              if let selected = product(item.productID), !selected.tracksStock {
                if let duration = selected.durationMinutes {
                  Label("\(duration) min", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                }
                if let name = report.servedBy, !store.book.teamMembers.contains(where: {
                  $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
                }) {
                  Text("Report names \(name) as the service provider. Select the appropriate team member.")
                    .font(.caption).foregroundStyle(.orange)
                }
                if store.book.teamMembers.count > 1 {
                  Picker("Served by", selection: $report.items[index].performerID) {
                    Text("Same as recorder").tag(UUID?.none)
                    ForEach(store.book.teamMembers) { member in
                      Text(member.name).tag(Optional(member.id))
                    }
                  }
                }
              } else if let product = product(item.productID) {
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
  }

  private func addProduct() {
    guard let index = addingIndex, store.book.permitsNewItem(newItem.product),
      let created = newItem.validated(against: store.book.products + stagedProducts) else { return }
    stagedProducts.append(created)
    report.items[index].productID = created.id
    if !created.tracksStock, let name = report.servedBy {
      report.items[index].performerID = store.book.teamMembers.first {
        $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
      }?.id
    }
    prices[report.items[index].id] = String(created.price)
    addingIndex = nil
    newItem = BusinessProductDraft(product: ShopProduct(), new: true)
  }

  private func save() {
    guard canSave, let seller = selectedSeller, let total = calculatedTotal else { return }
    var next = store.book
    let saleID = UUID()
    var items = report.items
    for index in items.indices {
      guard let price = BusinessSaleMath.parseRWF(prices[items[index].id] ?? "") else { return }
      items[index].unitPrice = price
      if product(items[index].productID)?.tracksStock == false {
        let performer = store.book.teamMembers.first { $0.id == items[index].performerID } ?? seller
        items[index].performerID = performer.id
        items[index].performerName = performer.name
      } else {
        items[index].performerID = nil
        items[index].performerName = nil
      }
    }
    var corrections = [UUID: Double]()
    for (id, text) in stockCorrections where !text.isEmpty && activeStockIDs.contains(id) {
      guard let count = Double(text.replacingOccurrences(of: ",", with: ".")) else { return }
      corrections[id] = count
    }
    guard BusinessSaleMath.total(items) == total else { return }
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
    let sale = ShopSale(id: saleID, date: report.date,
      customer: name.isEmpty ? "Walk-in" : name, seller: seller.name,
      payment: report.payment, total: total,
      paid: report.payment == "Cash" ? total : 0,
      items: items, customerID: linkedCustomerID,
      customerPhone: phone.isEmpty ? nil : phone,
      staffReportReference: report.reference)
    // This checks the same reference again and applies stock plus sale atomically.
    // A duplicate or rejected report leaves the local snapshot unchanged.
    guard next.recordStaffSale(sale, stagedProducts: stagedProducts,
      corrections: corrections, actor: seller) else {
      store.error = referenceAlreadyRecorded
        ? "This report reference has already been recorded."
        : "The report could not be saved. Check its details; no records have changed."
      return
    }
    if store.save(next) { dismiss() }
  }
}

struct SalePaymentReview: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  @AppStorage("maskNumbers") private var maskNumbers = true
  let receipt: Entry
  let preferredTarget: String?
  @State private var selectedTarget: String?
  @State private var selectedCreditSaleID: UUID?
  @State private var partialCustomerName = ""
  @State private var partialCustomerPhone = ""

  init(store: BusinessStore, receipt: Entry, preferredTarget: String? = nil) {
    self.store = store; self.receipt = receipt; self.preferredTarget = preferredTarget
  }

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
      !$0.isCancelled && $0.payment == "MTN MoMo" && $0.balanceDue >= receipt.amount
    }.sorted { $0.date > $1.date }
  }

  private func creditDue(_ customer: ShopCustomer) -> Int {
    store.book.sales.filter {
      !$0.isCancelled && $0.customerID == customer.id && $0.payment == "Credit"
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
      !$0.isCancelled && store.book.isUnlinkedCredit($0) && $0.balanceDue >= receipt.amount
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
      !$0.isCancelled && $0.customerID == selectedCustomer.id && $0.payment == "Credit" && $0.balanceDue > 0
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
          LabeledContent("From", value: receipt.payee.isEmpty ? "Not named" : privateLabel(receipt.payee, masked: maskNumbers))
          if let id = receipt.confirmationID { LabeledContent("Transaction ID", value: privateLabel(id, masked: maskNumbers)) }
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
            Text("You can match an unassigned receipt from Transactions later. It does not create another sale.")
          }
        }
      }
      .navigationTitle("Match MTN payment").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
      .onAppear {
        if let preferredTarget {
          selectedTarget = preferredTarget
          if !canLink { selectedTarget = nil }
          // A repayment opened from a credit record must be reviewed explicitly.
          return
        }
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
      !next.sales[index].isCancelled, next.sales[index].payment == "MTN MoMo",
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
        !$0.isCancelled && $0.customerID == id && $0.payment == "Credit" && $0.balanceDue > 0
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
      guard let index = next.sales.firstIndex(where: { $0.id == id && !$0.isCancelled }) else { continue }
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
