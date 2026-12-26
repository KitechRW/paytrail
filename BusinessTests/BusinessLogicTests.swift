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
  func testProductEditsPreserveStockAndActorHistory() throws {
    var book = BusinessBook()
    let staff = ShopTeamMember(name: "Jean")
    var product = ShopProduct(name: "Cement", quantity: 0, cost: 100, price: 200)
    XCTAssertTrue(book.saveProduct(product, actor: staff, editing: false))
    XCTAssertTrue(book.applyStockBatch([BusinessStockInput(productID: product.id, quantity: 8)],
      mode: .receive, actor: staff))
    product.name = "Cement 50kg"; product.price = 250; product.quantity = 99
    XCTAssertTrue(book.saveProduct(product, actor: staff, editing: true))
    XCTAssertEqual(book.products[0].quantity, 8)
    XCTAssertEqual(book.products[0].price, 250)
    XCTAssertEqual(book.products[0].activity?.map(\.kind), [.created, .received, .edited])
    XCTAssertEqual(book.products[0].latestStockActivity?.actorName, "Jean")
    XCTAssertEqual(book.products[0].latestStockActivity?.after, 8)
    let restored = try JSONDecoder().decode(BusinessBook.self, from: JSONEncoder().encode(book))
    XCTAssertEqual(restored.products, book.products)
  }

  func testBulkReceiptsAndIndividualAdjustmentsAreAtomic() {
    let a = ShopProduct(name: "A", quantity: 2, cost: 10, price: 20)
    let b = ShopProduct(name: "B", quantity: 4, cost: 10, price: 20, stockNeedsCount: true)
    let actor = ShopTeamMember(name: "Owner")
    let pending = ShopSale(items: [ShopSaleItem(productID: b.id, productName: "B",
      quantity: 1, unitPrice: 20, stockPending: true)])
    var book = BusinessBook(products: [a,b], sales: [pending])
    let inputs = [BusinessStockInput(productID: a.id, quantity: 3), BusinessStockInput(productID: b.id, quantity: 5)]
    XCTAssertFalse(book.applyStockBatch(inputs, mode: .receive, actor: actor))
    XCTAssertEqual(book.products, [a,b])
    XCTAssertFalse(book.applyStockBatch(inputs, mode: .count, actor: actor, reason: .physicalCount))
    XCTAssertFalse(book.applyStockBatch([inputs[1]], mode: .count, actor: actor))
    XCTAssertFalse(book.applyStockBatch([inputs[1]], mode: .count, actor: actor, reason: .other, note: " "))
    XCTAssertEqual(book.products, [a,b])
    XCTAssertTrue(book.applyStockBatch([inputs[0]], mode: .count, actor: actor, reason: .physicalCount))
    XCTAssertTrue(book.applyStockBatch([inputs[1]], mode: .count, actor: actor,
      reason: .other, note: "Confirmed warehouse count"))
    XCTAssertEqual(book.products.map(\.quantity), [3,5])
    XCTAssertEqual(book.products[0].latestStockActivity?.detail, "Physical count")
    XCTAssertEqual(book.products[1].latestStockActivity?.detail, "Other: Confirmed warehouse count")
    XCTAssertEqual(book.sales[0].items?.first?.stockPending, false)
    XCTAssertEqual(book.products[1].latestStockActivity?.kind, .counted)
    XCTAssertEqual(book.products[1].stockNeedsCount, false)
    XCTAssertTrue(book.applyStockBatch(inputs, mode: .receive, actor: actor))
    XCTAssertEqual(book.products.map(\.quantity), [6,10])
    XCTAssertFalse(book.applyStockBatch([inputs[0],inputs[0]], mode: .receive, actor: actor))
    XCTAssertEqual(book.products.map(\.quantity), [6,10])
    XCTAssertTrue(book.applyStockBatch([BusinessStockInput(productID: a.id, quantity: 0)],
      mode: .count, actor: actor, reason: .damaged, note: "Water damage"))
    XCTAssertEqual(book.products[0].quantity, 0)
    XCTAssertEqual(book.products[0].latestStockActivity?.detail, "Damaged: Water damage")
    XCTAssertEqual(book.products[0].latestStockActivity?.before, 6)
    XCTAssertEqual(book.products[0].latestStockActivity?.after, 0)
  }

  func testInlineStockProductOnlyPersistsOnValidBatch() {
    let created = ShopProduct(name: "Nails", cost: 100, price: 200)
    let actor = ShopTeamMember(name: "Owner")
    var book = BusinessBook()
    XCTAssertFalse(book.applyStockBatch([BusinessStockInput(productID: created.id, quantity: -1)],
      mode: .receive, stagedProducts: [created], actor: actor))
    XCTAssertTrue(book.products.isEmpty)
    XCTAssertFalse(book.applyStockBatch([BusinessStockInput(productID: created.id, quantity: 7)],
      mode: .count, stagedProducts: [created], actor: actor, reason: .physicalCount))
    XCTAssertTrue(book.products.isEmpty)
    XCTAssertTrue(book.applyStockBatch([BusinessStockInput(productID: created.id, quantity: 7)],
      mode: .receive, stagedProducts: [created], actor: actor))
    XCTAssertEqual(book.products[0].quantity, 7)
    XCTAssertEqual(book.products[0].activity?.map(\.kind), [.created, .received])
  }

  func testSaleAuditCapturesCorrectedCountAndSaleWithoutDoubleDeduction() {
    let product = ShopProduct(name: "A", quantity: 0, cost: 10, price: 20)
    let actor = ShopTeamMember(name: "Seller")
    var book = BusinessBook(products: [product])
    var items = [ShopSaleItem(productID: product.id, productName: "A", quantity: 2, unitPrice: 20)]
    let saleID = UUID()
    XCTAssertTrue(book.recordSaleStock(&items, stagedProducts: [], corrections: [product.id: 5],
      actor: actor, saleID: saleID))
    XCTAssertEqual(book.products[0].quantity, 3)
    let activity = book.products[0].activity ?? []
    XCTAssertEqual(activity.map(\.kind), [.counted, .sold])
    XCTAssertEqual(activity.map(\.after), [5,3])
    XCTAssertEqual(activity.map(\.actorName), ["Seller","Seller"])
    XCTAssertEqual(activity.last?.saleID, saleID)
    XCTAssertEqual(items[0].stockPending, false)
    var shortage = [ShopSaleItem(productID: product.id, productName: "A", quantity: 10, unitPrice: 20)]
    XCTAssertTrue(book.recordSaleStock(&shortage, stagedProducts: [], corrections: [:], actor: actor, saleID: UUID()))
    XCTAssertEqual(book.products[0].quantity, 3)
    XCTAssertEqual(book.products[0].activity?.last?.kind, .pending)
    XCTAssertEqual(shortage[0].stockPending, true)
  }
}
