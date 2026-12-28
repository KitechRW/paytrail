import Foundation

// A payment in this ledger is evidence of the amount recorded locally, not
// verification by a bank, payment provider, or a tax authority.
struct BusinessRecordedPayment: Identifiable, Equatable {
  let id: String
  let date: Date
  let amount: Int
  let method: String
  let reference: String?
  let transactionID: String?
  let isInitial: Bool
}

enum BusinessReceiptStatus: Equatable {
  case paid, partial, unpaid, cancelled

  init(_ sale: ShopSale) {
    if sale.isCancelled { self = .cancelled }
    else if sale.paid <= 0 { self = .unpaid }
    else if sale.paid < sale.total { self = .partial }
    else { self = .paid }
  }
  var label: String {
    switch self {
    case .paid: return "Paid"
    case .partial: return "Partially paid"
    case .unpaid: return "No payment recorded"
    case .cancelled: return "Cancelled"
    }
  }
}

// Project payments from the actual recorded amounts. Historical cash entries
// did not always have a linked receipt; show the residual initial amount once.
// Reject inconsistent legacy records rather than print a misleading receipt.
enum BusinessReceiptData {
  static func payments(for sale: ShopSale) -> [BusinessRecordedPayment]? {
    guard sale.total >= 0, sale.paid >= 0, sale.paid <= sale.total,
      sale.date.timeIntervalSince1970.isFinite else { return nil }
    let receipts = sale.paymentReceipts ?? []
    if sale.isCancelled { return sale.paid == 0 && receipts.isEmpty ? [] : nil }
    var remaining = sale.paid
    var seen = Set<UUID>()
    var payments = [BusinessRecordedPayment]()
    for receipt in receipts.sorted(by: {
      $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date
    }) {
      guard receipt.amount > 0, receipt.amount <= remaining,
        receipt.date.timeIntervalSince1970.isFinite, seen.insert(receipt.id).inserted else { return nil }
      remaining -= receipt.amount
      let method = receipt.method?.clean ?? ""
      payments.append(BusinessRecordedPayment(id: receipt.id.uuidString, date: receipt.date,
        amount: receipt.amount, method: method.isEmpty ? "Method not recorded" : method,
        reference: receipt.reference, transactionID: receipt.transactionID, isInitial: false))
    }
    if remaining > 0 {
      let method = sale.payment == "Credit" || sale.payment.clean.isEmpty ?
        "Method not recorded" : sale.payment
      payments.insert(BusinessRecordedPayment(id: "initial", date: sale.date,
        amount: remaining, method: method, reference: nil, transactionID: nil, isInitial: true), at: 0)
    }
    return payments
  }

  static func documentTitle(for sale: ShopSale, payment: BusinessRecordedPayment?) -> String {
    if payment != nil { return "Payment receipt" }
    switch BusinessReceiptStatus(sale) {
    case .paid: return "Sale receipt"
    case .partial: return "Partial payment receipt"
    case .unpaid: return "Unpaid sale record"
    case .cancelled: return "Cancelled sale record"
    }
  }
}

struct BusinessReceiptDocument {
  let shopName: String
  let sale: ShopSale
  let payments: [BusinessRecordedPayment]
  let selectedPayment: BusinessRecordedPayment?
  let generatedAt: Date
  var status: BusinessReceiptStatus { BusinessReceiptStatus(sale) }
  var title: String { BusinessReceiptData.documentTitle(for: sale, payment: selectedPayment) }
  var filename: String {
    let saleKey = String(sale.id.uuidString.prefix(8))
    let paymentKey = selectedPayment.map { "-payment-" + String($0.id.prefix(8)) } ?? ""
    return "PayTrail-sale-\(saleKey)\(paymentKey).pdf"
  }

  init?(shopName: String, sale: ShopSale, paymentID: String? = nil, generatedAt: Date = Date()) {
    guard let payments = BusinessReceiptData.payments(for: sale) else { return nil }
    if let paymentID {
      guard let found = payments.first(where: { $0.id == paymentID }) else { return nil }
      selectedPayment = found
    } else { selectedPayment = nil }
    self.shopName = shopName.clean.isEmpty ? "Business" : shopName
    self.sale = sale
    self.payments = payments
    self.generatedAt = generatedAt
  }
}

