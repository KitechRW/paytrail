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
      Text("Self-recorded summary, not official proof of payment. Includes transaction details, category and purpose, but omits notes, receipt images and account balances.")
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
      var page = 0
      var y: CGFloat = 0

      func attributes(_ size: CGFloat, bold: Bool, color: UIColor) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        return [.font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
          .foregroundColor: color, .paragraphStyle: style]
      }

      func height(_ value: String, width: CGFloat, size: CGFloat, bold: Bool, color: UIColor) -> CGFloat {
        let rect = (value as NSString).boundingRect(
          with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
          options: [.usesLineFragmentOrigin, .usesFontLeading],
          attributes: attributes(size, bold: bold, color: color), context: nil)
        return max(ceil(rect.height) + 2, 16)
      }

      @discardableResult func draw(_ value: String, x: CGFloat, top: CGFloat, width: CGFloat,
                                   size: CGFloat, bold: Bool = false, color: UIColor) -> CGFloat {
        let h = height(value, width: width, size: size, bold: bold, color: color)
        (value as NSString).draw(with: CGRect(x: x, y: top, width: width, height: h),
          options: [.usesLineFragmentOrigin, .usesFontLeading],
          attributes: attributes(size, bold: bold, color: color), context: nil)
        return h
      }

      func begin() {
        context.beginPage()
        page += 1
        UIColor.white.setFill()
        context.cgContext.fill(bounds)
        ink.setFill()
        context.cgContext.fill(CGRect(x: 0, y: 0, width: 595, height: 78))
        draw("PayTrail", x: 36, top: 24, width: 245, size: 24, bold: true, color: .white)
        draw("PERSONAL  /  SELF-RECORDED", x: 330, top: 32, width: 229, size: 11, bold: true, color: .white)
        draw(disclaimer, x: 36, top: 790, width: 515, size: 10, bold: true, color: gray)
        draw("Generated " + generated, x: 36, top: 809, width: 410, size: 9, color: gray)
        draw("Page " + String(page), x: 500, top: 809, width: 59, size: 9, color: gray)
        y = 101
        if page > 1 {
          y += draw(title(entry) + " · continued", x: 36, top: y, width: 523,
                    size: 17, bold: true, color: ink) + 16
        }
      }

      func space(_ required: CGFloat) {
        if y + required > 770 { begin() }
      }

      func heading(_ value: String) {
        space(76)
        y += 4
        y += draw(value, x: 36, top: y, width: 523, size: 15, bold: true, color: ink) + 14
      }

      // Chunk long custom text so it wraps without running past a page.
      // The full value is retained, including on continuation pages.
      func row(_ label: String, _ rawValue: String) {
        let value = rawValue.components(separatedBy: .newlines).joined(separator: " ").clean
        guard !value.isEmpty else { return }
        var remaining = value[...]
        var first = true
        while !remaining.isEmpty {
          let part = String(remaining.prefix(220))
          remaining = remaining.dropFirst(part.count)
          let caption = first ? label : label + " (continued)"
          let labelHeight = height(caption, width: 144, size: 11, bold: false, color: gray)
          let valueHeight = height(part, width: 361, size: 12, bold: true, color: ink)
          let rowHeight = max(labelHeight, valueHeight) + 17
          space(rowHeight)
          draw(caption, x: 36, top: y, width: 144, size: 11, color: gray)
          draw(part, x: 198, top: y, width: 361, size: 12, bold: true, color: ink)
          y += rowHeight - 7
          context.cgContext.setFillColor(rule.cgColor)
          context.cgContext.fill(CGRect(x: 36, y: y, width: 523, height: 0.6))
          y += 7
          first = false
        }
      }

      func masked(_ value: String) -> String { privateLabel(value, masked: maskNumbers) }

      begin()
      y += draw(title(entry), x: 36, top: y, width: 523, size: 26, bold: true, color: ink) + 7
      y += draw(disclaimer, x: 36, top: y, width: 523, size: 12, color: gray) + 20

      // The status is a ledger claim, never a payment confirmation.
      let amount = entry.convertedDisplay ?? money(entry.direction == "Expense" ? entry.cost : entry.amount)
      let amountLabel = entry.direction == "Expense" ? "RECORDED EXPENSE TOTAL" : "RECORDED TRANSACTION AMOUNT"
      let amountHeight = height(amount, width: 487, size: 24, bold: true, color: ink)
      let status = entry.direction + "  ·  Recorded status: " + entry.status
      let statusHeight = height(status, width: 487, size: 12, bold: true, color: gray)
      let cardHeight = 58 + amountHeight + statusHeight
      let card = UIBezierPath(roundedRect: CGRect(x: 36, y: y, width: 523, height: cardHeight), cornerRadius: 12)
      light.setFill()
      card.fill()
      draw(amountLabel, x: 54, top: y + 15, width: 487, size: 10, bold: true, color: gray)
      draw(amount, x: 54, top: y + 36, width: 487, size: 24, bold: true, color: ink)
      draw(status, x: 54, top: y + 40 + amountHeight, width: 487, size: 12, bold: true, color: gray)
      y += cardHeight + 21

      heading("Transaction details")
      row("Recorded date", entry.date.formatted(date: .abbreviated,
        time: entry.balance?.dayOnly == true ? .omitted : .shortened))
      if entry.balance?.dayOnly == true { row("Time", "Not recorded") }
      row(entry.incoming ? "Sender" : "Recipient", entry.payee.isEmpty ? "Not recorded" : masked(entry.payee))
      row("Payment method", entry.paymentTitle)
      row("Account", entry.accountLabel)
      row("Principal", entry.convertedDisplay ?? money(entry.amount))
      if let fee = entry.fee { row("Charges", money(fee)) }
      row("Source", entry.importedMessage == true ? "Imported SMS (not independently verified)" : "Manual record")
      if let destination = entry.destinationInstitution { row("Destination", destination) }
      row("Reference", masked(entry.reference))
      if let reference = entry.paymentReference { row("Payment reference", masked(reference)) }
      if let id = entry.confirmationID { row("Transaction ID", masked(id)) }
      if let id = entry.externalID { row("ET ID", masked(id)) }
      if entry.receipt != nil { row("Receipt attachment", "Stored in PayTrail; image not included") }

      heading("Classification")
      let category = book.name(entry.category)
      row("Category", category.isEmpty ? "Uncategorized" : category)
      row("Subcategory", book.name(entry.child))
      row("Purpose", entry.purpose)
      row("Tags", (entry.tags ?? []).map { "#" + $0 }.joined(separator: "  "))
    }
  }
}
