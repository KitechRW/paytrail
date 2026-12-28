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
    try businessChecks(password: password, personalData: encoded)
    print("Personal and Business encrypted backup checks passed")
  }

  static func businessChecks(password: String, personalData: Data) throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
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
    var items = [
      ShopSaleItem(productID: product.id, productName: product.name, quantity: 1, unitPrice: 3000),
      ShopSaleItem(productID: service.id, productName: service.name, quantity: 1, unitPrice: 5000,
        performerID: staff.id, performerName: staff.name)
    ]
    precondition(book.recordSaleStock(&items, stagedProducts: [], corrections: [:], actor: actor, saleID: saleID))
    book.sales.append(ShopSale(id: saleID, date: now, customer: customer.name, seller: actor.name,
      payment: "Credit", total: 8000, items: items, customerID: customer.id, customerPhone: customer.phone))
    precondition(book.repayCreditCash(saleIDs: [saleID], amount: 2000, date: now.addingTimeInterval(60)))
    let legacy = ShopSale(date: now, customer: "Unlinked older credit", payment: "Credit", total: 3000)
    book.sales.append(legacy)
    precondition(book.repayCreditCash(saleIDs: [legacy.id], amount: 3000, date: now.addingTimeInterval(90)))
    var receipt = Entry(amount: 1200, date: now, method: "MTN MoMo", status: "Successful",
      direction: "Income", payee: "Synthetic sender", purpose: "Payment")
    receipt.confirmationID = "SYNTHETIC123"
    book.unassignedPayments = [receipt]
    book.setCatalogEnabled(false, service: false)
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
    print("Business catalog, sales, stock, service staff, customer credit, settled legacy credit, receipts and settings round trip passed")
  }

}
