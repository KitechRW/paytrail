import XCTest
import PDFKit
@testable import PayTrail

final class BusinessReceiptTests: XCTestCase {
  func testActualPaymentProjectionDoesNotDoubleCountInitialCash() throws {
    let saleDate = Date(timeIntervalSince1970: 1_750_000_000)
    let first = SalePaymentReceipt(amount: 2000, date: saleDate.addingTimeInterval(120),
      transactionID: "TXN-TEST", reference: "REF-TEST", method: "MTN MoMo", sourceAmount: 5000)
    let sale = ShopSale(date: saleDate, customer: "Test customer", payment: "Credit",
      total: 8000, paid: 3000, paymentReceipts: [first])
    let payments = try XCTUnwrap(BusinessReceiptData.payments(for: sale))
    XCTAssertEqual(payments.count, 2)
    XCTAssertEqual(payments.map(\.amount), [1000, 2000])
    XCTAssertEqual(payments.first?.date, saleDate)
    XCTAssertEqual(payments.first?.method, "Method not recorded")
    XCTAssertEqual(payments.last?.date, first.date)
    XCTAssertEqual(payments.last?.reference, "REF-TEST")
    XCTAssertEqual(payments.last?.amount, 2000)
    let selected = try XCTUnwrap(BusinessReceiptDocument(shopName: "Test shop", sale: sale,
      paymentID: first.id.uuidString))
    XCTAssertEqual(selected.selectedPayment?.amount, 2000)
    XCTAssertEqual(selected.sale.balanceDue, 5000)
    XCTAssertEqual(selected.title, "Payment receipt")
    XCTAssertEqual(BusinessReceiptDocument(shopName: "Test shop", sale: sale)?.title,
      "Partial payment receipt")
    XCTAssertNil(BusinessReceiptDocument(shopName: "Test shop", sale: sale, paymentID: "unknown"))
  }

  func testUnpaidAndCancelledAreSaleRecordsNotPaymentReceipts() throws {
    var sale = ShopSale(customer: "Walk-in", payment: "MTN MoMo", total: 8000, paid: 0)
    XCTAssertEqual(BusinessReceiptDocument(shopName: "Shop", sale: sale)?.title, "Unpaid sale record")
    XCTAssertEqual(BusinessReceiptData.payments(for: sale), [])
    sale.cancellation = ShopSaleCancellation(date: Date(), actorID: UUID(),
      actorName: "Owner", reason: "Not successful")
    XCTAssertEqual(BusinessReceiptDocument(shopName: "Shop", sale: sale)?.title, "Cancelled sale record")
    XCTAssertNil(BusinessReceiptDocument(shopName: "Shop", sale: sale, paymentID: "initial"))
    sale.paid = 1
    XCTAssertNil(BusinessReceiptDocument(shopName: "Shop", sale: sale))
  }

  func testRejectsInconsistentPaymentHistory() {
    let sale = ShopSale(payment: "Credit", total: 8000, paid: 1000,
      paymentReceipts: [SalePaymentReceipt(amount: 2000)])
    XCTAssertNil(BusinessReceiptData.payments(for: sale))
    XCTAssertNil(BusinessReceiptDocument(shopName: "Shop", sale: sale))
  }

  @MainActor func testRenderedIndividualPaymentIncludesActualAppliedAmountAndReference() throws {
    let receipt = SalePaymentReceipt(amount: 2000, date: Date(), transactionID: "TXN-TEST-0001",
      reference: "REF-TEST-0001", method: "MTN MoMo", sourceAmount: 90000)
    let sale = ShopSale(customer: "Test customer", payment: "Credit", total: 8000, paid: 2000,
      items: [ShopSaleItem(productName: "Haircut", unitPrice: 5000, isService: true),
              ShopSaleItem(productName: "Shampoo", unitPrice: 3000)],
      paymentReceipts: [receipt], customerPhone: "0781234567")
    let document = try XCTUnwrap(BusinessReceiptDocument(shopName: "Test shop", sale: sale,
      paymentID: receipt.id.uuidString))
    let data = BusinessReceiptPDF.generate(document)
    let pdf = try XCTUnwrap(PDFDocument(data: data))
    let content = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
    XCTAssertTrue(content.contains("Payment receipt"))
    XCTAssertTrue(content.contains("Partially paid"))
    XCTAssertTrue(content.contains("TXN-TEST-0001"))
    XCTAssertTrue(content.contains("REF-TEST-0001"))
    XCTAssertTrue(content.contains("Haircut"))
    XCTAssertTrue(content.contains("Shampoo"))
    XCTAssertTrue(content.contains("Outstanding"))
    XCTAssertFalse(content.contains("0781234567"))
    XCTAssertFalse(content.contains("90,000"))
    XCTAssertFalse(content.contains("90000"))
  }

  @MainActor func testRenderedLongSalePaginatesAndIncludesLastItem() throws {
    let items = (0..<60).map { index in
      ShopSaleItem(productName: "Item-\(index)", unitPrice: 100)
    }
    let sale = ShopSale(customer: "Test customer", payment: "Cash", total: 6000, paid: 6000,
      items: items)
    let document = try XCTUnwrap(BusinessReceiptDocument(shopName: "Test shop", sale: sale))
    let pdf = try XCTUnwrap(PDFDocument(data: BusinessReceiptPDF.generate(document)))
    XCTAssertGreaterThan(pdf.pageCount, 1)
    let content = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
    XCTAssertTrue(content.contains("Item-59"))
    XCTAssertTrue(content.contains("Sale receipt"))
  }
}
