import PDFKit
import XCTest
@testable import PayTrail

final class PersonalTransactionRecordTests: XCTestCase {
  @MainActor private func document(_ entry: Entry, book: Ledger = Ledger(),
                                   mask: Bool = true) throws -> PDFDocument {
    let data = TransactionRecordPDF.generate(entry: entry, book: book, maskNumbers: mask)
    XCTAssertTrue(data.starts(with: Data("%PDF".utf8)))
    return try XCTUnwrap(PDFDocument(data: data))
  }

  @MainActor func testExpenseRecordUsesRecordedStatusAndMasksPrivateData() throws {
    var book = Ledger()
    var expense = Entry()
    expense.amount = 5000
    expense.fee = 100
    expense.direction = "Expense"
    expense.status = "Pending"
    expense.payee = "Test Shop"
    expense.reference = "0781234567"
    expense.paymentReference = "987654321"
    expense.purpose = "Household supplies"
    expense.notes = "PRIVATE NOTES MUST NOT BE SHARED"
    expense.receipt = Data([0x01, 0x02])
    expense.category = book.options().first(where: { $0.name == "Home" })?.id
    expense.balance = StatementBalance(source: .momo, amount: 7654321,
      date: expense.date, dayOnly: true)
    book.entries = [expense]
    let original = try JSONEncoder().encode(book)
    let pdf = try document(expense, book: book)
    let text = try XCTUnwrap(pdf.string)
    XCTAssertTrue(text.contains("Expense Record"))
    XCTAssertTrue(text.contains("proof of payment"))
    XCTAssertTrue(text.contains("Recorded status: Pending"))
    XCTAssertTrue(text.contains("5,100 RWF"))
    XCTAssertTrue(text.contains("5,000 RWF"))
    XCTAssertTrue(text.contains("100 RWF"))
    XCTAssertTrue(text.contains("Time"))
    XCTAssertTrue(text.contains("Not recorded"))
    XCTAssertTrue(text.contains("4567"))
    XCTAssertFalse(text.contains("0781234567"))
    XCTAssertFalse(text.contains("987654321"))
    XCTAssertFalse(text.contains("PRIVATE NOTES MUST NOT BE SHARED"))
    XCTAssertFalse(text.contains("7,654,321"))
    XCTAssertTrue(text.contains("image not included"))

    let unmasked = try XCTUnwrap(try document(expense, book: book, mask: false).string)
    XCTAssertTrue(unmasked.contains("0781234567"))
    // Rendering operates on values and must never change the book or record.
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let decoded = try JSONDecoder().decode(Ledger.self, from: original)
    XCTAssertEqual(try encoder.encode(decoded), try encoder.encode(book))
  }

  @MainActor func testOtherDirectionsAreTransactionRecordsAndLongPurposePaginates() throws {
    var entry = Entry()
    entry.amount = 1200
    entry.direction = "Transfer"
    entry.status = "Successful"
    entry.importedMessage = true
    entry.purpose = String(repeating: "Purpose ", count: 1000) + "ENDMARKER"
    let pdf = try document(entry)
    XCTAssertGreaterThan(pdf.pageCount, 1)
    let text = try XCTUnwrap(pdf.string)
    XCTAssertTrue(text.contains("Transaction Record"))
    XCTAssertTrue(text.contains("Recorded status: Successful"))
    XCTAssertTrue(text.contains("not independently verified"))
    XCTAssertTrue(text.contains("ENDMARKER"))
  }
}
