import SwiftUI
import UIKit
import UniformTypeIdentifiers

// The customer copy is deliberately a compact, single A4 sheet. Large
// sales have a clearly labelled item/payment summary rather than clipped
// rows or a second page; totals always represent the entire stored sale.
enum BusinessReceiptPDF {
  static func generate(_ document: BusinessReceiptDocument) -> Data {
    let ink = UIColor(red: 0.04, green: 0.24, blue: 0.21, alpha: 1)
    let gray = UIColor(white: 0.30, alpha: 1)
    let muted = UIColor(white: 0.88, alpha: 1)
    let tint = UIColor(red: 0.94, green: 0.97, blue: 0.96, alpha: 1)
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
    return renderer.pdfData { ctx in
      let left: CGFloat = 32
      let width: CGFloat = 531
      let bottom: CGFloat = 768
      var y: CGFloat = 0
      var shortened = false

      // Measure single-line fields and use a visible ellipsis if necessary.
      // No field can expand the layout. Preserve full monetary amounts by
      // allowing a small font-size reduction only in their dedicated cells.
      func line(_ text: String, x: CGFloat = 32, top: CGFloat, width: CGFloat = 531,
                size: CGFloat = 11, minimumSize: CGFloat? = nil,
                color: UIColor = .black, bold: Bool = false, right: Bool = false) {
        let raw = String(text.prefix(400))
        let value = raw.components(separatedBy: .newlines).joined(separator: " ")
          .replacingOccurrences(of: "\t", with: " ")
        var fontSize = size
        let weight: UIFont.Weight = bold ? .semibold : .regular
        var font = UIFont.systemFont(ofSize: fontSize, weight: weight)
        func fits(_ string: String) -> Bool {
          (string as NSString).size(withAttributes: [.font: font]).width <= width - 1
        }
        if let minimumSize {
          while !fits(value) && fontSize > minimumSize {
            fontSize = max(minimumSize, fontSize - 0.5)
            font = UIFont.systemFont(ofSize: fontSize, weight: weight)
          }
        }
        var display = value
        if raw.count != text.count || !fits(value) {
          shortened = true
          let letters = Array(value)
          var low = 0
          var high = letters.count
          while low < high {
            let mid = (low + high + 1) / 2
            if fits(String(letters.prefix(mid)) + "…") { low = mid }
            else { high = mid - 1 }
          }
          display = String(letters.prefix(low)) + "…"
        }
        let style = NSMutableParagraphStyle()
        style.alignment = right ? .right : .left
        style.lineBreakMode = .byTruncatingTail
        (display as NSString).draw(
          in: CGRect(x: x, y: top, width: width, height: ceil(font.lineHeight) + 3),
          withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
      }
      func rule(_ top: CGFloat) {
        ctx.cgContext.setFillColor(muted.cgColor)
        ctx.cgContext.fill(CGRect(x: left, y: top, width: width, height: 0.6))
      }
      func section(_ title: String) {
        line(title, top: y, size: 13, color: ink, bold: true)
        y += 20
      }
      func itemRows(_ items: [ShopSaleItem], height: CGFloat) {
        section("Items sold (\(items.count) lines)")
        if items.isEmpty {
          line("Item details were not recorded.", top: y, color: gray)
          y += 18
          return
        }
        let budget = max(0, height - 20)
        let rowHeight: CGFloat = 28
        let allFit = CGFloat(items.count) * rowHeight <= budget
        let shown = min(items.count, max(0, Int((budget - (allFit ? 0 : 18)) / rowHeight)))
        for item in items.prefix(shown) {
          line(item.productName, top: y + 1, width: 340, size: 11, color: ink, bold: true)
          if let price = item.unitPrice,
            let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price) {
            line(money(amount), x: 380, top: y + 1, width: 183, size: 11,
              minimumSize: 9, color: ink, bold: true, right: true)
          } else {
            line("Price not recorded", x: 380, top: y + 1, width: 183, size: 10, color: gray, right: true)
          }
          var detail = item.isService == true
            ? (item.quantity == 1 ? "Service" : item.quantity.formatted() + " sessions")
            : "Quantity: " + item.quantity.formatted()
          if let performer = item.performerName, item.isService == true { detail += " · Served by " + performer }
          if let price = item.unitPrice {
            line("Unit price: " + money(price), x: 380, top: y + 13, width: 183,
              size: 10, minimumSize: 9, color: gray, right: true)
          }
          line(detail, top: y + 13, width: 340, size: 10, color: gray)
          rule(y + 26)
          y += rowHeight
        }
        if shown < items.count {
          let hidden = items.dropFirst(shown)
          var knownSubtotal: Int? = 0
          for item in hidden {
            guard let price = item.unitPrice,
              let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price),
              let subtotal = knownSubtotal else { knownSubtotal = nil; break }
            let (sum, overflow) = subtotal.addingReportingOverflow(amount)
            if overflow { knownSubtotal = nil; break }
            knownSubtotal = sum
          }
          let note = knownSubtotal.map { " · " + money($0) + " omitted subtotal." }
            ?? " · Some historical prices are unavailable."
          line("\(hidden.count) more item lines not shown" + note,
            top: y + 2, size: 10, color: gray, bold: true)
          y += 18
        }
      }
      // Every displayed payment retains its date, applied amount and payment
      // references. Selected payment details take precedence over item rows.
      let paymentRowHeight: CGFloat = 66
      func paymentRow(_ payment: BusinessRecordedPayment) {
        line(payment.method + (payment.isInitial ? " · Initial payment" : ""),
          top: y, width: 340, size: 11, color: ink, bold: true)
        line(money(payment.amount), x: 380, top: y, width: 183, size: 11,
          minimumSize: 9, color: ink, bold: true, right: true)
        line(payment.date.formatted(date: .abbreviated, time: .shortened), top: y + 13, size: 10, color: gray)
        if let reference = payment.reference, !reference.clean.isEmpty {
          line("Reference: " + reference, top: y + 25, size: 10, color: gray)
        }
        if let transaction = payment.transactionID, !transaction.clean.isEmpty {
          line("Transaction ID: " + transaction, top: y + 37, size: 10, color: gray)
        }
        if !payment.isInitial {
          line("Receipt ID: " + payment.id, top: y + 49, size: 10, color: gray)
        }
        rule(y + 64)
        y += paymentRowHeight
      }
      func paymentRows(_ payments: [BusinessRecordedPayment], height: CGFloat) {
        section("Recorded payments (\(payments.count))")
        let budget = max(0, height - 20)
        let allFit = CGFloat(payments.count) * paymentRowHeight <= budget
        let shown = min(payments.count, max(0, Int((budget - (allFit ? 0 : 18)) / paymentRowHeight)))
        for payment in payments.prefix(shown) { paymentRow(payment) }
        if shown < payments.count {
          // The data projection validated that all amounts sum to sale.paid.
          let hidden = payments.dropFirst(shown)
          line("\(hidden.count) more payments not shown · " + money(hidden.reduce(0) { $0 + $1.amount }) + " recorded.",
            top: y + 2, size: 10, color: gray, bold: true)
          y += 18
        }
      }

      // Single page by construction: fixed header/footer and a bounded body.
      ctx.beginPage()
      ctx.cgContext.setFillColor(ink.cgColor)
      ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 595, height: 77))
      line("PayTrail  /  Business", top: 15, size: 11, color: .white, bold: true)
      line(document.title, top: 34, size: 23, color: .white, bold: true)
      line(document.shopName, top: 90, size: 18, color: ink, bold: true)
      line("Customer: " + document.sale.customer, top: 116, size: 12, bold: true)
      line("Sale date: " + document.sale.date.formatted(date: .abbreviated, time: .shortened),
        top: 134, size: 11, color: gray)
      line("Sale ID: " + document.sale.id.uuidString, top: 150, size: 10, color: gray)
      if !document.sale.seller.clean.isEmpty {
        line("Recorded by: " + document.sale.seller, top: 165, size: 10, color: gray)
      }

      ctx.cgContext.setFillColor(tint.cgColor)
      ctx.cgContext.fill(CGRect(x: left, y: 184, width: width, height: 86))
      let cancelled = document.status == .cancelled
      let label = document.selectedPayment != nil ? "Amount recorded for this payment"
        : cancelled ? "Original sale value" : "Recorded amount paid"
      let amount = document.selectedPayment?.amount ?? (cancelled ? document.sale.total : document.sale.paid)
      line(label, x: 44, top: 193, width: 507, size: 11, color: gray, bold: true)
      line(money(amount), x: 44, top: 208, width: 507, size: 25, minimumSize: 16, color: ink, bold: true)
      line(document.status.label, x: 44, top: 247, width: 507, size: 11, color: ink, bold: true)

      y = 282
      if cancelled {
        section("Cancellation")
        line("No payment recorded. The cancelled sale has no outstanding balance.", top: y, size: 11)
        y += 16
        if let cancellation = document.sale.cancellation {
          line("Cancelled: " + cancellation.date.formatted(date: .abbreviated, time: .shortened),
            top: y, size: 10, color: gray)
          y += 16
        }
        y += 8
      } else {
        section("Sale balance at generation")
        let cellWidth: CGFloat = 171
        let columns = [("Sale total", document.sale.total), ("Recorded paid", document.sale.paid),
                       ("Outstanding", document.sale.balanceDue)]
        for (index, column) in columns.enumerated() {
          let x = left + CGFloat(index) * 180
          line(column.0, x: x, top: y, width: cellWidth, size: 10, color: gray)
          line(money(column.1), x: x, top: y + 13, width: cellWidth, size: 13,
            minimumSize: 9, color: ink, bold: true)
        }
        y += 34
        line("Payment arrangement: " + document.sale.payment, top: y, size: 10, color: gray)
        y += 16
        if document.selectedPayment != nil {
          line("Only the amount applied to this sale is shown.", top: y, size: 10, color: gray)
          y += 16
        } else if document.status == .unpaid {
          line("This sale record is not proof of payment.", top: y, size: 10, color: gray, bold: true)
          y += 16
        }
      }

      let items = document.sale.items ?? []
      if let payment = document.selectedPayment {
        section("Selected payment")
        paymentRow(payment)
        y += 8
        itemRows(items, height: bottom - y)
      } else if !document.payments.isEmpty {
        // Reserve space for at least two payment lines (when present) and
        // their overflow marker, before allocating the remaining item rows.
        let minimumPayments = min(2, document.payments.count)
        let reserved = 20 + CGFloat(minimumPayments) * paymentRowHeight
          + (document.payments.count > minimumPayments ? 18 : 0) + 8
        itemRows(items, height: bottom - y - reserved)
        y += 8
        paymentRows(document.payments, height: bottom - y)
      } else {
        itemRows(items, height: bottom - y)
      }

      rule(780)
      let scope = shortened ? "One-page summary · Long values shortened; complete details remain in PayTrail."
                            : "One-page summary · Complete details remain in PayTrail."
      line(scope, top: 788, size: 9.5, color: gray)
      line("PayTrail-generated local record. Not a fiscal or tax invoice or provider confirmation.",
        top: 802, size: 9.5, color: gray)
      line("Generated " + document.generatedAt.formatted(date: .abbreviated, time: .shortened),
        top: 816, width: 440, size: 9.5, color: gray)
      line("1 / 1", x: 500, top: 816, width: 63, size: 9.5, color: ink, bold: true, right: true)
    }
  }
}

private struct BusinessSharedPDF: Identifiable {
  let id = UUID()
  let url: URL
}

private struct BusinessPDFShareSheet: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [url], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// Offer both save-to-Files and native sharing. Every export is user-initiated
// and device-authenticated because the unencrypted PDF includes customer and
// transaction references. Copies intentionally omit customer phone numbers.
struct BusinessReceiptActions: View {
  @ObservedObject var store: BusinessStore
  let saleID: UUID
  var paymentID: String? = nil
  @State private var file = LocalFile(Data())
  @State private var filename = "PayTrail-record.pdf"
  @State private var exporting = false
  @State private var busy = false
  @State private var sharing: BusinessSharedPDF?
  @State private var shareDirectory: URL?

  private var document: BusinessReceiptDocument? {
    guard let sale = store.book.sales.first(where: { $0.id == saleID }) else { return nil }
    return BusinessReceiptDocument(shopName: store.book.shopName, sale: sale, paymentID: paymentID)
  }
  var body: some View {
    Menu {
      Button { prepare(share: true) } label: { Label("Share PDF", systemImage: "square.and.arrow.up") }
      Button { prepare(share: false) } label: { Label("Save PDF", systemImage: "folder") }
    } label: {
      HStack {
        Label(document?.title ?? "Sale document", systemImage: "doc.text")
          .font(.subheadline.weight(.semibold))
        Spacer()
        if busy { ProgressView() }
        else { Image(systemName: "ellipsis.circle").font(.body) }
      }.foregroundStyle(document == nil ? Color.secondary : brandAccent)
        .frame(minHeight: 44)
    }.disabled(busy || document == nil)
      .accessibilityIdentifier(paymentID == nil ? "business.sale.document" : "business.payment.document")
      .fileExporter(isPresented: $exporting, document: file, contentType: .pdf,
        defaultFilename: filename) { result in
        file = LocalFile(Data())
        if case .failure(let error) = result { store.error = error.localizedDescription }
      }
      .sheet(item: $sharing, onDismiss: cleanupShare) { item in
        BusinessPDFShareSheet(url: item.url)
      }
  }
  private func prepare(share: Bool) {
    guard !busy else { return }
    busy = true
    Task { @MainActor in
      defer { busy = false }
      guard await authorize("Export an unencrypted Business PDF") else {
        store.error = "Device authentication required."
        return
      }
      guard let document else {
        store.error = "This sale or payment changed. No document was exported."
        return
      }
      let data = BusinessReceiptPDF.generate(document)
      filename = document.filename
      if share {
        cleanupShare()
        let directory = FileManager.default.temporaryDirectory
          .appendingPathComponent("PayTrail-" + UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(filename)
        shareDirectory = directory
        do {
          try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
          try data.write(to: url, options: [.atomic, .completeFileProtection])
          sharing = BusinessSharedPDF(url: url)
        } catch {
          cleanupShare()
          store.error = "Could not prepare the PDF for sharing."
        }
      } else {
        file = LocalFile(data)
        exporting = true
      }
    }
  }
  private func cleanupShare() {
    if let directory = shareDirectory { try? FileManager.default.removeItem(at: directory) }
    shareDirectory = nil
  }
}

struct BusinessPaymentDetail: View {
  @ObservedObject var store: BusinessStore
  let saleID: UUID
  let paymentID: String
  @AppStorage("maskNumbers") private var mask = true

  var body: some View {
    if let sale = store.book.sales.first(where: { $0.id == saleID }),
      let payment = BusinessReceiptData.payments(for: sale)?.first(where: { $0.id == paymentID }) {
      List {
        Section {
          VStack(alignment: .leading, spacing: 8) {
            Text("Recorded payment").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            Text(money(payment.amount)).font(.largeTitle.bold()).foregroundStyle(.white)
            Text(payment.date.formatted(date: .abbreviated, time: .shortened))
              .font(.caption).foregroundStyle(.white.opacity(0.85))
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        }.listRowBackground(pine)
        Section("Payment details") {
          LabeledContent("Method", value: payment.method)
          if payment.isInitial { LabeledContent("Type", value: "Initial payment") }
          if let reference = payment.reference { LabeledContent("Reference", value: privateLabel(reference, masked: mask)) }
          if let transaction = payment.transactionID { LabeledContent("Transaction ID", value: privateLabel(transaction, masked: mask)) }
        }
        Section("Sale balance") {
          LabeledContent("Customer", value: sale.customer)
          LabeledContent("Sale date", value: sale.date.formatted(date: .abbreviated, time: .shortened))
          LabeledContent("Sale total", value: money(sale.total))
          LabeledContent("Recorded paid", value: money(sale.paid))
          LabeledContent("Outstanding", value: money(sale.balanceDue))
        }
        Section {
          BusinessReceiptActions(store: store, saleID: saleID, paymentID: paymentID)
        } footer: {
          Text("The PDF includes payment references. Long values may be shortened to fit one page. It is a local record, not a provider confirmation or tax invoice.")
        }
      }
      .navigationTitle("Payment").navigationBarTitleDisplayMode(.inline)
    } else {
      ContentUnavailableView("Payment not found", systemImage: "doc.text")
    }
  }
}
