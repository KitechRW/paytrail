import Foundation

// Personal analytics only. Count posted income, rather than transfers/refunds,
// and use the ledger's existing gross spending and refund semantics.
struct PersonalCashflowTotals: Equatable {
  private(set) var income = 0
  private(set) var grossSpending = 0
  private(set) var returned = 0
  var netSpending: Int { grossSpending - returned }

  init(rows: [Entry] = []) {
    for row in rows { add(row) }
  }

  mutating func add(_ row: Entry) {
    if row.direction == "Income", row.status == "Successful" {
      income += row.amount
    }
    grossSpending += row.spending
    returned += row.moneyBack
  }
}

struct PersonalMonthPoint: Identifiable {
  let id: Date
  let totals: PersonalCashflowTotals
  let isCurrentMonth: Bool
}

enum PersonalInsightsData {
  // The comparison always covers full calendar months ending in the selected
  // period's last month (no future months). The current month is through today.
  static func comparisonEnd(for filters: Filters, now: Date = Date()) -> Date {
    if filters.period == "All time" { return now }
    if filters.period == "Custom" { return min(filters.end, now) }
    return min(filters.window(now).end.addingTimeInterval(-1), now)
  }

  static func monthlyComparison(_ rows: [Entry], through date: Date,
    now: Date = Date(), calendar: Calendar = .current) -> [PersonalMonthPoint] {
    guard let current = calendar.dateInterval(of: .month, for: now)?.start,
      let last = calendar.dateInterval(of: .month, for: min(date, now))?.start,
      let first = calendar.date(byAdding: .month, value: -5, to: last),
      let afterLast = calendar.date(byAdding: .month, value: 1, to: last),
      let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
    else { return [] }

    let upper = min(tomorrow, afterLast)
    var totals = [Date: PersonalCashflowTotals]()
    for row in rows where row.date >= first && row.date < upper {
      guard let month = calendar.dateInterval(of: .month, for: row.date)?.start else { continue }
      totals[month, default: PersonalCashflowTotals()].add(row)
    }
    return (0..<6).compactMap { index in
      guard let month = calendar.date(byAdding: .month, value: index, to: first) else { return nil }
      return PersonalMonthPoint(id: month, totals: totals[month] ?? PersonalCashflowTotals(),
        isCurrentMonth: month == current)
    }
  }
}
