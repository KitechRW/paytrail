import PDFKit
import XCTest
@testable import PayTrail

final class PersonalStatementTests: XCTestCase {
  @MainActor func testBusyFilteredSummaryFitsOnePageAndTotalsIncludeOmittedRows() throws {
    var book = Ledger()
    let categories = Array(book.options().prefix(8))
    XCTAssertEqual(categories.count, 8)
    let base = Date()
    for index in 0..<240 {
      var entry = Entry()
      entry.date = base.addingTimeInterval(Double(index))
      entry.amount = 1000
      entry.fee = 100
      entry.direction = "Expense"
      entry.status = "Successful"
      entry.category = categories[index % categories.count].id
      entry.tags = ["report"]
      entry.payee = "Test merchant " + String(index)
      entry.purpose = String(repeating: "Very long expense description ", count: 300)
      book.entries.append(entry)
    }
    var latest = book.entries.removeLast()
    latest.payee = "0781234567"
    book.entries.append(latest)
    var excluded = Entry()
    excluded.amount = 900_000
    excluded.direction = "Expense"
    excluded.status = "Successful"
    excluded.payee = "Excluded entry"
    book.entries.append(excluded)
    var filters = Filters()
    filters.period = "All time"
    filters.tag = "report"

    let pdf = try XCTUnwrap(PDFDocument(data: Statement.generate(book, filters)))
    XCTAssertEqual(pdf.pageCount, 1)
    let content = try XCTUnwrap(pdf.string)
    XCTAssertTrue(content.contains("240 matching records"))
    XCTAssertTrue(content.contains("264,000 RWF"))
    XCTAssertTrue(content.contains("24,000 RWF"))
    XCTAssertTrue(content.contains("Additional 4 categories"))
    XCTAssertTrue(content.contains("of 240"))
    XCTAssertTrue(content.contains("omitted"))
    XCTAssertTrue(content.contains("complete records are in PayTrail"))
    XCTAssertTrue(content.contains("4567"))
    XCTAssertFalse(content.contains("0781234567"))
    XCTAssertFalse(content.contains("Excluded entry"))
    XCTAssertEqual(book.entries.count, 241)
  }

  @MainActor func testEmptySummaryStillFitsExactlyOnePage() throws {
    var filters = Filters()
    filters.period = "All time"
    let pdf = try XCTUnwrap(PDFDocument(data: Statement.generate(Ledger(), filters)))
    XCTAssertEqual(pdf.pageCount, 1)
    let text = try XCTUnwrap(pdf.string)
    XCTAssertTrue(text.contains("No transactions match"))
    XCTAssertTrue(text.contains("Showing 0 of 0"))
  }
}
