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

  private var selectedSeller: ShopTeamMember? {
    store.book.teamMembers.first { $0.id == sellerID }
  }

  private var stockIssue: String? {
    var quantities = [UUID: Double]()
    for item in report.items {
      guard item.quantity.isFinite, item.quantity > 0 else { return "Check the item quantities." }
      if let id = item.productID { quantities[id, default: 0] += item.quantity }
    }
    for (id, count) in quantities {
      guard let product = store.book.products.first(where: { $0.id == id }) else {
        return "A matched product is no longer in stock. Choose another stock item."
      }
      if !count.isFinite || count > product.quantity {
        return "Not enough \(product.name) on hand for this sale."
      }
    }
    return nil
  }

  init(store: BusinessStore, report: StaffSaleReport) {
    self.store = store
    var suggested = report
    for index in suggested.items.indices {
      suggested.items[index].productID = store.book.products.first {
        $0.name.localizedCaseInsensitiveCompare(suggested.items[index].productName) == .orderedSame
      }?.id
    }
    _report = State(initialValue: suggested)
    _sellerID = State(initialValue: store.book.teamMembers.first {
      $0.name.localizedCaseInsensitiveCompare(report.seller.clean) == .orderedSame
    }?.id)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Check the sale") {
          LabeledContent("Customer") {
            TextField("Walk-in", text: $report.customer).multilineTextAlignment(.trailing)
          }
          Picker("Sold by", selection: $sellerID) {
            Text("Choose team member").tag(UUID?.none)
            ForEach(store.book.teamMembers) { member in
              Text(member.name).tag(Optional(member.id))
            }
          }
          if selectedSeller == nil {
            Label("“\(report.seller)” is not in your team. Choose a person before saving.",
                  systemImage: "person.crop.circle.badge.exclamationmark")
              .font(.footnote).foregroundStyle(.orange)
            NavigationLink("Manage team") { BusinessTeamSettings(store: store) }
          }
          LabeledContent("Total · RWF") {
            TextField("Amount", value: $report.total, format: .number)
              .keyboardType(.numberPad).multilineTextAlignment(.trailing)
          }
          LabeledContent("Payment") {
            TextField("Method", text: $report.payment).multilineTextAlignment(.trailing)
          }
          LabeledContent("Reported", value: report.date.formatted(date: .abbreviated, time: .shortened))
        }
        Section("Products and stock") {
          ForEach(report.items.indices, id: \.self) { index in
            VStack(alignment: .leading, spacing: 8) {
              TextField("Product name", text: $report.items[index].productName).font(.headline)
              LabeledContent("Quantity") {
                TextField("0", value: $report.items[index].quantity, format: .number)
                  .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
              }
              Picker("Stock item", selection: $report.items[index].productID) {
                Text("Not tracked").tag(UUID?.none)
                ForEach(store.book.products) { product in
                  Text(product.name).tag(Optional(product.id))
                }
              }
            }
          }
          Text("Matched products reduce stock only after you save this reviewed sale.")
            .font(.footnote).foregroundStyle(.secondary)
          if let stockIssue {
            Label(stockIssue, systemImage: "exclamationmark.circle")
              .font(.footnote).foregroundStyle(.orange)
          }
        }
        Section {
          Text("The original message is not stored. Check customer, seller, quantities and total before saving.")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
      .navigationTitle("Review sale report")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Save") { save() }.fontWeight(.semibold)
            .disabled(report.total <= 0 || selectedSeller == nil || report.items.isEmpty
              || stockIssue != nil)
        }
      }
    }.presentationDetents([.large])
  }

  private func save() {
    guard let seller = selectedSeller, stockIssue == nil, report.total > 0,
      !report.items.isEmpty else { return }
    var next = store.book
    for index in report.items.indices {
      guard let productID = report.items[index].productID,
        let productIndex = next.products.firstIndex(where: { $0.id == productID })
      else { continue }
      let product = next.products[productIndex]
      if report.items[index].unitPrice == nil { report.items[index].unitPrice = product.price }
      next.products[productIndex].quantity -= report.items[index].quantity
    }
    let isMomo = report.payment.localizedCaseInsensitiveContains("momo")
    let isCredit = report.payment.localizedCaseInsensitiveContains("credit")
    let sale = ShopSale(
      date: report.date,
      customer: report.customer.clean.isEmpty ? "Walk-in" : report.customer.clean,
      seller: seller.name,
      payment: report.payment.clean.isEmpty ? "Cash" : report.payment.clean,
      total: report.total,
      paid: isCredit || isMomo ? 0 : report.total,
      items: report.items,
      paymentReceipts: nil
    )
    next.sales.append(sale)
    if store.save(next) { dismiss() }
  }
}

struct SalePaymentReview: View {
  @ObservedObject var store: BusinessStore
  @Environment(\.dismiss) private var dismiss
  let receipt: Entry
  @State private var selectedSaleID: UUID?

  private var alreadyLinked: Bool {
    let reference = receipt.paymentReference ?? (receipt.reference.isEmpty ? nil : receipt.reference)
    return store.book.sales.flatMap { $0.paymentReceipts ?? [] }.contains { linked in
      if let id = receipt.confirmationID { return linked.transactionID == id }
      if let reference { return linked.reference == reference && linked.amount == receipt.amount }
      return false
    }
  }

  private var candidates: [ShopSale] {
    guard !alreadyLinked else { return [] }
    return store.book.sales.filter { $0.total - $0.paid >= receipt.amount }
      .sorted { $0.date > $1.date }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("MTN MoMo receipt") {
          LabeledContent("Received", value: money(receipt.amount))
          LabeledContent("From", value: receipt.payee.isEmpty ? "Not named" : receipt.payee)
          if let id = receipt.confirmationID { LabeledContent("Transaction ID", value: id) }
          if let ref = receipt.paymentReference ?? (receipt.reference.isEmpty ? nil : receipt.reference) {
            LabeledContent("Reference", value: ref)
          }
          LabeledContent("Date", value: receipt.date.formatted(date: .abbreviated, time: .shortened))
        }
        Section("Match to a sale") {
          if candidates.isEmpty {
            ContentUnavailableView(
              alreadyLinked ? "Receipt already matched" : "No sale can receive this amount",
              systemImage: alreadyLinked ? "checkmark.circle" : "link.slash",
              description: Text(alreadyLinked
                ? "This MTN confirmation is already linked to a sale."
                : "Save the staff report first, and check that the sale still has this amount due."))
          } else {
            Picker("Sale", selection: $selectedSaleID) {
              Text("Choose a sale").tag(UUID?.none)
              ForEach(candidates) { sale in
                Text("\(sale.customer) · \(money(sale.total - sale.paid) ) due")
                  .tag(Optional(sale.id))
              }
            }
          }
          Text("PayTrail parsed this receipt with its existing MTN SMS parser. Link it only after checking the sender and amount.")
            .font(.footnote).foregroundStyle(.secondary)
        }
        Section {
          Button("Confirm payment match") { link() }
            .disabled(selectedSaleID == nil || candidates.isEmpty)
        }
      }
      .navigationTitle("Review payment")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
      .onAppear {
        let exact = candidates.filter { $0.total - $0.paid == receipt.amount }
        if exact.count == 1 { selectedSaleID = exact[0].id }
        else if candidates.count == 1 { selectedSaleID = candidates.first?.id }
      }
    }.presentationDetents([.medium, .large])
  }

  private func link() {
    guard let selectedSaleID,
      let index = store.book.sales.firstIndex(where: { $0.id == selectedSaleID }),
      store.book.sales[index].total - store.book.sales[index].paid >= receipt.amount
    else { return }
    var next = store.book
    next.sales[index].paid += receipt.amount
    next.sales[index].payment = "MTN MoMo"
    var receipts = next.sales[index].paymentReceipts ?? []
    receipts.append(SalePaymentReceipt(
      amount: receipt.amount,
      date: receipt.date,
      transactionID: receipt.confirmationID,
      reference: receipt.paymentReference ?? (receipt.reference.isEmpty ? nil : receipt.reference)
    ))
    next.sales[index].paymentReceipts = receipts
    if store.save(next) { dismiss() }
  }
}
