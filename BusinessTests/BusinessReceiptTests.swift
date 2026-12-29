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
    XCTAssertEqual(pdf.pageCount, 1)
    let page = try XCTUnwrap(pdf.page(at: 0))
    XCTAssertEqual(page.bounds(for: .mediaBox).width, 595, accuracy: 1)
    XCTAssertEqual(page.bounds(for: .mediaBox).height, 842, accuracy: 1)
    let content = try XCTUnwrap(page.string)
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

  @MainActor func testRenderedLongSaleFitsOnePageAndReportsOmittedItems() throws {
    let items = (0..<60).map { index in
      ShopSaleItem(productName: "Item-\(index)", unitPrice: 100)
    }
    let sale = ShopSale(customer: "Test customer", payment: "Cash", total: 6000, paid: 6000,
      items: items)
    let document = try XCTUnwrap(BusinessReceiptDocument(shopName: "Test shop", sale: sale))
    let pdf = try XCTUnwrap(PDFDocument(data: BusinessReceiptPDF.generate(document)))
    XCTAssertEqual(pdf.pageCount, 1)
    let content = try XCTUnwrap(pdf.page(at: 0)?.string)
    XCTAssertTrue(content.contains("Item-0"))
    XCTAssertFalse(content.contains("Item-59"))
    XCTAssertTrue(content.contains("more item lines not shown"))
    XCTAssertTrue(content.contains("omitted subtotal"))
    XCTAssertTrue(content.contains("Sale receipt"))
  }
  @MainActor func testSinglePageWithManyPaymentsAndLongFields() throws {
    let now = Date(timeIntervalSince1970: 1_750_000_000)
    let references = (0..<30).map { index in
      SalePaymentReceipt(amount: 100, date: now.addingTimeInterval(Double(index) * 60),
        transactionID: "TXN-\(index)", reference: "REF-\(index)", method: "MTN MoMo")
    }
    let items = (0..<40).map { index in
      ShopSaleItem(productName: "Item-\(index) " + String(repeating: "long name ", count: 100), unitPrice: 100)
    }
    let sale = ShopSale(date: now, customer: String(repeating: "Long customer ", count: 100),
      payment: "Credit", total: 4000, paid: 3000, items: items, paymentReceipts: references)
    let summary = try XCTUnwrap(BusinessReceiptDocument(shopName: "Test shop", sale: sale))
    let pdf = try XCTUnwrap(PDFDocument(data: BusinessReceiptPDF.generate(summary)))
    XCTAssertEqual(pdf.pageCount, 1)
    let content = try XCTUnwrap(pdf.page(at: 0)?.string)
    XCTAssertTrue(content.contains("more payments not shown"))
    XCTAssertTrue(content.contains("more item lines not shown"))
    XCTAssertTrue(content.contains("Long values shortened"))
    XCTAssertTrue(content.contains("Outstanding"))
    XCTAssertTrue(content.contains("TXN-0"))
    let selected = try XCTUnwrap(BusinessReceiptDocument(shopName: "Test shop", sale: sale,
      paymentID: references[29].id.uuidString))
    let paymentPDF = try XCTUnwrap(PDFDocument(data: BusinessReceiptPDF.generate(selected)))
    XCTAssertEqual(paymentPDF.pageCount, 1)
    let paymentContent = try XCTUnwrap(paymentPDF.page(at: 0)?.string)
    XCTAssertTrue(paymentContent.contains("TXN-29"))
    XCTAssertTrue(paymentContent.contains("REF-29"))
    XCTAssertTrue(paymentContent.contains("Only the amount applied to this sale is shown."))
  }
}
