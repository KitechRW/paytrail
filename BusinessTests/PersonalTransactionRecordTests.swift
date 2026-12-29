import PDFKit
import XCTest
@testable import PayTrail

final class PersonalTransactionRecordTests: XCTestCase {
  @MainActor private func document(_ entry: Entry, book: Ledger = Ledger(),
                                   mask: Bool = true) throws -> PDFDocument {
    let data = TransactionRecordPDF.generate(entry: entry, book: book, maskNumbers: mask)
    XCTAssertTrue(data.starts(with: Data("%PDF".utf8)))
    let pdf = try XCTUnwrap(PDFDocument(data: data))
    XCTAssertEqual(pdf.pageCount, 1, "Every individual PayTrail record must fit one page")
    let page = try XCTUnwrap(pdf.page(at: 0))
    let media = page.bounds(for: .mediaBox)
    XCTAssertEqual(media.width, 595, accuracy: 0.5)
    XCTAssertEqual(media.height, 842, accuracy: 0.5)
    return pdf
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

  @MainActor func testFullExpenseRecordIncludesEveryFieldOnOnePage() throws {
    let book = Ledger()
    var entry = Entry()
    entry.amount = 25000
    entry.fee = 0
    entry.direction = "Expense"
    entry.status = "Successful"
    entry.method = "MoMo Pay"
    entry.payee = "Synthetic Shop"
    entry.reference = "0781112222"
    entry.paymentReference = "PAY-REFERENCE"
    entry.confirmationID = "TXN-REFERENCE"
    entry.externalID = "ET-REFERENCE"
    entry.destinationInstitution = "Destination bank"
    entry.importedMessage = true
    entry.balance = StatementBalance(source: .momo, amount: 123456,
      date: entry.date, dayOnly: true)
    entry.receipt = Data([1, 2])
    entry.category = book.options().first(where: { $0.name == "Digital" })?.id
    entry.child = book.options(entry.category).first(where: { $0.name == "Internet" })?.id
    entry.purpose = "Monthly connectivity"
    entry.tags = ["synthetic", "office"]
    let pdf = try document(entry, book: book, mask: false)
    let text = try XCTUnwrap(pdf.string)
    for expected in ["Expense Record", "25,000 RWF", "Recorded status: Successful", "Synthetic Shop",
                     "Recorded date", "Not recorded", "Payment method", "Account", "Principal",
                     "Charges", "Imported SMS", "Destination bank", "0781112222", "PAY-REFERENCE",
                     "TXN-REFERENCE", "ET-REFERENCE", "Receipt attachment", "image not included",
                     "Digital", "Internet", "Monthly connectivity", "#synthetic", "#office",
                     "proof of payment"] {
      XCTAssertTrue(text.contains(expected), "Missing field: \(expected)")
    }
    XCTAssertFalse(text.contains("Long text shortened"), "Normal records should not omit text")
  }

  @MainActor func testOtherDirectionsAreTransactionRecordsAndLongTextStaysOnOnePage() throws {
    var entry = Entry()
    entry.amount = 1200
    entry.direction = "Transfer"
    entry.status = "Successful"
    entry.importedMessage = true
    entry.payee = String(repeating: "Extremely Long Name ", count: 1000)
    entry.purpose = String(repeating: "Purpose ", count: 1000) + "ENDMARKER"
    entry.tags = Array(repeating: "long-tag", count: 100)
    let pdf = try document(entry)
    let text = try XCTUnwrap(pdf.string)
    XCTAssertTrue(text.contains("Transaction Record"))
    XCTAssertTrue(text.contains("Recorded status: Successful"))
    XCTAssertTrue(text.contains("not independently verified"))
    XCTAssertTrue(text.contains("Long text shortened to fit one page"))
    XCTAssertTrue(text.contains("Purpose"))
    XCTAssertTrue(text.contains("Tags"))
    XCTAssertFalse(text.contains("ENDMARKER"))
    XCTAssertTrue(entry.purpose.hasSuffix("ENDMARKER"), "Export must not mutate the stored record")
  }
}
