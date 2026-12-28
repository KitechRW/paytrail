import Foundation

@main struct BusinessInsightsCheck {
  static func main() {
    let calendar = Calendar.current
    func date(_ month: Int, _ day: Int) -> Date {
      calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }
    let shampoo = ShopProduct(name: "Shampoo", price: 3000)
    let haircut = ShopProduct(name: "Haircut", unit: "service", price: 5000, isService: true)
    let customer = ShopCustomer(name: "Aline", phone: "0781234567")
    let productItem = ShopSaleItem(productID: shampoo.id, productName: "Old shampoo name", quantity: 1, unitPrice: 3000)
    let serviceItem = ShopSaleItem(productID: haircut.id, productName: "Haircut", quantity: 1, unitPrice: 5000, isService: true, performerName: "Jean")
    let earlier = ShopSale(date: date(11, 20), customer: customer.name, seller: "Owner", payment: "Credit",
      total: 8000, paid: 2000, items: [productItem, serviceItem],
      paymentReceipts: [SalePaymentReceipt(amount: 2000, date: date(12, 7), method: "Cash")],
      customerID: customer.id, customerPhone: customer.phone, staffReportReference: "SHOP-1")
    let current = ShopSale(date: date(12, 15), seller: "Jean", total: 3000, paid: 3000, items: [productItem])
    let cancellation = ShopSaleCancellation(date: date(12, 20), actorID: UUID(), actorName: "Owner", reason: "Failed sale")
    let cancelled = ShopSale(date: date(12, 20), seller: "Jean", payment: "Credit", total: 8000, items: [productItem, serviceItem], cancellation: cancellation, staffReportReference: "SHOP-2")
    var book = BusinessBook(shopName: "Test", products: [shampoo, haircut], sales: [earlier, current, cancelled])
    book.customers = [customer]
    let all = book.saleHistory(in: Filters(period: "All time"), now: date(12, 28))
    assert(all.count == 3)
    assert(BusinessSalesFilters(lifecycle: "Active").select(all).count == 2)
    assert(BusinessSalesFilters(lifecycle: "Cancelled").select(all).map(\.id) == [cancelled.id])
    assert(BusinessSalesFilters(credit: "Outstanding").select(all).map(\.id) == [earlier.id])
    assert(BusinessSalesFilters(query: "shop-1").select(all).map(\.id) == [earlier.id])
    assert(BusinessSalesFilters(item: shampoo.id.uuidString, staff: "jean").select(all).count == 3)
    assert(BusinessSalesFilters(customer: customer.id.uuidString).select(all).map(\.id) == [earlier.id])
    let items = BusinessInsightsData.items(all, book: book)
    assert(items.first?.name == "Shampoo" && items.first?.amount == 6000)
    assert(BusinessInsightsData.servedBy(all).first?.amount == 5000)
    assert(BusinessInsightsData.recordedBy(all).first?.name == "Owner")
    let months = BusinessInsightsData.months(book: book, period: Filters(period: "This month"), now: date(12, 28))
    assert(months.count == 6)
    assert(months[4].sales == 8000 && months[4].collected == 0)
    assert(months[5].sales == 3000 && months[5].collected == 5000 && months[5].toDate)
    let december = BusinessInsightsData.trend(book: book, period: Filters(period: "This month"), now: date(12, 28))
    assert(december.bucket == .day)
    assert(december.points.reduce(0) { $0 + $1.sales } == 3000)
    assert(december.points.reduce(0) { $0 + $1.collected } == 5000)
    assert(december.points.first { calendar.isDate($0.id, inSameDayAs: date(12, 7)) }?.collected == 2000)
    assert(december.points.first { calendar.isDate($0.id, inSameDayAs: date(12, 20)) }?.sales == 0)
    let november = BusinessInsightsData.trend(book: book, period: Filters(period: "Last month"), now: date(12, 28))
    assert(november.points.reduce(0) { $0 + $1.sales } == 8000)
    assert(november.points.reduce(0) { $0 + $1.collected } == 0)
    var custom = Filters(period: "Custom")
    custom.start = date(12, 7); custom.end = date(12, 7)
    let paymentOnly = BusinessInsightsData.trend(book: book, period: custom, now: date(12, 28))
    assert(paymentOnly.bucket == .hour)
    assert(paymentOnly.points.reduce(0) { $0 + $1.sales } == 0)
    assert(paymentOnly.points.reduce(0) { $0 + $1.collected } == 2000)
    let year = BusinessInsightsData.trend(book: book, period: Filters(period: "This year"), now: date(12, 28))
    assert(year.bucket == .month && year.points.count == 12)
    assert(year.points.reduce(0) { $0 + $1.sales } == 11000)
    assert(year.points.reduce(0) { $0 + $1.collected } == 5000)
    // Product cost snapshots stay fixed when the catalog price or cost is later changed.
    let actor = ShopTeamMember(name: "Owner", role: "Owner")
    var profitBook = BusinessBook(shopName: "Profit test", team: [actor], defaultSellerID: actor.id,
      ready: true, sellsProducts: true, sellsServices: true)
    let stocked = ShopProduct(name: "Shampoo", cost: 1000, price: 3000)
    precondition(profitBook.saveProduct(stocked, actor: actor, editing: false))
    precondition(profitBook.saveProduct(haircut, actor: actor, editing: false))
    precondition(profitBook.applyStockBatch([BusinessStockInput(productID: stocked.id, quantity: 3)],
      mode: .receive, actor: actor))
    let saleID = UUID()
    var sold = [
      ShopSaleItem(productID: stocked.id, productName: stocked.name, quantity: 1, unitPrice: 3000),
      ShopSaleItem(productID: haircut.id, productName: haircut.name, quantity: 1, unitPrice: 5000)
    ]
    precondition(profitBook.recordSaleStock(&sold, stagedProducts: [], corrections: [:], actor: actor, saleID: saleID))
    precondition(sold[0].purchaseUnitCost == 1000 && sold[1].purchaseUnitCost == nil)
    profitBook.sales.append(ShopSale(id: saleID, date: date(12, 15), seller: actor.name, total: 8000,
      paid: 8000, items: sold))
    var changed = profitBook.products.first { $0.id == stocked.id }!
    changed.cost = 2000
    precondition(profitBook.saveProduct(changed, actor: actor, editing: true))
    precondition(profitBook.sales[0].items?[0].purchaseUnitCost == 1000)

    let rent = ShopExpenseDetails(date: date(12, 11), amount: 800, category: .rent, payee: "Landlord",
      payment: .cash, recorderID: actor.id, recordedBy: actor.name)
    let inventory = ShopExpenseDetails(date: date(12, 12), amount: 2000, category: .inventory,
      payee: "Supplier", payment: .cash, recorderID: actor.id, recordedBy: actor.name)
    precondition(profitBook.addExpense(rent, receipt: nil, actor: actor, now: date(12, 28)))
    precondition(profitBook.addExpense(inventory, receipt: nil, actor: actor, now: date(12, 28)))
    let duplicateExpense = ShopExpenseDetails(date: date(12, 10), amount: 1000, category: .supplies,
      payee: "Mistake", payment: .cash, recorderID: actor.id, recordedBy: actor.name)
    precondition(profitBook.addExpense(duplicateExpense, receipt: nil, actor: actor, now: date(12, 28)))
    precondition(profitBook.voidExpense(profitBook.expenses!.last!.id, reason: "Duplicate", actor: actor, now: date(12, 28)))
    precondition(profitBook.products.first { $0.id == stocked.id }!.quantity == 2)

    let period = Filters(period: "This month")
    let pnl = profitBook.profit(in: period, now: date(12, 28))
    precondition(pnl.revenue == 8000 && pnl.collections == 8000)
    precondition(pnl.knownCostOfSales == 1000 && pnl.operatingExpenses == 800)
    precondition(pnl.inventoryPurchases == 2000 && pnl.cashOutflow == 2800)
    precondition(pnl.netProfit == 6200 && pnl.missingCostSales == 0)
    let profitTrend = BusinessInsightsData.trend(book: profitBook, period: period, now: date(12, 28))
    precondition(profitTrend.points.reduce(0) { $0 + ($1.netProfit ?? 0) } == 6200)
    precondition(profitTrend.points.first { calendar.isDate($0.id, inSameDayAs: date(12, 11)) }?.netProfit == -800)
    precondition(profitTrend.points.first { calendar.isDate($0.id, inSameDayAs: date(12, 12)) }?.netProfit == 0)
    precondition(BusinessExpenseFilters(query: "supplier").select(profitBook.expenseHistory(in: period, now: date(12, 28))).count == 1)
    precondition(BusinessExpenseFilters(status: "Voided").select(profitBook.expenseHistory(in: period, now: date(12, 28))).count == 1)

    // Missing legacy costs cannot be substituted using today's catalog price.
    profitBook.sales.append(ShopSale(date: date(12, 16), seller: actor.name,
      total: 3000, paid: 3000, items: [
        ShopSaleItem(productID: stocked.id, productName: stocked.name, quantity: 1, unitPrice: 3000)
      ]))
    let incomplete = profitBook.profit(in: period, now: date(12, 28))
    precondition(incomplete.netProfit == nil && incomplete.missingCostSales == 1 && incomplete.knownCostOfSales == 1000)
    let oldDate = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
    let delayed = ShopSale(date: oldDate, seller: actor.name, total: 3000, paid: 3000, items: [
      ShopSaleItem(productID: stocked.id, productName: stocked.name, quantity: 1, unitPrice: 3000)
    ], staffReportReference: "HISTORICAL-COST")
    precondition(profitBook.recordStaffSale(delayed, stagedProducts: [], corrections: [:], actor: actor))
    precondition(profitBook.sales.last?.items?.first?.purchaseUnitCost == nil)
    print("Business P&L, fixed product cost snapshots, inventory cash outflow, voids and expense-only trend checks passed")
    print("Business filtered dotted trend uses matching sales and payment dates; hourly, daily and monthly buckets passed")
    print("Business history filters, cancellation exclusion, item/staff rankings and dated monthly collections passed")
  }
}
