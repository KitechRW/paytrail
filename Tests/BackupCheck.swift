import Foundation

@main struct BackupCheck {
  static func main() throws {
    let password = "test backup • sample"
    let source = Data("sample receipt".utf8)
    let encoded = try ProtectedBackup.seal(source, password: password)
    let backup = try JSONDecoder().decode(ProtectedBackup.self, from: encoded)
    let restored = try backup.open(password)
    precondition(restored == source)
    precondition((try? backup.open("different")) == nil)
    var modified = backup.payload
    modified[0] ^= 1
    let altered = ProtectedBackup(format: backup.format, salt: backup.salt, payload: modified)
    precondition((try? altered.open(password)) == nil)
    reportChecks()
    lifecycleChecks()
    try businessChecks(password: password, personalData: encoded)
    print("Personal and Business encrypted backup checks passed")
  }

  static func reportChecks() {
    let legacy = """
      SALE REPORT
      Seller: Synthetic recorder
      Customer: Synthetic customer
      Items: Synthetic haircut @ 5000; Synthetic shampoo x 1 @ 3000
      Total: RWF 8000
      Payment: Credit
      """
    let unreferenced = StaffSaleReport.parse(legacy)
    precondition(unreferenced?.reference == nil && unreferenced?.reportedDate == nil)
    precondition(unreferenced?.requiresDateReview == true)
    let text = legacy + "\nReference: shop-20261227-001\nDate: 2026-12-27 14:30"
    let report = StaffSaleReport.parse(text)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let expected = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 14, minute: 30))
    precondition(report?.reference == "SHOP-20261227-001")
    precondition(report?.date == expected && report?.reportedDate == expected)
    precondition(report?.requiresDateReview == false)
    precondition(report?.items.count == 2 && report?.items[0].quantity == 1)
    let dateOnly = StaffSaleReport.parse(legacy + "\nDate: 2026-12-27")
    precondition(dateOnly?.reportedDate != nil && dateOnly?.requiresDateReview == true)
    precondition(StaffSaleReport.parse(legacy + "\nDate: 2026-02-30 10:00") == nil)
    precondition(StaffSaleReport.parse(legacy + "\nDate: ") == nil)
    precondition(StaffSaleReport.parse(legacy + "\nReference: bad ref") == nil)
    precondition(StaffSaleReport.parse(legacy + "\nReference: ") == nil)
    precondition(StaffSaleReport.parse(legacy + "\nReference: SHOP-001\nReport ID: SHOP-002") == nil)
    let sameItemsDistinctSale = StaffSaleReport.parse(text.replacingOccurrences(of: "-001", with: "-002"))
    precondition(sameItemsDistinctSale?.reference == "SHOP-20261227-002")
    print("Staff report new dates and references, legacy review and malformed input checks passed")
  }

  static func businessChecks(password: String, personalData: Data) throws {
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 600)
    let actor = ShopTeamMember(name: "Synthetic owner", role: "Owner")
    let staff = ShopTeamMember(name: "Synthetic service staff")
    let customer = ShopCustomer(name: "Synthetic customer", phone: "0700000000")
    let product = ShopProduct(name: "Synthetic shampoo", cost: 1000, price: 3000, lowStock: 2)
    let service = ShopProduct(name: "Synthetic haircut", unit: "service", price: 5000, isService: true, durationMinutes: 30)
    var book = BusinessBook(shopName: "Backup fixture", team: [actor, staff],
      defaultSellerID: actor.id, customers: [customer], ready: true, sellsProducts: true, sellsServices: true)
    precondition(book.saveProduct(product, actor: actor, editing: false))
    precondition(book.saveProduct(service, actor: actor, editing: false))
    precondition(book.applyStockBatch([BusinessStockInput(productID: product.id, quantity: 4)],
      mode: .receive, actor: actor))
    let saleID = UUID()
    let items = [
      ShopSaleItem(productID: product.id, productName: product.name, quantity: 1, unitPrice: 3000),
      ShopSaleItem(productID: service.id, productName: service.name, quantity: 1, unitPrice: 5000,
        performerID: staff.id, performerName: staff.name)
    ]
    let imported = ShopSale(id: saleID, date: now, customer: customer.name, seller: actor.name,
      payment: "Credit", total: 8000, items: items, customerID: customer.id,
      customerPhone: customer.phone, staffReportReference: "SHOP-001")
    precondition(book.recordStaffSale(imported, stagedProducts: [], corrections: [:], actor: actor))
    var repeated = imported
    repeated.id = UUID()
    repeated.staffReportReference = "shop-001"
    precondition(!book.recordStaffSale(repeated, stagedProducts: [], corrections: [:], actor: actor))
    precondition(book.sales.count == 1 && book.products[0].quantity == 3)
    precondition(book.repayCreditCash(saleIDs: [saleID], amount: 2000, date: now.addingTimeInterval(60)))
    let legacy = ShopSale(date: now, customer: "Unlinked older credit", payment: "Credit", total: 3000)
    book.sales.append(legacy)
    precondition(book.repayCreditCash(saleIDs: [legacy.id], amount: 3000, date: now.addingTimeInterval(90)))
    var cancelled = imported
    cancelled.id = UUID()
    cancelled.staffReportReference = "SHOP-002"
    cancelled.payment = "MTN MoMo"
    precondition(book.recordStaffSale(cancelled, stagedProducts: [], corrections: [:], actor: actor))
    precondition(book.products[0].quantity == 2)
    precondition(book.cancelSale(cancelled.id, reason: "Payment not successful", actor: actor))
    precondition(book.products[0].quantity == 3 && book.sales.last?.isCancelled == true)
    var receipt = Entry(amount: 1200, date: now, method: "MTN MoMo", status: "Successful",
      direction: "Income", payee: "Synthetic sender", purpose: "Payment")
    receipt.confirmationID = "SYNTHETIC123"
    book.unassignedPayments = [receipt]
    book.setCatalogEnabled(false, service: false)
    let expense = ShopExpenseDetails(date: now, amount: 900, category: .rent,
      payee: "Synthetic landlord", payment: .cash, recorderID: actor.id,
      recordedBy: actor.name, note: "Synthetic paid rent")
    let expenseReceipt = Data("synthetic receipt".utf8)
    precondition(book.addExpense(expense, receipt: expenseReceipt, actor: actor))
    let expenseID = book.expenses!.last!.id
    var amended = expense
    amended.amount = 1000
    precondition(!book.editExpense(expenseID, details: amended, receipt: nil, actor: actor))
    precondition(book.editExpense(expenseID, details: amended, receipt: expenseReceipt, actor: actor))
    var procurement = expense
    procurement.amount = 2000
    procurement.category = .inventory
    procurement.payee = "Synthetic supplier"
    precondition(book.addExpense(procurement, receipt: nil, actor: actor))
    let voidedID = book.expenses!.last!.id
    precondition(book.voidExpense(voidedID, reason: "Entered twice", actor: actor))
    precondition(!book.editExpense(voidedID, details: procurement, receipt: nil, actor: actor))
    precondition(book.products[0].quantity == 3)
    precondition(book.validBackup)
    let encoded = try BusinessBackup.seal(book, password: password)
    let protected = try BusinessBackup.inspect(encoded)
    let restored = try BusinessBackup.open(protected, password: password)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let originalJSON = try encoder.encode(book)
    let restoredJSON = try encoder.encode(restored.book)
    precondition(originalJSON == restoredJSON)
    precondition(restored.book.products[0].quantity == 3)
    precondition(restored.book.creditDue == 6000)
    precondition(restored.book.sales[1].payment == "Credit" && restored.book.sales[1].balanceDue == 0)
    precondition(restored.book.isUnlinkedCredit(restored.book.sales[1]))
    precondition(restored.book.productsEnabled == false && restored.book.servicesEnabled == true)
    precondition(restored.book.sales[0].date == now)
    precondition(restored.book.hasStaffReportReference("SHOP-001"))
    precondition(restored.book.hasStaffReportReference("shop-002")) // cancelled identity remains reserved
    precondition(restored.book.sales.last?.isCancelled == true)
    precondition(restored.book.expenses?.count == 2)
    precondition(restored.book.expenses?.first?.amount == 1000)
    precondition(restored.book.expenses?.first?.receipt == expenseReceipt)
    precondition(restored.book.expenses?.first?.revisions?.first?.previous.amount == 900)
    precondition(restored.book.expenses?.last?.isVoided == true)
    precondition(restored.book.expenses(in: Filters(period: "All time")).count == 1)
    // Decode a pre-expense snapshot with no new fields, preserving every old sale and stock record.
    var legacyObject = try JSONSerialization.jsonObject(with: originalJSON) as! [String: Any]
    legacyObject.removeValue(forKey: "expenses")
    if var sales = legacyObject["sales"] as? [[String: Any]] {
      for index in sales.indices {
        if var lines = sales[index]["items"] as? [[String: Any]] {
          for lineIndex in lines.indices { lines[lineIndex].removeValue(forKey: "purchaseUnitCost") }
          sales[index]["items"] = lines
        }
      }
      legacyObject["sales"] = sales
    }
    let migrated = try JSONDecoder().decode(BusinessBook.self, from: JSONSerialization.data(withJSONObject: legacyObject))
    precondition(migrated.expenses == nil && migrated.products.map(\.id) == book.products.map(\.id) && migrated.products.map(\.quantity) == book.products.map(\.quantity))
    precondition(migrated.sales.map(\.id) == book.sales.map(\.id) && migrated.validBackup)
    var replay = restored.book
    replay.setCatalogEnabled(true, service: false)
    let originalSales = replay.sales
    let originalProducts = replay.products
    precondition(!replay.recordStaffSale(repeated, stagedProducts: [], corrections: [:], actor: actor))
    repeated.staffReportReference = "SHOP-002"
    precondition(!replay.recordStaffSale(repeated, stagedProducts: [], corrections: [:], actor: actor))
    precondition(replay.sales == originalSales && replay.products == originalProducts)
    repeated.staffReportReference = "SHOP-003"
    precondition(replay.recordStaffSale(repeated, stagedProducts: [], corrections: [:], actor: actor))
    precondition(replay.sales.count == originalSales.count + 1 && replay.products[0].quantity == 2)
    precondition((try? BusinessBackup.open(protected, password: "wrong")) == nil)
    precondition((try? BusinessBackup.inspect(personalData)) == nil)
    precondition((try? protected.open(password)) == nil) // Personal reader rejects Business.
    precondition((try? BusinessBackup.inspect(originalJSON)) == nil)
    var tampered = protected.payload
    tampered[0] ^= 1
    let damaged = ProtectedBackup(format: protected.format, salt: protected.salt, payload: tampered)
    precondition((try? BusinessBackup.open(damaged, password: password)) == nil)
    var invalid = book
    invalid.sales[0].paid = invalid.sales[0].total + 1
    precondition(!invalid.validBackup)
    precondition((try? BusinessBackup.seal(invalid, password: password)) == nil)
    var duplicate = book
    duplicate.sales.append(duplicate.sales[0])
    precondition(!duplicate.validBackup)
    var duplicateReference = book
    duplicateReference.sales[1].staffReportReference = "shop-001"
    precondition(!duplicateReference.validBackup)
    var duplicateExpense = book
    duplicateExpense.expenses!.append(duplicateExpense.expenses!.first!)
    precondition(!duplicateExpense.validBackup)
    var invalidExpense = book
    invalidExpense.expenses![0].details.amount = -1
    precondition(!invalidExpense.validBackup)
    invalid = book
    invalid.sales[2].paid = 100
    precondition(!invalid.validBackup)
    print("Business catalog, sales, stock, service staff, customer credit, settled legacy credit, receipts and settings round trip passed")
    print("Business expense receipt, revision, void and pre-expense backup migration round trip passed")
    print("Staff report identity, original date and cancelled reference survived encrypted restore; repeated reports did not deduct stock")
  }

  static func lifecycleChecks() {
    let actor = ShopTeamMember(name: "Synthetic owner", role: "Owner")
    var book = BusinessBook(shopName: "Lifecycle fixture", team: [actor], ready: true,
      sellsProducts: true, sellsServices: true)
    let unused = ShopProduct(name: "Unused service", unit: "service", price: 1000, isService: true)
    let product = ShopProduct(name: "Synthetic product", price: 3000)
    let service = ShopProduct(name: "Synthetic service", unit: "service", price: 5000, isService: true)
    for item in [unused, product, service] {
      precondition(book.saveProduct(item, actor: actor, editing: false))
    }
    precondition(book.removeCatalogItem(unused.id, actor: actor))
    precondition(!book.products.contains { $0.id == unused.id })
    precondition(book.applyStockBatch([BusinessStockInput(productID: product.id, quantity: 2)],
      mode: .receive, actor: actor))
    precondition(!book.removeCatalogItem(product.id, actor: actor))
    let now = Date().addingTimeInterval(-3600)
    let sale = ShopSale(date: now, customer: "Synthetic client", seller: actor.name,
      payment: "Credit", total: 8000, items: [
        ShopSaleItem(productID: product.id, productName: product.name, quantity: 1, unitPrice: 3000),
        ShopSaleItem(productID: service.id, productName: service.name, quantity: 1, unitPrice: 5000)
      ])
    precondition(book.recordStaffSale(sale, stagedProducts: [], corrections: [:], actor: actor))
    precondition(book.products.first { $0.id == product.id }?.quantity == 1)
    precondition(!book.removeCatalogItem(service.id, actor: actor))
    let originalItems = book.sales[0].items
    precondition(book.editUnpaidSale(sale.id, saleDate: now, customer: "Updated customer",
      phone: "", recordedBy: actor.name, actor: actor))
    precondition(book.sales[0].total == 8000 && book.sales[0].items == originalItems)
    precondition(book.sales[0].edits?.count == 1)
    precondition(book.repayCreditCash(saleIDs: [sale.id], amount: 1000))
    precondition(!book.editUnpaidSale(sale.id, saleDate: now, customer: "Blocked edit",
      phone: "", recordedBy: actor.name, actor: actor))
    precondition(!book.cancelSale(sale.id, reason: "Already partly paid", actor: actor))
    // Preserve the sold service even though it has no inventory.
    precondition(book.removeCatalogItem(service.id, actor: actor))
    precondition(book.products.first { $0.id == service.id }?.isArchived == true)
    precondition(!book.enabledCatalogItems.contains { $0.id == service.id })
    precondition(book.restoreCatalogItem(service.id, actor: actor))
    precondition(book.enabledCatalogItems.contains { $0.id == service.id })
    precondition(book.sales.first?.items == originalItems && book.validBackup)
    print("Catalog deletion, archive/restore, protected payment edits and inventory guards passed")
  }

}
