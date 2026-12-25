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

struct CustomerCreditHistory: View {
  @ObservedObject var store: BusinessStore
  let customer: ShopCustomer
  @State private var cashAmount = ""
  @State private var selectedSaleID: UUID?

  private var creditSales: [ShopSale] {
    store.book.sales.filter { $0.customerID == customer.id && $0.payment == "Credit" }
      .sorted { $0.date > $1.date }
  }
  private var unpaid: [ShopSale] { creditSales.filter { $0.balanceDue > 0 } }
  private var balance: Int { unpaid.reduce(0) { $0 + $1.balanceDue } }
  private var amount: Int? { Int(cashAmount.replacingOccurrences(of: ",", with: "")) }

  var body: some View {
    Form {
      Section("Customer") {
        LabeledContent("Name", value: customer.name)
        if !customer.phone.isEmpty { LabeledContent("Phone", value: customer.phone) }
        LabeledContent("Outstanding", value: money(balance))
      }
      if !unpaid.isEmpty {
        Section("Record cash repayment") {
          Picker("Credit sale", selection: $selectedSaleID) {
            Text("Oldest unpaid first").tag(UUID?.none)
            ForEach(unpaid) { sale in
              Text("\(sale.date.formatted(date: .abbreviated, time: .omitted)) · \(money(sale.balanceDue)) due")
                .tag(Optional(sale.id))
            }
          }
          TextField("Amount in RWF", text: $cashAmount).keyboardType(.numberPad)
          Button("Record payment") { recordCash() }
            .disabled(amount.map { $0 <= 0 || $0 > (selectedSaleID.flatMap { id in
              unpaid.first(where: { $0.id == id })?.balanceDue
            } ?? balance) } ?? true)
        }
      }
      Section("Credit history") {
        ForEach(creditSales) { sale in
          VStack(alignment: .leading, spacing: 5) {
            HStack { Text(sale.date, format: .dateTime.day().month().year()); Spacer(); Text(money(sale.total)).bold() }
            Text("Paid \(money(sale.paid)) · Due \(money(sale.balanceDue))")
              .font(.subheadline).foregroundStyle(.secondary)
            ForEach(sale.paymentReceipts ?? []) { payment in
              Text("\(payment.method ?? "MTN MoMo") · \(money(payment.amount)) · \(payment.date.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
    }
    .navigationTitle(customer.name)
  }

  private func recordCash() {
    guard let amount, amount > 0, amount <= balance else { return }
    var next = store.book
    let saleIDs: [UUID]
    if let selectedSaleID { saleIDs = [selectedSaleID] }
    else {
      saleIDs = unpaid.sorted { $0.date < $1.date }.map(\.id)
    }
    var left = amount
    for id in saleIDs where left > 0 {
      guard let index = next.sales.firstIndex(where: { $0.id == id }) else { continue }
      let applied = min(left, next.sales[index].balanceDue)
      next.sales[index].paid += applied
      next.sales[index].paymentReceipts = (next.sales[index].paymentReceipts ?? [])
        + [SalePaymentReceipt(amount: applied, method: "Cash")]
      left -= applied
    }
    guard left == 0 else { return }
    if store.save(next) { cashAmount = ""; selectedSaleID = nil }
  }
}

struct BusinessCreditList: View {
  @ObservedObject var store: BusinessStore

  var body: some View {
    List {
      Section("Customers") {
        let customers = store.book.customers ?? []
        if customers.isEmpty {
          Text("Credit customers will appear here after their first sale.")
            .foregroundStyle(.secondary)
        }
        ForEach(customers) { customer in
          let due = store.book.sales.filter {
            $0.customerID == customer.id && $0.payment == "Credit"
          }.reduce(0) { $0 + $1.balanceDue }
          NavigationLink {
            CustomerCreditHistory(store: store, customer: customer)
          } label: {
            VStack(alignment: .leading, spacing: 3) {
              HStack { Text(customer.name); Spacer(); Text(money(due)).bold() }
              if !customer.phone.isEmpty {
                Text(customer.phone).font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
      let legacy = store.book.sales.filter {
        $0.payment == "Credit" && $0.customerID == nil && $0.balanceDue > 0
      }
      if !legacy.isEmpty {
        Section("Earlier credit sales") {
          ForEach(legacy) { sale in
            HStack {
              Text(sale.customer)
              Spacer()
              Text(money(sale.balanceDue))
            }
          }
        }
      }
    }
    .navigationTitle("Customer credit")
  }
}
