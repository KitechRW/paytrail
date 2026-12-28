import Foundation

struct BusinessFilterChoice: Identifiable, Equatable {
  let id: String
  let name: String
}

// Filters are independent of the shared period. Historical keys keep renamed catalog
// items and deleted team records searchable without mutating their original snapshots.
struct BusinessSalesFilters: Equatable {
  var lifecycle = ""
  var customer = ""
  var item = ""
  var staff = ""
  var method = ""
  var credit = ""
  var query = ""

  var hasAdvancedFilters: Bool {
    ![lifecycle, customer, item, staff, method, credit].allSatisfy(\.isEmpty)
  }

  static func customerKey(_ sale: ShopSale) -> String {
    if let id = sale.customerID { return id.uuidString }
    return "name:" + sale.customer.lowercased() + "|" + (sale.customerPhone ?? "")
  }
  static func itemKey(_ item: ShopSaleItem) -> String {
    if let id = item.productID { return id.uuidString }
    return "name:" + item.productName.lowercased()
  }
  static func staffKey(_ name: String) -> String { name.clean.lowercased() }

  static func sum(_ values: [Int]) -> Int {
    values.reduce(0) { result, value in
      let (next, overflow) = result.addingReportingOverflow(value)
      return overflow ? Int.max : next
    }
  }

  func select(_ rows: [ShopSale]) -> [ShopSale] {
    rows.filter { sale in
      if lifecycle == "Active" && sale.isCancelled { return false }
      if lifecycle == "Cancelled" && !sale.isCancelled { return false }
      if !customer.isEmpty && customer != Self.customerKey(sale) { return false }
      if !item.isEmpty && !(sale.items ?? []).contains(where: { Self.itemKey($0) == item }) { return false }
      if !staff.isEmpty && Self.staffKey(sale.seller) != staff
          && !(sale.items ?? []).contains(where: { Self.staffKey($0.performerName ?? "") == staff }) { return false }
      if !method.isEmpty && method != sale.payment { return false }
      if !credit.isEmpty {
        guard !sale.isCancelled, sale.payment == "Credit" else { return false }
        if credit == "Outstanding" && sale.balanceDue == 0 { return false }
        if credit == "Settled" && sale.balanceDue > 0 { return false }
      }
      let search = query.clean
      guard !search.isEmpty else { return true }
      var fields = [sale.customer, sale.customerPhone ?? "", sale.seller, sale.payment, sale.id.uuidString, sale.staffReportReference ?? ""]
      fields += (sale.items ?? []).flatMap { [$0.productName, $0.performerName ?? ""] }
      fields += (sale.paymentReceipts ?? []).flatMap { [$0.reference ?? "", $0.transactionID ?? "", $0.payerName ?? ""] }
      return fields.joined(separator: " ").localizedCaseInsensitiveContains(search)
    }.sorted { $0.date > $1.date }
  }

  static func customerChoices(_ rows: [ShopSale]) -> [BusinessFilterChoice] {
    choices(rows.sorted { $0.date > $1.date }.map {
      BusinessFilterChoice(id: customerKey($0), name: $0.customer)
    })
  }
  static func itemChoices(_ book: BusinessBook) -> [BusinessFilterChoice] {
    choices(book.sales.sorted { $0.date > $1.date }.flatMap { sale in
      (sale.items ?? []).map { item in
        BusinessFilterChoice(id: itemKey(item),
          name: book.products.first(where: { $0.id == item.productID })?.name ?? item.productName)
      }
    })
  }
  static func staffChoices(_ rows: [ShopSale]) -> [BusinessFilterChoice] {
    choices(rows.sorted { $0.date > $1.date }.flatMap { sale in
      ([sale.seller] + (sale.items ?? []).compactMap(\.performerName))
        .filter { !$0.clean.isEmpty }
        .map { BusinessFilterChoice(id: staffKey($0), name: $0) }
    })
  }
  private static func choices(_ values: [BusinessFilterChoice]) -> [BusinessFilterChoice] {
    var keys = Set<String>()
    return values.filter { keys.insert($0.id).inserted }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
}

struct BusinessRanking: Identifiable, Equatable {
  let id: String
  let name: String
  let amount: Int
}

struct BusinessMonthPoint: Identifiable, Equatable {
  let id: Date
  let sales: Int
  let collected: Int
  let toDate: Bool
}

enum BusinessInsightsData {
  private static func ranked(_ values: [BusinessRanking]) -> [BusinessRanking] {
    var totals = [String: BusinessRanking]()
    for value in values {
      let old = totals[value.id]
      totals[value.id] = BusinessRanking(id: value.id, name: old?.name ?? value.name,
        amount: BusinessSalesFilters.sum([old?.amount ?? 0, value.amount]))
    }
    return totals.values.sorted {
      if $0.amount == $1.amount { return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
      return $0.amount > $1.amount
    }
  }

  static func items(_ rows: [ShopSale], book: BusinessBook) -> [BusinessRanking] {
    ranked(rows.filter { !$0.isCancelled }.flatMap { sale in
      (sale.items ?? []).compactMap { item -> BusinessRanking? in
        guard let price = item.unitPrice,
          let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price) else { return nil }
        return BusinessRanking(id: BusinessSalesFilters.itemKey(item),
          name: book.products.first(where: { $0.id == item.productID })?.name ?? item.productName,
          amount: amount)
      }
    })
  }

  static func recordedBy(_ rows: [ShopSale]) -> [BusinessRanking] {
    ranked(rows.filter { !$0.isCancelled }.map { sale in
      let name = sale.seller.clean.isEmpty ? "Not recorded" : sale.seller
      return BusinessRanking(id: BusinessSalesFilters.staffKey(sale.seller), name: name, amount: sale.total)
    })
  }

  static func servedBy(_ rows: [ShopSale]) -> [BusinessRanking] {
    ranked(rows.filter { !$0.isCancelled }.flatMap { sale in
      (sale.items ?? []).compactMap { item -> BusinessRanking? in
        guard item.isService == true, let price = item.unitPrice,
          let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price) else { return nil }
        let performer = item.performerName?.clean
        let name = performer.flatMap { $0.isEmpty ? nil : $0 } ?? sale.seller
        return BusinessRanking(id: BusinessSalesFilters.staffKey(name),
          name: name.clean.isEmpty ? "Not recorded" : name, amount: amount)
      }
    })
  }

  static func months(book: BusinessBook, period: Filters, now: Date = Date(),
                     calendar: Calendar = .current) -> [BusinessMonthPoint] {
    let selectedEnd: Date
    if period.period == "All time" { selectedEnd = now }
    else if period.period == "Custom" { selectedEnd = min(period.end, now) }
    else { selectedEnd = min(period.window(now).end.addingTimeInterval(-1), now) }
    guard let reference = calendar.dateInterval(of: .month, for: selectedEnd)?.start else { return [] }
    return (0...5).reversed().compactMap { offset in
      guard let start = calendar.date(byAdding: .month, value: -offset, to: reference),
        let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
      let lastDay = min(now, end.addingTimeInterval(-1))
      var range = Filters(period: "Custom")
      range.start = start
      range.end = lastDay
      return BusinessMonthPoint(id: start,
        sales: book.salesTotal(in: range, now: now),
        collected: book.collected(in: range, now: now),
        toDate: end > now)
    }
  }
}
