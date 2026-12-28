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


struct PersonalTrendPoint: Identifiable, Equatable {
  let id: Date
  let totals: PersonalCashflowTotals
}

struct PersonalTrend: Equatable {
  let points: [PersonalTrendPoint]
  let bucket: Calendar.Component
  var title: String {
    switch bucket {
    case .hour: return "Hourly comparison"
    case .day: return "Daily comparison"
    case .month: return "Monthly comparison"
    default: return "Yearly comparison"
    }
  }
}

extension PersonalInsightsData {
  // Use the exact filtered rows, not the entire six months around the filter.
  // Match Business's adaptive granularity without mixing the workspaces.
  static func trend(rows: [Entry], filters: Filters, now: Date = Date(),
                    calendar: Calendar = .current) -> PersonalTrend {
    let interval: DateInterval
    if filters.period == "All time" {
      guard let first = rows.map(\.date).min(), let last = rows.map(\.date).max() else {
        return PersonalTrend(points: [], bucket: .day)
      }
      let start = calendar.startOfDay(for: first)
      let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
      interval = DateInterval(start: start, end: max(start, end))
    } else if filters.period == "Custom" {
      let start = calendar.startOfDay(for: filters.start)
      let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: filters.end)) ?? start
      interval = DateInterval(start: start, end: max(start, end))
    } else {
      interval = filters.window(now)
    }
    let days = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0
    let unit: Calendar.Component = days <= 1 ? .hour : days <= 62 ? .day : days <= 1461 ? .month : .year
    var end = interval.end
    if interval.contains(now) {
      let latest = max(now, rows.map(\.date).max() ?? now)
      if let next = calendar.dateInterval(of: unit, for: latest)?.end {
        end = min(interval.end, next)
      }
    }
    var totals = [Date: PersonalCashflowTotals]()
    for row in rows {
      guard let bucket = calendar.dateInterval(of: unit, for: row.date)?.start else { continue }
      totals[bucket, default: PersonalCashflowTotals()].add(row)
    }
    var cursor = calendar.dateInterval(of: unit, for: interval.start)?.start ?? interval.start
    var points = [PersonalTrendPoint]()
    while cursor < end && points.count < 120 {
      points.append(PersonalTrendPoint(id: cursor, totals: totals[cursor] ?? PersonalCashflowTotals()))
      guard let next = calendar.date(byAdding: unit, value: 1, to: cursor), next > cursor else { break }
      cursor = next
    }
    if cursor < end {
      points = totals.keys.sorted().map { PersonalTrendPoint(id: $0, totals: totals[$0] ?? PersonalCashflowTotals()) }
    }
    return PersonalTrend(points: points, bucket: unit)
  }
}
