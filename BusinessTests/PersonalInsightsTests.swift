import XCTest
@testable import PayTrail

final class PersonalInsightsTests: XCTestCase {
  private func entry(_ amount: Int, _ direction: String, _ status: String = "Successful",
    fee: Int = 0, date: Date = Date()) -> Entry {
    var value = Entry()
    value.amount = amount
    value.direction = direction
    value.status = status
    value.fee = fee
    value.date = date
    return value
  }

  func testIncomeExcludesTransfersRefundsAndPendingEntries() {
    let totals = PersonalCashflowTotals(rows: [
      entry(10_000, "Income"),
      entry(5_000, "Transfer in"),
      entry(3_000, "Transfer", fee: 100),
      entry(2_000, "Expense", fee: 50),
      entry(500, "Refund"),
      entry(250, "Reversal"),
      entry(60_000, "Income", "Pending"),
      entry(900, "Expense", "Failed", fee: 20),
    ])
    XCTAssertEqual(totals.income, 10_000)
    XCTAssertEqual(totals.grossSpending, 2_150)
    XCTAssertEqual(totals.returned, 750)
    XCTAssertEqual(totals.netSpending, 1_400)
  }

  func testMonthlyComparisonIncludesEmptyMonthsAndExcludesFutureDates() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
    func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
      try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }
    let now = try date(2026, 1, 15)
    let rows = [
      entry(400, "Expense", date: try date(2025, 7, 31)),
      entry(600, "Expense", date: try date(2025, 8, 2)),
      entry(3_000, "Income", date: try date(2025, 12, 31)),
      entry(800, "Expense", date: try date(2026, 1, 15)),
      entry(900, "Expense", date: try date(2026, 1, 16)),
    ]
    let result = PersonalInsightsData.monthlyComparison(rows, through: now,
      now: now, calendar: calendar)
    XCTAssertEqual(result.count, 6)
    XCTAssertEqual(result.map { calendar.component(.month, from: $0.id) }, [8, 9, 10, 11, 12, 1])
    XCTAssertEqual(result.map { $0.totals.grossSpending }, [600, 0, 0, 0, 0, 800])
    XCTAssertEqual(result.map { $0.totals.income }, [0, 0, 0, 0, 3_000, 0])
    XCTAssertEqual(result.filter(\.isCurrentMonth).count, 1)
    XCTAssertTrue(result.last?.isCurrentMonth == true)
    let old = PersonalInsightsData.monthlyComparison(rows, through: try date(2025, 12, 5),
      now: now, calendar: calendar)
    XCTAssertEqual(old.map { calendar.component(.month, from: $0.id) }, [7, 8, 9, 10, 11, 12])
    XCTAssertEqual(old.last?.totals.income, 3_000) // Full selected calendar month.
    XCTAssertFalse(old.contains(where: \.isCurrentMonth))
  }
}
