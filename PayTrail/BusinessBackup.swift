import Foundation

// The outer encrypted format is authenticated separately from Personal and the
// inner document also identifies its workspace and schema. No plaintext imports.
struct BusinessBackupDocument: Codable {
  let workspace: String
  let version: Int
  let createdAt: Date
  let book: BusinessBook

  init(book: BusinessBook, createdAt: Date = Date()) {
    workspace = "Business"; version = 1; self.createdAt = createdAt; self.book = book
  }
  var isValid: Bool {
    workspace == "Business" && version == 1 && createdAt.timeIntervalSince1970.isFinite && book.validBackup
  }
}

enum BusinessBackupError: LocalizedError {
  case notBusiness, invalidRecords, tooLarge, weakPassword
  var errorDescription: String? {
    switch self {
    case .notBusiness: return "Choose an encrypted PayTrail Business backup, not a Personal backup."
    case .invalidRecords: return "The Business backup contains unsupported or invalid records. Your data has not changed."
    case .tooLarge: return "This backup exceeds the supported 128 MB limit."
    case .weakPassword: return "Use a password of at least 12 characters."
    }
  }
}

enum BusinessBackup {
  static let maxFileSize = 128 * 1024 * 1024

  static func seal(_ book: BusinessBook, password: String) throws -> Data {
    guard password.count >= 12 else { throw BusinessBackupError.weakPassword }
    let document = BusinessBackupDocument(book: book)
    guard document.isValid else { throw BusinessBackupError.invalidRecords }
    let encoded = try ProtectedBackup.sealBusiness(JSONEncoder().encode(document), password: password)
    guard encoded.count <= maxFileSize else { throw BusinessBackupError.tooLarge }
    return encoded
  }

  static func inspect(_ data: Data) throws -> ProtectedBackup {
    guard data.count <= maxFileSize else { throw BusinessBackupError.tooLarge }
    guard let protected = try? JSONDecoder().decode(ProtectedBackup.self, from: data),
          protected.isBusiness else { throw BusinessBackupError.notBusiness }
    return protected
  }

  static func open(_ protected: ProtectedBackup, password: String) throws -> BusinessBackupDocument {
    guard protected.isBusiness else { throw BusinessBackupError.notBusiness }
    let raw = try protected.openBusiness(password)
    let document = try JSONDecoder().decode(BusinessBackupDocument.self, from: raw)
    guard document.isValid else { throw BusinessBackupError.invalidRecords }
    return document
  }
}

extension BusinessBook {
  // Preserve historically unlinked customer, item and staff IDs. These are
  // intentionally allowed; only reject unsafe amounts, duplicate row IDs,
  // malformed dates or other values which could break the financial ledger.
  var validBackup: Bool {
    func validDate(_ date: Date) -> Bool {
      let value = date.timeIntervalSince1970
      return value.isFinite && abs(value) < 253_402_300_800
    }
    let people = customers ?? []
    let members = team ?? []
    let unassigned = unassignedPayments ?? []
    guard validExpenseRecords, Set(products.map(\.id)).count == products.count,
          Set(sales.map(\.id)).count == sales.count,
          Set(people.map(\.id)).count == people.count,
          Set(members.map(\.id)).count == members.count,
          Set(unassigned.map(\.id)).count == unassigned.count else { return false }
    for product in products {
      guard !product.name.clean.isEmpty, product.quantity.isFinite, product.quantity >= 0,
            product.lowStock.isFinite, product.lowStock >= 0, product.cost >= 0, product.price >= 0,
            product.durationMinutes.map({ (1...1440).contains($0) }) ?? true,
            product.archivedAt.map(validDate) ?? true else { return false }
      let history = product.activity ?? []
      guard Set(history.map(\.id)).count == history.count,
            history.allSatisfy({ validDate($0.date) && $0.before.isFinite && $0.before >= 0 &&
              $0.after.isFinite && $0.after >= 0 }) else { return false }
    }
    var totalSales = 0
    var reportReferences = Set<String>()
    for sale in sales {
      guard validDate(sale.date), sale.total >= 0, sale.paid >= 0, sale.paid <= sale.total,
            sale.total <= Int.max - totalSales else { return false }
      totalSales += sale.total
      if let reference = sale.staffReportReference {
        guard BusinessBook.validStaffReportReference(reference),
              reportReferences.insert(reference.clean.uppercased()).inserted else { return false }
      }
      if let cancellation = sale.cancellation {
        guard sale.paid == 0, (sale.paymentReceipts ?? []).isEmpty,
              validDate(cancellation.date), !cancellation.actorName.clean.isEmpty,
              !cancellation.reason.clean.isEmpty else { return false }
      }
      let edits = sale.edits ?? []
      guard Set(edits.map(\.id)).count == edits.count,
            edits.allSatisfy({ validDate($0.date) && !$0.actorName.clean.isEmpty &&
              !$0.detail.clean.isEmpty }) else { return false }
      let items = sale.items ?? []
      guard Set(items.map(\.id)).count == items.count else { return false }
      var lineTotal = 0
      for item in items {
        guard item.quantity.isFinite, item.quantity > 0 else { return false }
        if let purchaseCost = item.purchaseUnitCost {
          guard item.isService == false, purchaseCost > 0,
                BusinessSaleMath.amount(quantity: item.quantity, price: purchaseCost) != nil else { return false }
        }
        if let price = item.unitPrice {
          guard let subtotal = BusinessSaleMath.amount(quantity: item.quantity, price: price),
                subtotal <= Int.max - lineTotal else { return false }
          lineTotal += subtotal
        }
      }
      // Older sales may have no item prices or only a recorded total.
      let receipts = sale.paymentReceipts ?? []
      guard Set(receipts.map(\.id)).count == receipts.count else { return false }
      var recordedPayments = 0
      for receipt in receipts {
        guard validDate(receipt.date), receipt.amount > 0,
              receipt.amount <= sale.paid - recordedPayments,
              receipt.sourceAmount.map({ $0 >= receipt.amount }) ?? true else { return false }
        recordedPayments += receipt.amount
      }
    }
    return unassigned.allSatisfy {
      validDate($0.date) && $0.amount > 0 && $0.status == "Successful" &&
      $0.direction == "Income" && $0.institution == .momo &&
      ($0.fee ?? 0) >= 0 && ($0.fee ?? 0) <= Int.max - $0.amount &&
      ($0.receipt?.count ?? 0) <= 2_000_000
    }
  }
}
