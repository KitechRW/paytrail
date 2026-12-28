import Foundation

@main
struct BusinessReceiptCheck {
  static func main() {
    let saleDate = Date(timeIntervalSince1970: 1_750_000_000)
    let paidDate = saleDate.addingTimeInterval(120)
    // A single MTN receipt may pay two sales. A sale receipt records only
    // its applied share, not the source amount of the entire transaction.
    let receipt = SalePaymentReceipt(amount: 2000, date: paidDate,
      transactionID: "TXN-SPLIT", reference: "REF-SPLIT", method: "MTN MoMo",
      sourceAmount: 9000)
    let sale = ShopSale(date: saleDate, customer: "Aline", payment: "Credit",
      total: 8000, paid: 3000, paymentReceipts: [receipt])
    guard let rows = BusinessReceiptData.payments(for: sale) else {
      preconditionFailure("Valid partial payment history must be accepted")
    }
    precondition(rows.count == 2 && rows.map(\.amount) == [1000, 2000])
    precondition(rows.first?.isInitial == true && rows.first?.date == saleDate)
    precondition(rows.first?.method == "Method not recorded")
    precondition(rows.last?.isInitial == false && rows.last?.date == paidDate)
    precondition(rows.last?.reference == "REF-SPLIT" && rows.last?.transactionID == "TXN-SPLIT")
    precondition(rows.reduce(0) { $0 + $1.amount } == sale.paid)
    guard let summary = BusinessReceiptDocument(shopName: "Test shop", sale: sale),
      let payment = BusinessReceiptDocument(shopName: "Test shop", sale: sale,
        paymentID: receipt.id.uuidString) else { preconditionFailure("Valid documents must exist") }
    precondition(summary.title == "Partial payment receipt" && summary.status == .partial)
    precondition(payment.title == "Payment receipt" && payment.selectedPayment?.amount == 2000)
    precondition(payment.sale.balanceDue == 5000 && payment.filename != summary.filename)
    precondition(BusinessReceiptDocument(shopName: "Test shop", sale: sale, paymentID: "wrong") == nil)

    let secondAllocation = SalePaymentReceipt(amount: 7000, date: paidDate,
      transactionID: "TXN-SPLIT", reference: "REF-SPLIT", method: "MTN MoMo",
      sourceAmount: 9000)
    let secondSale = ShopSale(date: saleDate, customer: "Aline", payment: "MTN MoMo",
      total: 7000, paid: 7000, paymentReceipts: [secondAllocation])
    let second = BusinessReceiptDocument(shopName: "Test shop", sale: secondSale,
      paymentID: secondAllocation.id.uuidString)
    precondition(second?.selectedPayment?.amount == 7000 && second?.status == .paid)
    precondition((payment.selectedPayment?.amount ?? 0) + (second?.selectedPayment?.amount ?? 0) == 9000)
    precondition(BusinessReceiptDocument(shopName: "Test shop", sale: secondSale)?.title == "Sale receipt")

    // A historical fully paid cash sale has no separate payment row. Infer
    // one initial payment on the sale date, never duplicate that amount.
    let cash = ShopSale(date: saleDate, customer: "Walk-in", payment: "Cash", total: 3000, paid: 3000)
    let cashPayments = BusinessReceiptData.payments(for: cash)
    precondition(cashPayments?.count == 1 && cashPayments?.first?.amount == 3000)
    precondition(cashPayments?.first?.method == "Cash" && cashPayments?.first?.date == saleDate)
    let cashWithRow = ShopSale(date: saleDate, payment: "Credit", total: 3000, paid: 1200,
      paymentReceipts: [SalePaymentReceipt(amount: 1200, date: saleDate, method: "Cash")])
    precondition(BusinessReceiptData.payments(for: cashWithRow)?.count == 1)
    precondition(BusinessReceiptData.payments(for: cashWithRow)?.first?.isInitial == false)

    var unpaid = ShopSale(date: saleDate, payment: "MTN MoMo", total: 8000, paid: 0)
    precondition(BusinessReceiptData.payments(for: unpaid) == [])
    precondition(BusinessReceiptDocument(shopName: "Shop", sale: unpaid)?.title == "Unpaid sale record")
    precondition(BusinessReceiptDocument(shopName: "Shop", sale: unpaid, paymentID: "initial") == nil)
    unpaid.cancellation = ShopSaleCancellation(date: paidDate, actorID: UUID(),
      actorName: "Owner", reason: "Not successful")
    precondition(BusinessReceiptData.payments(for: unpaid) == [])
    precondition(BusinessReceiptDocument(shopName: "Shop", sale: unpaid)?.title == "Cancelled sale record")
    precondition(BusinessReceiptDocument(shopName: "Shop", sale: unpaid, paymentID: receipt.id.uuidString) == nil)
    unpaid.paid = 10
    precondition(BusinessReceiptDocument(shopName: "Shop", sale: unpaid) == nil)

    var inconsistent = ShopSale(payment: "Credit", total: 8000, paid: 1000,
      paymentReceipts: [SalePaymentReceipt(amount: 2000)])
    precondition(BusinessReceiptData.payments(for: inconsistent) == nil)
    inconsistent.paid = 8001
    precondition(BusinessReceiptDocument(shopName: "Shop", sale: inconsistent) == nil)
    inconsistent.paid = 4000
    let duplicate = SalePaymentReceipt(amount: 2000)
    inconsistent.paymentReceipts = [duplicate, duplicate]
    precondition(BusinessReceiptData.payments(for: inconsistent) == nil)
    inconsistent.paymentReceipts = [SalePaymentReceipt(amount: -100)]
    precondition(BusinessReceiptData.payments(for: inconsistent) == nil)
    print("Business receipt allocation, initial payment, paid/unpaid/cancelled and invalid record checks passed")
  }
}
