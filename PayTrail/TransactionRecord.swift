import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Individual records are self-recorded summaries, never provider-issued receipts.
// This file shares only the chosen transaction, not the ledger or account balance.
struct TransactionRecordActions: View {
  @EnvironmentObject private var store: Store
  @AppStorage("maskNumbers") private var maskNumbers = true
  let entryID: UUID
  @State private var busy = false
  @State private var exporting = false
  @State private var file = LocalFile(Data())
  @State private var name = "PayTrail-Transaction-Record.pdf"
  @State private var shareItem: TransactionRecordShareItem?
  @State private var shareDirectory: URL?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        prepare(share: false)
      } label: {
        HStack {
          Label("Save PDF", systemImage: "doc.richtext")
          Spacer()
        }.frame(minHeight: 44).contentShape(Rectangle())
      }.buttonStyle(.plain).foregroundStyle(brandAccent)
        .accessibilityIdentifier("personal.transaction.pdf.save")
      Divider()
      Button {
        prepare(share: true)
      } label: {
        HStack {
          Label("Share PDF", systemImage: "square.and.arrow.up")
          Spacer()
        }.frame(minHeight: 44).contentShape(Rectangle())
      }.buttonStyle(.plain).foregroundStyle(brandAccent)
        .accessibilityIdentifier("personal.transaction.pdf.share")
      if busy { ProgressView("Preparing record") }
      Text("Self-recorded summary, not official proof of payment. Includes transaction details, category and purpose, but omits notes, receipt images and account balances. Long text may be shortened to fit one page; the full record stays in PayTrail.")
        .font(.footnote).foregroundStyle(.secondary)
      Text(maskNumbers ? "Recipient and reference numbers use your masking preference." :
        "Number masking is off. The record may contain full identifiers.")
        .font(.caption).foregroundStyle(.secondary)
    }
    .disabled(busy || exporting || shareItem != nil)
    .fileExporter(isPresented: $exporting, document: file, contentType: .pdf, defaultFilename: name) { result in
      file = LocalFile(Data())
      if case .failure(let error) = result { store.error = error.localizedDescription }
    }
    .sheet(item: $shareItem, onDismiss: removeSharedFile) { item in
      TransactionRecordShareSheet(url: item.url)
    }
  }

  private func prepare(share: Bool) {
    guard !busy, !exporting, shareItem == nil else { return }
    busy = true
    Task { @MainActor in
      defer { busy = false }
      guard await authorize(share ? "Share a self-recorded transaction PDF" : "Export a self-recorded transaction PDF") else {
        store.error = "Device authentication required."
        return
      }
      guard let entry = store.book.entries.first(where: { $0.id == entryID }) else {
        store.error = "This transaction is no longer available."
        return
      }
      let data = TransactionRecordPDF.generate(entry: entry, book: store.book, maskNumbers: maskNumbers)
      let filename = TransactionRecordPDF.filename(entry)
      if share {
        removeSharedFile()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("paytrail-record-" + UUID().uuidString, isDirectory: true)
        do {
          try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
          shareDirectory = directory
          let url = directory.appendingPathComponent(filename)
          try data.write(to: url, options: [.atomic, .completeFileProtection])
          shareItem = TransactionRecordShareItem(url: url)
        } catch {
          removeSharedFile()
          store.error = "Could not prepare the record PDF."
        }
      } else {
        name = filename
        file = LocalFile(data)
        exporting = true
      }
    }
  }

  private func removeSharedFile() {
    if let shareDirectory { try? FileManager.default.removeItem(at: shareDirectory) }
    shareDirectory = nil
  }
}

private struct TransactionRecordShareItem: Identifiable {
  let id = UUID()
  let url: URL
}

private struct TransactionRecordShareSheet: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [url], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum TransactionRecordPDF {
  static func title(_ entry: Entry) -> String {
    entry.direction == "Expense" ? "Expense Record" : "Transaction Record"
  }

  static func filename(_ entry: Entry) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy-MM-dd"
    let kind = title(entry).replacingOccurrences(of: " ", with: "-")
    return "PayTrail-" + kind + "-" + formatter.string(from: entry.date) + ".pdf"
  }

  static func generate(entry: Entry, book: Ledger, maskNumbers: Bool,
                       generatedAt: Date = Date()) -> Data {
    let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ink = UIColor(red: 0.04, green: 0.24, blue: 0.21, alpha: 1)
    let gray = UIColor(white: 0.30, alpha: 1)
    let light = UIColor(red: 0.93, green: 0.97, blue: 0.95, alpha: 1)
    let rule = UIColor(white: 0.86, alpha: 1)
    let renderer = UIGraphicsPDFRenderer(bounds: bounds)
    let disclaimer = "Self-recorded in PayTrail. Not an official receipt, invoice or proof of payment."
    let generated = generatedAt.formatted(date: .abbreviated, time: .shortened)
    return renderer.pdfData { context in
      // The page is a bounded summary, not a paginated ledger. Begin exactly
      // once and give every variable-length field a measured two-line budget.
      context.beginPage()
      context.cgContext.setFillColor(UIColor.white.cgColor)
      context.cgContext.fill(bounds)
      let left: CGFloat = 36
      let width: CGFloat = 523
      let gap: CGFloat = 23
      let columnWidth = (width - gap) / 2
      let rowHeight: CGFloat = 44
      var shortened = false

      func attributes(_ size: CGFloat, bold: Bool, color: UIColor) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        return [.font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
          .foregroundColor: color, .paragraphStyle: style]
      }

      let textOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
      func draw(_ value: String, x: CGFloat, y: CGFloat, width: CGFloat,
                height: CGFloat, size: CGFloat, bold: Bool = false, color: UIColor) {
        (value as NSString).draw(with: CGRect(x: x, y: y, width: width, height: height),
          options: textOptions, attributes: attributes(size, bold: bold, color: color), context: nil)
      }

      func fitted(_ raw: String, width: CGFloat, height: CGFloat, size: CGFloat,
                  bold: Bool = false, color: UIColor) -> String {
        let value = raw.components(separatedBy: .newlines).joined(separator: " ").clean
        let attrs = attributes(size, bold: bold, color: color)
        func fits(_ candidate: String) -> Bool {
          let measured = (candidate as NSString).boundingRect(
            with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: textOptions, attributes: attrs, context: nil)
          return ceil(measured.height) <= height && ceil(measured.width) <= ceil(width)
        }
        // Limit the work done for pathological legacy strings before measuring.
        let prefix = Array(value.prefix(600))
        if prefix.count == value.count && fits(value) { return value }
        shortened = true
        var lower = 0
        var upper = prefix.count
        while lower < upper {
          let middle = (lower + upper + 1) / 2
          if fits(String(prefix.prefix(middle)) + "…") { lower = middle }
          else { upper = middle - 1 }
        }
        return String(prefix.prefix(lower)) + "…"
      }

      func line(_ y: CGFloat) {
        context.cgContext.setFillColor(rule.cgColor)
        context.cgContext.fill(CGRect(x: left, y: y, width: width, height: 0.6))
      }

      func section(_ title: String, y: CGFloat) {
        draw(title, x: left, y: y, width: width, height: 20, size: 15, bold: true, color: ink)
      }

      func field(_ item: (String, String), x: CGFloat, y: CGFloat, width: CGFloat) {
        draw(item.0, x: x, y: y, width: width, height: 13, size: 9.5, color: gray)
        let value = fitted(item.1, width: width, height: 28, size: 11, bold: true, color: ink)
        draw(value, x: x, y: y + 13, width: width, height: 28, size: 11, bold: true, color: ink)
      }

      // Two columns preserve the full set of transaction fields even when a
      // record includes every optional provider reference and a receipt image.
      func grid(_ rawFields: [(String, String)], y: inout CGFloat) {
        let fields = rawFields.filter { !$0.1.clean.isEmpty }
        for index in stride(from: 0, to: fields.count, by: 2) {
          field(fields[index], x: left, y: y, width: columnWidth)
          if index + 1 < fields.count {
            field(fields[index + 1], x: left + columnWidth + gap, y: y, width: columnWidth)
          }
          y += rowHeight
        }
      }

      func fullField(_ label: String, _ value: String, y: inout CGFloat) {
        guard !value.clean.isEmpty else { return }
        field((label, value), x: left, y: y, width: width)
        y += rowHeight
      }

      func masked(_ value: String) -> String { privateLabel(value, masked: maskNumbers) }

      context.cgContext.setFillColor(ink.cgColor)
      context.cgContext.fill(CGRect(x: 0, y: 0, width: 595, height: 64))
      draw("PayTrail", x: left, y: 18, width: 245, height: 32, size: 24, bold: true, color: .white)
      draw("PERSONAL  /  SELF-RECORDED", x: 330, y: 25, width: 229, height: 18,
           size: 10.5, bold: true, color: .white)
      draw(title(entry), x: left, y: 79, width: width, height: 33, size: 26, bold: true, color: ink)

      // Status is a ledger claim, never a provider payment confirmation.
      let amount = entry.convertedDisplay ?? money(entry.direction == "Expense" ? entry.cost : entry.amount)
      let amountLabel = entry.direction == "Expense" ? "RECORDED EXPENSE TOTAL" : "RECORDED TRANSACTION AMOUNT"
      let card = UIBezierPath(roundedRect: CGRect(x: left, y: 120, width: width, height: 88), cornerRadius: 12)
      light.setFill()
      card.fill()
      draw(amountLabel, x: left + 16, y: 131, width: width - 32, height: 14, size: 10, bold: true, color: gray)
      // Keep the complete financial amount whenever possible, reducing its
      // font within a readable range before any text-shortening fallback.
      let amountSize: CGFloat = ([24, 22, 20, 18, 16, 14, 12] as [CGFloat]).first { size in
        let extent = (amount as NSString).boundingRect(
          with: CGSize(width: width - 32, height: CGFloat.greatestFiniteMagnitude),
          options: textOptions, attributes: attributes(size, bold: true, color: ink), context: nil)
        return ceil(extent.height) <= 31 && ceil(extent.width) <= width - 32
      } ?? 12
      let compactAmount = fitted(amount, width: width - 32, height: 31, size: amountSize, bold: true, color: ink)
      draw(compactAmount, x: left + 16, y: 147, width: width - 32, height: 31, size: amountSize, bold: true, color: ink)
      let status = entry.direction + "  ·  Recorded status: " + entry.status
      let compactStatus = fitted(status, width: width - 32, height: 25, size: 11.5, bold: true, color: gray)
      draw(compactStatus, x: left + 16, y: 178, width: width - 32, height: 25, size: 11.5, bold: true, color: gray)

      var fields: [(String, String)] = []
      fields.append(("Recorded date", entry.date.formatted(date: .abbreviated,
        time: entry.balance?.dayOnly == true ? .omitted : .shortened)))
      if entry.balance?.dayOnly == true { fields.append(("Time", "Not recorded")) }
      fields.append((entry.incoming ? "Sender" : "Recipient", entry.payee.isEmpty ? "Not recorded" : masked(entry.payee)))
      fields.append(("Payment method", entry.paymentTitle))
      fields.append(("Account", entry.accountLabel))
      fields.append(("Principal", entry.convertedDisplay ?? money(entry.amount)))
      if let fee = entry.fee { fields.append(("Charges", money(fee))) }
      fields.append(("Source", entry.importedMessage == true ? "Imported SMS (not independently verified)" : "Manual record"))
      if let destination = entry.destinationInstitution { fields.append(("Destination", destination)) }
      fields.append(("Reference", masked(entry.reference)))
      if let reference = entry.paymentReference { fields.append(("Payment reference", masked(reference))) }
      if let id = entry.confirmationID { fields.append(("Transaction ID", masked(id))) }
      if let id = entry.externalID { fields.append(("ET ID", masked(id))) }
      if entry.receipt != nil { fields.append(("Receipt attachment", "Stored in PayTrail; image not included")) }

      section("Transaction details", y: 222)
      var y: CGFloat = 247
      grid(fields, y: &y) // At most seven rows; y <= 555.
      line(y)
      y += 12
      section("Classification", y: y)
      y += 25
      let category = book.name(entry.category)
      grid([("Category", category.isEmpty ? "Uncategorized" : category),
            ("Subcategory", book.name(entry.child))], y: &y)
      fullField("Purpose", entry.purpose, y: &y)
      fullField("Tags", (entry.tags ?? []).map { "#" + $0 }.joined(separator: "  "), y: &y)
      // At most three classification rows; even with every optional field,
      // the final row ends above 724, leaving room for the fixed footer.
      if shortened {
        draw("Long text shortened to fit one page. Full details remain in PayTrail.",
             x: left, y: 748, width: width, height: 20, size: 9, color: gray)
      }
      line(776)
      draw(disclaimer, x: left, y: 786, width: width, height: 19, size: 10, bold: true, color: gray)
      draw("Generated " + generated, x: left, y: 808, width: 410, height: 16, size: 9, color: gray)
      draw("Page 1 of 1", x: 485, y: 808, width: 74, height: 16, size: 9, color: gray)
    }
  }
}
