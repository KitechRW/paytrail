import Contacts
import ContactsUI
import SwiftUI

struct BusinessContactChoice {
  var name: String
  var phone: String
}

struct BusinessContactButton: View {
  let select: (BusinessContactChoice) -> Void
  @State private var showing = false
  @State private var chosen: BusinessContactChoice?

  var body: some View {
    Button { showing = true } label: {
      Label("Contacts", systemImage: "person.crop.circle.badge.plus")
    }
    .sheet(isPresented: $showing, onDismiss: {
      if let chosen { select(chosen); self.chosen = nil }
    }) {
      BusinessSystemContactPicker { choice in
        chosen = choice
        showing = false
      }
    }
  }
}

// The system picker exposes only the chosen contact; no address book upload or broad read access.
private struct BusinessSystemContactPicker: UIViewControllerRepresentable {
  let finish: (BusinessContactChoice?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(finish) }

  func makeUIViewController(context: Context) -> CNContactPickerViewController {
    let picker = CNContactPickerViewController()
    picker.delegate = context.coordinator
    picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
    picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
    picker.predicateForSelectionOfContact = NSPredicate(value: false)
    picker.predicateForSelectionOfProperty = NSPredicate(format: "key == %@", CNContactPhoneNumbersKey)
    return picker
  }

  func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

  final class Coordinator: NSObject, CNContactPickerDelegate {
    let finish: (BusinessContactChoice?) -> Void
    init(_ finish: @escaping (BusinessContactChoice?) -> Void) { self.finish = finish }
    func contactPickerDidCancel(_ picker: CNContactPickerViewController) { finish(nil) }
    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
      let name = CNContactFormatter.string(from: property.contact, style: .fullName) ?? ""
      finish(BusinessContactChoice(name: name.clean,
                                   phone: (property.value as? CNPhoneNumber)?.stringValue.clean ?? ""))
    }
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
      guard let index = next.sales.firstIndex(where: { $0.id == id && $0.payment == "Credit" }),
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

struct CustomerCreditHistory: View {
  @ObservedObject var store: BusinessStore
  private let customer: ShopCustomer?
  private let legacySaleID: UUID?
  @State private var cashAmount = ""
  @State private var selectedSaleID: UUID?
  @State private var repayment: Entry?
  @State private var issue: String?

  init(store: BusinessStore, customer: ShopCustomer) {
    self.store = store; self.customer = customer; legacySaleID = nil
  }
  init(store: BusinessStore, legacySaleID: UUID) {
    self.store = store; customer = nil; self.legacySaleID = legacySaleID
  }

  private var creditSales: [ShopSale] {
    store.book.sales.filter {
      guard $0.payment == "Credit" else { return false }
      if let legacySaleID { return $0.id == legacySaleID }
      return $0.customerID == customer?.id
    }.sorted { $0.date > $1.date }
  }
  private var name: String { customer?.name ?? creditSales.first?.customer ?? "Earlier credit" }
  private var phone: String { customer?.phone ?? creditSales.first?.customerPhone ?? "" }
  private var unpaid: [ShopSale] { creditSales.filter { $0.balanceDue > 0 } }
  private var balance: Int { unpaid.reduce(0) { $0 + $1.balanceDue } }
  private var amount: Int? { BusinessSaleMath.parseRWF(cashAmount) }
  private var repaymentTarget: String? {
    if let legacySaleID { return "sale:" + legacySaleID.uuidString }
    return customer.map { "customer:" + $0.id.uuidString }
  }
  private var canRecord: Bool {
    guard let amount, amount > 0 else { return false }
    if let selectedSaleID { return unpaid.contains { $0.id == selectedSaleID && $0.balanceDue >= amount } }
    return amount <= balance
  }

  var body: some View {
    Form {
      Section("Customer") {
        LabeledContent("Name", value: name)
        if !phone.isEmpty { LabeledContent("Phone", value: phone) }
        LabeledContent("Outstanding", value: money(balance))
        LabeledContent("Status", value: balance > 0 ? "Outstanding" : "Settled")
      }
      if !unpaid.isEmpty {
        Section("Record repayment") {
          if unpaid.count > 1 {
            Picker("Credit sale", selection: $selectedSaleID) {
              Text("Oldest unpaid first").tag(UUID?.none)
              ForEach(unpaid) { sale in
                Text("\(sale.date.formatted(date: .abbreviated, time: .omitted)) · \(money(sale.balanceDue)) due")
                  .tag(Optional(sale.id))
              }
            }
          }
          TextField("Amount in RWF", text: $cashAmount).keyboardType(.numberPad)
          Button("Record cash payment") { recordCash() }.disabled(!canRecord)
          SMSPaste(title: "Paste MTN repayment SMS", compact: true) { message in
            guard let incoming = MoneyMessage.parse(message), incoming.status == "Successful",
                  incoming.direction == "Income", incoming.institution == .momo else {
              issue = "Use a successful incoming MTN MoMo receipt. No credit was changed."
              return
            }
            repayment = incoming
          }
        }
      }
      Section("Credit history") {
        ForEach(creditSales) { sale in
          VStack(alignment: .leading, spacing: 5) {
            HStack { Text(sale.date, format: .dateTime.day().month().year()); Spacer(); Text(money(sale.total)).bold() }
            Text("Paid \(money(sale.paid)) · Due \(money(sale.balanceDue))")
              .font(.subheadline).foregroundStyle(.secondary)
            BusinessPaymentStatusBadge(status: sale.paymentStatus)
            let initial = max(0, sale.paid - (sale.paymentReceipts ?? []).reduce(0) { $0 + $1.amount })
            if initial > 0 {
              Text("Initial payment · \(money(initial)) · \(sale.date.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption).foregroundStyle(.secondary)
            }
            ForEach((sale.paymentReceipts ?? []).sorted { $0.date < $1.date }) { payment in
              Text("\(payment.method ?? "MTN MoMo") · \(money(payment.amount)) · \(payment.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            }
          }.padding(.vertical, 3)
        }
      }
    }
    .navigationTitle(name)
    .sheet(item: $repayment) { receipt in
      SalePaymentReview(store: store, receipt: receipt, preferredTarget: repaymentTarget)
    }
    .alert("Repayment", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
      Button("OK") { issue = nil }
    } message: { Text(issue ?? "") }
    .onChange(of: unpaid.map(\.id)) { _, ids in
      if let selectedSaleID, !ids.contains(selectedSaleID) { self.selectedSaleID = nil }
    }
  }

  private func recordCash() {
    guard canRecord, let amount else { return }
    var next = store.book
    let ids = selectedSaleID.map { [$0] } ?? unpaid.sorted { $0.date < $1.date }.map(\.id)
    guard next.repayCreditCash(saleIDs: ids, amount: amount) else { return }
    if store.save(next) { cashAmount = ""; selectedSaleID = nil }
  }
}

struct BusinessCreditList: View {
  @ObservedObject var store: BusinessStore

  private var creditCustomers: [ShopCustomer] {
    (store.book.customers ?? []).filter { customer in
      store.book.sales.contains { $0.customerID == customer.id && $0.payment == "Credit" }
    }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
  private func due(_ customer: ShopCustomer) -> Int {
    store.book.sales.filter { $0.customerID == customer.id && $0.payment == "Credit" }
      .reduce(0) { $0 + $1.balanceDue }
  }
  private var earlierCredits: [ShopSale] {
    store.book.sales.filter(store.book.isUnlinkedCredit).sorted { $0.date > $1.date }
  }

  var body: some View {
    List {
      let openCustomers = creditCustomers.filter { due($0) > 0 }
      let openEarlier = earlierCredits.filter { $0.balanceDue > 0 }
      let settledCustomers = creditCustomers.filter { due($0) == 0 }
      let settledEarlier = earlierCredits.filter { $0.balanceDue == 0 }
      if openCustomers.isEmpty && openEarlier.isEmpty && settledCustomers.isEmpty && settledEarlier.isEmpty {
        Text("Credit customers will appear here after their first credit sale.").foregroundStyle(.secondary)
      }
      if !openCustomers.isEmpty || !openEarlier.isEmpty {
        Section("Outstanding") {
          ForEach(openCustomers) { customer in customerRow(customer) }
          ForEach(openEarlier) { sale in legacyRow(sale) }
        }
      }
      if !settledCustomers.isEmpty || !settledEarlier.isEmpty {
        Section("Settled") {
          ForEach(settledCustomers) { customer in customerRow(customer) }
          ForEach(settledEarlier) { sale in legacyRow(sale) }
        }
      }
    }.navigationTitle("Customer credit")
  }

  private func customerRow(_ customer: ShopCustomer) -> some View {
    NavigationLink {
      CustomerCreditHistory(store: store, customer: customer)
    } label: {
      VStack(alignment: .leading, spacing: 3) {
        HStack { Text(customer.name); Spacer(); Text(due(customer) > 0 ? money(due(customer)) : "Settled").bold() }
        if !customer.phone.isEmpty { Text(customer.phone).font(.caption).foregroundStyle(.secondary) }
      }
    }
  }
  private func legacyRow(_ sale: ShopSale) -> some View {
    NavigationLink {
      CustomerCreditHistory(store: store, legacySaleID: sale.id)
    } label: {
      VStack(alignment: .leading, spacing: 3) {
        HStack { Text(sale.customer); Spacer(); Text(sale.balanceDue > 0 ? money(sale.balanceDue) : "Settled").bold() }
        HStack {
          Text("Earlier credit · " + sale.date.formatted(date: .abbreviated, time: .omitted))
            .font(.caption).foregroundStyle(.secondary)
          Spacer()
          BusinessPaymentStatusBadge(status: sale.paymentStatus)
        }
      }
    }
  }
}
