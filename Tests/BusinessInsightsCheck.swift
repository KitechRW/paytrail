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
    print("Business history filters, cancellation exclusion, item/staff rankings and dated monthly collections passed")
  }
}
