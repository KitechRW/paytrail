import XCTest
import PDFKit
@testable import PayTrail

final class BusinessStatementPDFTests: XCTestCase {
  @MainActor func testLargeBusinessReportIsExactlyOnePageAndDisclosesOmittedRows() throws {
    let date = Date()
    let sales = (0..<60).map { index in
      ShopSale(date: date.addingTimeInterval(-Double(index) * 60),
        customer: "Customer-\(index)", seller: "Seller-\(index)", payment: "Cash",
        total: 3000, paid: 3000, items: [
          ShopSaleItem(productName: "Item-\(index)", unitPrice: 3000,
            isService: false, purchaseUnitCost: index == 0 ? nil : 1000)
        ])
    }
    let expenses = (0..<55).map { index in
      ShopExpense(details: ShopExpenseDetails(date: date.addingTimeInterval(-Double(index) * 60),
        amount: 200, category: index.isMultiple(of: 2) ? .inventory : .rent,
        payee: "Supplier-\(index)", payment: .cash, recordedBy: "Owner",
        note: String(repeating: "Long expense note ", count: 30)))
    }
    let book = BusinessBook(shopName: String(repeating: "Large shop ", count: 30),
      sales: sales, expenses: expenses)
    let data = BusinessStatement.generate(book, timeline: Filters(period: "All time"),
      filters: BusinessSalesFilters())
    let pdf = try XCTUnwrap(PDFDocument(data: data))
    XCTAssertEqual(pdf.pageCount, 1)
    let page = try XCTUnwrap(pdf.page(at: 0))
    XCTAssertEqual(page.bounds(for: .mediaBox).size.width, 595, accuracy: 1)
    XCTAssertEqual(page.bounds(for: .mediaBox).size.height, 842, accuracy: 1)
    let content = try XCTUnwrap(page.string)
    XCTAssertTrue(content.contains("Period profit & loss"))
    XCTAssertTrue(content.contains("Incomplete"))
    XCTAssertTrue(content.contains("Unknown purchase costs"))
    XCTAssertTrue(content.contains(money(180_000)))
    XCTAssertTrue(content.contains("Inventory purchases paid"))
    XCTAssertTrue(content.contains(money(11_000)))
    XCTAssertTrue(content.contains("Recent sales (60)"))
    XCTAssertTrue(content.contains("Recent expenses (55)"))
    XCTAssertTrue(content.contains("of 60"))
    XCTAssertTrue(content.contains("of 55"))
    XCTAssertTrue(content.contains("omitted"))
    XCTAssertTrue(content.contains("complete records are in PayTrail"))
    XCTAssertTrue(content.contains("Top-selling items"))
    XCTAssertTrue(content.contains("Recorded by"))
    XCTAssertTrue(content.contains("Customer-0"))
    XCTAssertTrue(content.contains("Supplier-0"))
    XCTAssertFalse(content.contains("Customer-59"))
    XCTAssertFalse(content.contains("Supplier-54"))
  }

  @MainActor func testExpenseOnlySelectionDoesNotIncludeSalesAndExcludesVoidsFromTotals() throws {
    let date = Date()
    let rent = ShopExpense(details: ShopExpenseDetails(date: date, amount: 1234,
      category: .rent, payee: "Rent supplier", payment: .cash, recordedBy: "Owner"))
    let inventory = ShopExpense(details: ShopExpenseDetails(date: date, amount: 4000,
      category: .inventory, payee: "Stock supplier", payment: .cash, recordedBy: "Owner"))
    var voided = rent
    voided.id = UUID()
    voided.details.amount = 900_000
    voided.voided = ShopExpenseVoid(date: date, actorID: UUID(), actorName: "Owner", reason: "Duplicate")
    let book = BusinessBook(shopName: "Report test", sales: [
      ShopSale(date: date, customer: "Not selected", total: 888_888, paid: 888_888)
    ], expenses: [rent, inventory, voided])
    let data = BusinessStatement.generate(book, timeline: Filters(period: "All time"),
      filters: BusinessSalesFilters(), expenseFilters: BusinessExpenseFilters(category: .rent),
      scope: .expenses, includePeriodSummary: false)
    let pdf = try XCTUnwrap(PDFDocument(data: data))
    XCTAssertEqual(pdf.pageCount, 1)
    let content = try XCTUnwrap(pdf.page(at: 0)?.string)
    XCTAssertTrue(content.contains("Selected expenses summary"))
    XCTAssertTrue(content.contains("Recent expenses (2)"))
    XCTAssertTrue(content.contains("Showing 2 of 2"))
    XCTAssertTrue(content.contains(money(1234)))
    XCTAssertTrue(content.contains("Voided"))
    XCTAssertFalse(content.contains("Stock supplier"))
    XCTAssertFalse(content.contains("Not selected"))
    XCTAssertFalse(content.contains("Period profit & loss"))
    XCTAssertFalse(content.contains("Recent sales"))
  }
}
