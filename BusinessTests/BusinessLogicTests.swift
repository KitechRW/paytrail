import XCTest
@testable import PayTrail

final class BusinessLogicTests: XCTestCase {
  func testSaleTotalUsesProductLinesAndRejectsInvalidValues() {
    let items = [
      ShopSaleItem(productName: "Cement", quantity: 2, unitPrice: 15_000),
      ShopSaleItem(productName: "Nails", quantity: 3, unitPrice: 500)
    ]
    XCTAssertEqual(BusinessSaleMath.total(items), 31_500)
    XCTAssertEqual(BusinessSaleMath.parseRWF("15,000"), 15_000)
    XCTAssertNil(BusinessSaleMath.total([ShopSaleItem(productName: "Cement",
      quantity: 2, unitPrice: nil)]))
    XCTAssertNil(BusinessSaleMath.amount(quantity: -1, price: 100))
  }

  func testShortageStaysPendingUntilCountAndIsNotDoubleDeducted() {
    let product = ShopProduct(name: "Cement", quantity: 0, cost: 120,
      price: 150, lowStock: 0)
    var products = [product]
    var first = [ShopSaleItem(productID: product.id, productName: "Cement",
      quantity: 2, unitPrice: 150)]
    XCTAssertTrue(BusinessSaleMath.applyStock(&first, to: &products))
    XCTAssertEqual(products[0].quantity, 0)
    XCTAssertEqual(products[0].stockNeedsCount, true)
    XCTAssertEqual(first[0].stockPending, true)

    var second = [ShopSaleItem(productID: product.id, productName: "Cement",
      quantity: 1, unitPrice: 150)]
    XCTAssertTrue(BusinessSaleMath.applyStock(&second, to: &products))
    XCTAssertEqual(products[0].quantity, 0)
    XCTAssertEqual(second[0].stockPending, true)

    var third = [ShopSaleItem(productID: product.id, productName: "Cement",
      quantity: 2, unitPrice: 150)]
    XCTAssertTrue(BusinessSaleMath.applyStock(&third, to: &products,
      correctedBeforeSale: [product.id: 5]))
    XCTAssertEqual(products[0].quantity, 3)
    XCTAssertEqual(products[0].stockNeedsCount, false)
    XCTAssertEqual(third[0].stockPending, false)
  }

  func testOldBusinessSnapshotDecodesWithNewOptionalFields() throws {
    let old = BusinessBook(shopName: "Shop", products: [ShopProduct(name: "Nails")],
      sales: [ShopSale(customer: "Alice", payment: "Credit", total: 100, paid: 0)],
      ready: true)
    let data = try JSONEncoder().encode(old)
    var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object.removeValue(forKey: "customers")
    object.removeValue(forKey: "unassignedPayments")
    var product = try XCTUnwrap((object["products"] as? [[String: Any]])?.first)
    product.removeValue(forKey: "stockNeedsCount")
    object["products"] = [product]
    var sale = try XCTUnwrap((object["sales"] as? [[String: Any]])?.first)
    sale.removeValue(forKey: "customerID")
    sale.removeValue(forKey: "customerPhone")
    object["sales"] = [sale]
    let decoded = try JSONDecoder().decode(BusinessBook.self,
      from: JSONSerialization.data(withJSONObject: object))
    XCTAssertEqual(decoded.shopName, "Shop")
    XCTAssertEqual(decoded.sales[0].balanceDue, 100)
    XCTAssertEqual(decoded.products[0].stockNeedsCount, nil)
  }

  func testSplitCreditRepaymentIsRecognizedAsOneSMS() {
    let date = Date()
    let receipt = SalePaymentReceipt(amount: 2_000, date: date,
      reference: "TXN-42", method: "MTN MoMo", payerName: "Alice", sourceAmount: 5_000)
    let sale = ShopSale(customer: "Alice", payment: "Credit", total: 10_000,
      paid: 2_000, paymentReceipts: [receipt])
    let book = BusinessBook(sales: [sale])
    XCTAssertTrue(book.hasPaymentReceipt(transactionID: nil, reference: "TXN-42",
      amount: 5_000, date: date, payerName: "Alice"))
    XCTAssertFalse(book.hasPaymentReceipt(transactionID: nil, reference: "TXN-43",
      amount: 5_000, date: date, payerName: "Alice"))
  }
}
