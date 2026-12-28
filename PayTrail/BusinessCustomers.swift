import SwiftUI

typealias BusinessContactChoice = SelectedPhoneContact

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
      SystemPhoneContactPicker { choice in
        chosen = choice
        showing = false
      }
    }
  }
}

struct CustomerCreditHistory: View {
  @AppStorage("maskNumbers") private var mask = true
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
      guard !$0.isCancelled && $0.payment == "Credit" else { return false }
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
        if !phone.isEmpty { LabeledContent("Phone", value: privateLabel(phone, masked: mask)) }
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
          }.padding(.vertical, 3)
          if let payments = BusinessReceiptData.payments(for: sale) {
            ForEach(payments) { payment in
              NavigationLink {
                BusinessPaymentDetail(store: store, saleID: sale.id, paymentID: payment.id)
              } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(payment.method + (payment.isInitial ? " · Initial payment" : ""))
                      .font(.subheadline)
                    Text(payment.date.formatted(date: .abbreviated, time: .shortened))
                      .font(.caption).foregroundStyle(.secondary)
                  }
                  Spacer()
                  Text(money(payment.amount)).font(.subheadline.bold())
                }
              }
            }
          }
          BusinessReceiptActions(store: store, saleID: sale.id)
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
  @AppStorage("maskNumbers") private var mask = true
  @ObservedObject var store: BusinessStore

  private var creditCustomers: [ShopCustomer] {
    (store.book.customers ?? []).filter { customer in
      store.book.sales.contains { $0.customerID == customer.id && !$0.isCancelled && $0.payment == "Credit" }
    }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
  private func due(_ customer: ShopCustomer) -> Int {
    store.book.sales.filter { $0.customerID == customer.id && !$0.isCancelled && $0.payment == "Credit" }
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
        if !customer.phone.isEmpty { Text(privateLabel(customer.phone, masked: mask)).font(.caption).foregroundStyle(.secondary) }
      }
    }
  }
  private func legacyRow(_ sale: ShopSale) -> some View {
    NavigationLink {
      CustomerCreditHistory(store: store, legacySaleID: sale.id)
    } label: {
      VStack(alignment: .leading, spacing: 3) {
        HStack { Text(sale.customer); Spacer(); Text(sale.balanceDue > 0 ? money(sale.balanceDue) : "Settled").bold() }
        Text("Earlier credit · " + sale.date.formatted(date: .abbreviated, time: .omitted))
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }
}
