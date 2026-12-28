import XCTest
import SwiftData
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
    product.removeValue(forKey: "isService")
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
    XCTAssertTrue(decoded.products[0].tracksStock)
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
  func testMixedProductAndServiceSaleKeepsServiceOutOfInventory() throws {
    let shampoo = ShopProduct(name: "Shampoo", quantity: 8, cost: 500, price: 1_000)
    let haircut = ShopProduct(name: "Haircut", unit: "service", price: 2_000, isService: true)
    let actor = ShopTeamMember(name: "Barber")
    var book = BusinessBook(products: [shampoo])
    let saleID = UUID()
    var items = [
      ShopSaleItem(productID: shampoo.id, productName: shampoo.name, quantity: 2, unitPrice: shampoo.price),
      ShopSaleItem(productID: haircut.id, productName: haircut.name, quantity: 3, unitPrice: haircut.price)
    ]
    XCTAssertEqual(BusinessSaleMath.total(items), 8_000)
    XCTAssertTrue(book.recordSaleStock(&items, stagedProducts: [haircut], corrections: [:],
      actor: actor, saleID: saleID))
    XCTAssertEqual(book.products.map(\.quantity), [6, 0])
    XCTAssertEqual(book.inventoryProducts.map(\.id), [shampoo.id])
    XCTAssertEqual(book.services.map(\.id), [haircut.id])
    XCTAssertTrue(book.lowStock.isEmpty)
    XCTAssertTrue(book.stockToCount.isEmpty)
    XCTAssertEqual(items[0].stockPending, false)
    XCTAssertEqual(items[1].stockPending, false)
    XCTAssertEqual(items[1].isService, true)
    let service = try XCTUnwrap(book.services.first)
    XCTAssertEqual(service.activity?.map(\.kind), [.created, .serviceSold])
    XCTAssertEqual(service.activity?.last?.saleID, saleID)
    XCTAssertNil(service.latestStockActivity)
    let sale = ShopSale(id: saleID, total: 8_000, paid: 8_000, items: items)
    book.sales.append(sale)
    let restored = try JSONDecoder().decode(BusinessBook.self, from: JSONEncoder().encode(book))
    XCTAssertEqual(restored.products, book.products)
    XCTAssertEqual(restored.sales, book.sales)
  }

  func testInventoryRejectsServicesAndPreservesExistingData() {
    let product = ShopProduct(name: "Shampoo", quantity: 5, price: 1000)
    let service = ShopProduct(name: "Haircut", unit: "service", price: 2000, isService: true)
    let actor = ShopTeamMember(name: "Owner")
    var book = BusinessBook(products: [product, service])
    let inputs = [BusinessStockInput(productID: product.id, quantity: 2),
                  BusinessStockInput(productID: service.id, quantity: 3)]
    XCTAssertFalse(book.applyStockBatch(inputs, mode: .receive, actor: actor))
    XCTAssertFalse(book.applyStockBatch([inputs[1]], mode: .count, actor: actor, reason: .physicalCount))
    XCTAssertEqual(book.products, [product, service])
    var items = [ShopSaleItem(productID: service.id, productName: service.name, quantity: 1, unitPrice: service.price)]
    XCTAssertFalse(book.recordSaleStock(&items, stagedProducts: [], corrections: [service.id: 5],
      actor: actor, saleID: UUID()))
    XCTAssertEqual(book.products, [product, service])
    var changed = product
    changed.isService = true
    XCTAssertFalse(book.saveProduct(changed, actor: actor, editing: true))
    var updated = service
    updated.price = 2500
    XCTAssertTrue(book.saveProduct(updated, actor: actor, editing: true))
    XCTAssertEqual(book.services.first?.price, 2500)
    XCTAssertEqual(book.products[0], product)
  }

  func testImportedServiceReportRecordsSaleWithoutStock() throws {
    let message = """
    SALE REPORT
    Seller: Jean
    Items: Haircut x 2 @ 2000
    Total: RWF 4000
    Payment: Cash
    """
    let report = try XCTUnwrap(StaffSaleReport.parse(message))
    let service = ShopProduct(name: "Haircut", unit: "service", price: 2000, isService: true)
    var items = report.items
    items[0].productID = service.id
    var book = BusinessBook(products: [service])
    XCTAssertEqual(BusinessSaleMath.total(items), report.total)
    XCTAssertTrue(book.recordSaleStock(&items, stagedProducts: [], corrections: [:],
      actor: ShopTeamMember(name: "Jean"), saleID: UUID()))
    XCTAssertEqual(items[0].isService, true)
    XCTAssertEqual(items[0].stockPending, false)
    XCTAssertEqual(book.products[0].quantity, 0)
    XCTAssertTrue(book.stockToCount.isEmpty)
  }

  func testAdaptiveCatalogModesAndServiceDurationPreserveLegacyProducts() throws {
    let product = ShopProduct(name: "Shampoo", quantity: 4, price: 3_000)
    let service = ShopProduct(name: "Haircut", unit: "service", price: 5_000,
                              isService: true, durationMinutes: 30)
    let actor = ShopTeamMember(name: "Owner")
    var book = BusinessBook()
    XCTAssertEqual(book.catalogMode, .empty)
    XCTAssertTrue(book.saveProduct(service, actor: actor, editing: false))
    XCTAssertEqual(book.catalogMode, .services)
    XCTAssertEqual(book.catalogMode.title, "Catalog")
    XCTAssertTrue(book.saveProduct(product, actor: actor, editing: false))
    XCTAssertEqual(book.catalogMode, .mixed)
    XCTAssertEqual(BusinessBook(products: [product]).catalogMode, .products)
    XCTAssertTrue(BusinessCatalogFilter.services.includes(service))
    XCTAssertFalse(BusinessCatalogFilter.services.includes(product))
    var edited = service
    edited.durationMinutes = 45
    XCTAssertTrue(book.saveProduct(edited, actor: actor, editing: true))
    XCTAssertEqual(book.services.first?.durationMinutes, 45)
    edited.durationMinutes = -1
    XCTAssertFalse(book.saveProduct(edited, actor: actor, editing: true))
    XCTAssertEqual(book.services.first?.durationMinutes, 45)
    let legacy = try JSONDecoder().decode(ShopProduct.self, from: JSONEncoder().encode(product))
    XCTAssertTrue(legacy.tracksStock)
    XCTAssertNil(legacy.durationMinutes)
  }

  func testMixedReportWithoutServiceQuantityAndPerformerHistory() throws {
    let haircut = ShopProduct(name: "Haircut", unit: "service", price: 5_000, isService: true)
    let manicure = ShopProduct(name: "Manicure", unit: "service", price: 8_000, isService: true)
    let shampoo = ShopProduct(name: "Shampoo", quantity: 4, price: 3_000)
    let actor = ShopTeamMember(name: "Jean")
    let other = ShopTeamMember(name: "Aline")
    let report = try XCTUnwrap(StaffSaleReport.parse("""
    SALE REPORT
    Seller: Jean
    Items: Haircut @ 5000; Manicure @ 8000; Shampoo x 1 @ 3000
    Total: RWF 16000
    Payment: Cash
    """))
    var items = report.items
    XCTAssertEqual(items.map(\.quantity), [1, 1, 1])
    XCTAssertEqual(items.map(\.productName), ["Haircut", "Manicure", "Shampoo"])
    items[0].productID = haircut.id
    items[0].performerID = actor.id
    items[0].performerName = actor.name
    items[1].productID = manicure.id
    items[1].performerID = other.id
    items[1].performerName = other.name
    items[2].productID = shampoo.id
    let saleID = UUID()
    var book = BusinessBook(products: [haircut, manicure, shampoo])
    XCTAssertEqual(BusinessSaleMath.total(items), 16_000)
    XCTAssertTrue(book.recordSaleStock(&items, stagedProducts: [], corrections: [:],
      actor: actor, saleID: saleID))
    XCTAssertEqual(book.products.map(\.quantity), [0, 0, 3])
    XCTAssertEqual(book.products[1].activity?.last?.actorName, "Jean")
    XCTAssertEqual(book.products[1].activity?.last?.detail, "Service recorded · Aline")
    book.sales.append(ShopSale(id: saleID, seller: actor.name, total: 16_000, paid: 16_000, items: items))
    XCTAssertEqual(book.revenue(for: haircut.id), 5_000)
    XCTAssertEqual(book.revenue(for: manicure.id), 8_000)
    XCTAssertEqual(book.sales(for: manicure.id).map(\.id), [saleID])
    let restored = try JSONDecoder().decode(BusinessBook.self, from: JSONEncoder().encode(book))
    XCTAssertEqual(restored.sales, book.sales)
    XCTAssertEqual(restored.products, book.products)
    XCTAssertNil(StaffSaleReport.parse("""
    SALE REPORT
    Seller: Jean
    Items: Haircut @ 5000; invalid line
    Total: RWF 5000
    Payment: Cash
    """))
  }

  func testCatalogActivationDoesNotDeleteExistingItems() throws {
    let product = ShopProduct(name: "Shampoo", quantity: 4, price: 3000)
    let service = ShopProduct(name: "Haircut", unit: "service", price: 5000, isService: true)
    var book = BusinessBook(products: [product, service])
    XCTAssertEqual(book.catalogMode, .mixed)
    book.setCatalogEnabled(false, service: false)
    XCTAssertEqual(book.catalogMode, .services)
    XCTAssertEqual(book.enabledCatalogItems.map(\.id), [service.id])
    XCTAssertEqual(book.products.count, 2)
    var sale = [ShopSaleItem(productID: product.id, productName: product.name, quantity: 1, unitPrice: product.price)]
    XCTAssertFalse(book.recordSaleStock(&sale, stagedProducts: [], corrections: [:],
      actor: book.defaultTeamMember, saleID: UUID()))
    XCTAssertEqual(book.products, [product, service])
    book.setCatalogEnabled(false, service: true)
    XCTAssertEqual(book.catalogMode, .empty)
    book.setCatalogEnabled(true, service: false)
    XCTAssertEqual(book.catalogMode, .products)
    let restored = try JSONDecoder().decode(BusinessBook.self, from: JSONEncoder().encode(book))
    XCTAssertEqual(restored.enabledCatalogItems.map(\.id), [product.id])
    XCTAssertEqual(restored.products.count, 2)
  }

  func testTimelineUsesSaleAndRepaymentDatesIndependently() throws {
    let cal = Calendar.current
    let now = cal.startOfDay(for: Date()).addingTimeInterval(3600)
    let yesterday = try XCTUnwrap(cal.date(byAdding: .day, value: -1, to: now))
    let oldCredit = ShopSale(date: yesterday, customer: "Earlier customer", payment: "Credit",
      total: 6000, paid: 3000, paymentReceipts: [SalePaymentReceipt(amount: 3000, date: now, method: "Cash")])
    let saleToday = ShopSale(date: now, customer: "Current customer", payment: "Credit", total: 5000, paid: 1000)
    let book = BusinessBook(sales: [oldCredit, saleToday])
    var period = Filters()
    XCTAssertEqual(book.salesTotal(in: period, now: now), 5000)
    XCTAssertEqual(book.collected(in: period, now: now), 4000)
    XCTAssertEqual(book.creditDue(in: period, now: now), 4000)
    period.period = "Yesterday"
    XCTAssertEqual(book.salesTotal(in: period, now: now), 6000)
    XCTAssertEqual(book.collected(in: period, now: now), 0)
    XCTAssertEqual(book.creditDue(in: period, now: now), 3000)
    period.period = "Custom"; period.start = yesterday; period.end = now
    XCTAssertEqual(book.salesTotal(in: period, now: now), 11000)
    XCTAssertEqual(book.collected(in: period, now: now), 4000)
    period.period = "All time"
    XCTAssertEqual(book.creditDue(in: period, now: now), 7000)
  }

  func testLegacyCreditCanBeRepaidAndRetainsSettledHistory() throws {
    let sale = ShopSale(customer: "Earlier customer", payment: "Credit", total: 8000)
    var book = BusinessBook(sales: [sale])
    XCTAssertTrue(book.isUnlinkedCredit(sale))
    XCTAssertEqual(book.sales[0].paymentStatus, .unpaid)
    XCTAssertFalse(book.repayCreditCash(saleIDs: [sale.id], amount: 9000))
    XCTAssertEqual(book.sales[0].paid, 0)
    XCTAssertTrue(book.repayCreditCash(saleIDs: [sale.id], amount: 3000))
    XCTAssertEqual(book.sales[0].paymentStatus, .partial)
    XCTAssertTrue(book.repayCreditCash(saleIDs: [sale.id], amount: 5000))
    XCTAssertEqual(book.sales[0].paymentStatus, .paid)
    XCTAssertEqual(book.sales[0].payment, "Credit")
    XCTAssertEqual(book.sales[0].balanceDue, 0)
    XCTAssertEqual(book.sales[0].paymentReceipts?.map(\.amount), [3000, 5000])
    XCTAssertTrue(book.isUnlinkedCredit(book.sales[0]))
    XCTAssertEqual(book.sales[0].id, sale.id)
    XCTAssertFalse(book.repayCreditCash(saleIDs: [sale.id], amount: 1))
    let restored = try JSONDecoder().decode(BusinessBook.self, from: JSONEncoder().encode(book))
    XCTAssertEqual(restored.sales, book.sales)
  }

  func testStaffReportAcceptsRecordedByAndServedBy() throws {
    let report = try XCTUnwrap(StaffSaleReport.parse("""
    SALE REPORT
    Recorded by: Jean
    Served by: Aline
    Items: Haircut @ 5000
    Total: RWF 5000
    Payment: Cash
    """))
    XCTAssertEqual(report.seller, "Jean")
    XCTAssertEqual(report.servedBy, "Aline")
  }


  @MainActor func testBusinessRestoreAndClearDoNotReplacePersonalSnapshot() throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: Snapshot.self, configurations: config)
    let context = container.mainContext
    let personal = Store()
    personal.load(context)
    var ledger = personal.book
    ledger.exchangeRate = 1234
    XCTAssertTrue(personal.save(ledger))
    let business = BusinessStore()
    business.load(context)
    let old = BusinessBook(shopName: "Old workspace", products: [ShopProduct(name: "Old product", price: 1000)],
      ready: true)
    XCTAssertTrue(business.save(old))
    let next = BusinessBook(shopName: "Restored shop", sales: [ShopSale(customer: "Legacy",
      payment: "Credit", total: 5000)], ready: true, sellsProducts: false, sellsServices: true)
    XCTAssertTrue(business.replaceData(next))
    XCTAssertEqual(business.book.shopName, next.shopName)
    XCTAssertEqual(business.book.creditDue, 5000)
    var invalid = next
    invalid.sales[0].paid = 6000
    XCTAssertFalse(business.replaceData(invalid))
    XCTAssertEqual(business.book.creditDue, 5000)
    XCTAssertTrue(business.clearData())
    XCTAssertTrue(business.book.products.isEmpty)
    XCTAssertTrue(business.book.sales.isEmpty)
    XCTAssertFalse(business.book.productsEnabled)
    XCTAssertFalse(business.book.servicesEnabled)
    let rereadPersonal = Store()
    rereadPersonal.load(context)
    XCTAssertEqual(rereadPersonal.book.exchangeRate, 1234)
    XCTAssertEqual(personal.book.exchangeRate, 1234)
    let rereadBusiness = BusinessStore()
    rereadBusiness.load(context)
    XCTAssertTrue(rereadBusiness.book.sales.isEmpty)
    XCTAssertEqual(try context.fetch(FetchDescriptor<Snapshot>()).count, 2)
  }

  func testUnpaidSaleCancellationRestoresOnlyAuditedStockAndPreservesHistory() throws {
    let actor = ShopTeamMember(name: "Owner")
    let shampoo = ShopProduct(name: "Shampoo", quantity: 5, price: 3000)
    let haircut = ShopProduct(name: "Haircut", unit: "service", price: 5000, isService: true)
    var book = BusinessBook(products: [shampoo, haircut])
    let sale = ShopSale(customer: "Aline", seller: actor.name, payment: "Credit", total: 8000,
      paid: 0, items: [
        ShopSaleItem(productID: shampoo.id, productName: shampoo.name, quantity: 1, unitPrice: 3000),
        ShopSaleItem(productID: haircut.id, productName: haircut.name, quantity: 1, unitPrice: 5000)
      ], staffReportReference: "report-42")
    XCTAssertTrue(book.recordStaffSale(sale, stagedProducts: [], corrections: [:], actor: actor))
    XCTAssertEqual(book.products[0].quantity, 4)
    XCTAssertEqual(book.creditDue, 8000)
    XCTAssertFalse(book.removeCatalogItem(haircut.id, actor: actor))
    XCTAssertTrue(book.cancelSale(sale.id, reason: "Customer cancelled before payment", actor: actor))
    XCTAssertEqual(book.products[0].quantity, 5)
    XCTAssertEqual(book.products[1].quantity, 0)
    XCTAssertEqual(book.products[0].activity?.last?.kind, .saleCancelled)
    XCTAssertEqual(book.products[1].activity?.last?.kind, .serviceCancelled)
    XCTAssertTrue(book.sales[0].isCancelled)
    XCTAssertEqual(book.sales[0].date, sale.date)
    XCTAssertEqual(book.sales[0].total, 8000)
    XCTAssertEqual(book.creditDue, 0)
    XCTAssertEqual(book.salesTotal(in: Filters(period: "All time")), 0)
    XCTAssertEqual(book.saleHistory(in: Filters(period: "All time")).count, 1)
    XCTAssertEqual(book.revenue(for: haircut.id), 0)
    XCTAssertFalse(book.cancelSale(sale.id, reason: "Repeat", actor: actor))
    XCTAssertFalse(book.repayCreditCash(saleIDs: [sale.id], amount: 1))
    XCTAssertTrue(book.hasStaffReportReference("REPORT-42"))
    XCTAssertTrue(book.removeCatalogItem(haircut.id, actor: actor))
    XCTAssertTrue(book.products[1].isArchived)
    XCTAssertFalse(book.enabledCatalogItems.contains { $0.id == haircut.id })
    XCTAssertFalse(book.removeCatalogItem(shampoo.id, actor: actor))
    let roundTrip = try JSONDecoder().decode(BusinessBook.self, from: JSONEncoder().encode(book))
    XCTAssertEqual(roundTrip.sales, book.sales)
    XCTAssertEqual(roundTrip.products, book.products)
    XCTAssertTrue(book.restoreCatalogItem(haircut.id, actor: actor))
    XCTAssertEqual(book.products[1].id, haircut.id)
    XCTAssertTrue(book.enabledCatalogItems.contains { $0.id == haircut.id })
  }

  func testCancellationDoesNotInventStockAndRejectsLaterCountOrPayment() {
    let actor = ShopTeamMember(name: "Owner")
    let product = ShopProduct(name: "Widget", quantity: 0, price: 1000)
    var book = BusinessBook(products: [product])
    func sale() -> ShopSale {
      ShopSale(customer: "Customer", payment: "Credit", total: 1000, items: [
        ShopSaleItem(productID: product.id, productName: product.name, quantity: 1, unitPrice: 1000)
      ])
    }
    let pending = sale()
    XCTAssertTrue(book.recordStaffSale(pending, stagedProducts: [], corrections: [:], actor: actor))
    XCTAssertEqual(book.products[0].quantity, 0)
    XCTAssertTrue(book.cancelSale(pending.id, reason: "Not sold", actor: actor))
    XCTAssertEqual(book.products[0].quantity, 0)
    XCTAssertEqual(book.products[0].stockNeedsCount, true)
    XCTAssertTrue(book.applyStockBatch([BusinessStockInput(productID: product.id, quantity: 5)],
      mode: .count, actor: actor, reason: .physicalCount))
    let counted = sale()
    XCTAssertTrue(book.recordStaffSale(counted, stagedProducts: [], corrections: [:], actor: actor))
    XCTAssertTrue(book.applyStockBatch([BusinessStockInput(productID: product.id, quantity: 4)],
      mode: .count, actor: actor, reason: .physicalCount))
    XCTAssertFalse(book.cancelSale(counted.id, reason: "Too late", actor: actor))
    XCTAssertEqual(book.products[0].quantity, 4)
    let partial = sale()
    XCTAssertTrue(book.recordStaffSale(partial, stagedProducts: [], corrections: [:], actor: actor))
    XCTAssertTrue(book.repayCreditCash(saleIDs: [partial.id], amount: 500))
    XCTAssertFalse(book.cancelSale(partial.id, reason: "Paid", actor: actor))
    XCTAssertFalse(book.editUnpaidSale(partial.id, saleDate: partial.date, customer: "New name",
      phone: "1234", recordedBy: actor.name, actor: actor))
    XCTAssertEqual(book.products[0].quantity, 3)
  }

  func testUnpaidSaleMetadataEditingAndUnusedCatalogDeletion() throws {
    let actor = ShopTeamMember(name: "Owner")
    let unused = ShopProduct(name: "Unused service", unit: "service", price: 100, isService: true)
    let used = ShopProduct(name: "Product", quantity: 3, price: 900)
    var book = BusinessBook(products: [unused, used])
    XCTAssertTrue(book.removeCatalogItem(unused.id, actor: actor))
    XCTAssertEqual(book.products.map(\.id), [used.id])
    XCTAssertTrue(book.servicesEnabled)
    let sale = ShopSale(customer: "Old customer", payment: "Credit", total: 900, items: [
      ShopSaleItem(productID: used.id, productName: used.name, quantity: 1, unitPrice: 900)
    ])
    XCTAssertTrue(book.recordStaffSale(sale, stagedProducts: [], corrections: [:], actor: actor))
    let original = book.sales[0]
    XCTAssertTrue(book.editUnpaidSale(sale.id, saleDate: sale.date.addingTimeInterval(-60),
      customer: "New customer", phone: "0781234567", recordedBy: actor.name, actor: actor))
    XCTAssertEqual(book.sales[0].customer, "New customer")
    XCTAssertEqual(book.sales[0].items, original.items)
    XCTAssertEqual(book.sales[0].total, original.total)
    XCTAssertEqual(book.sales[0].edits?.count, 1)
    XCTAssertEqual(book.products[0].quantity, 2)
    XCTAssertFalse(book.removeCatalogItem(used.id, actor: actor))
    var changedUnit = used
    changedUnit.unit = "box"
    XCTAssertFalse(book.saveProduct(changedUnit, actor: actor, editing: true))
  }

}
