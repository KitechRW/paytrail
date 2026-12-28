import SwiftUI
import UIKit
import UniformTypeIdentifiers

// A payment in this ledger is evidence of the amount recorded locally, not
// verification by a bank, payment provider, or a tax authority.
struct BusinessRecordedPayment: Identifiable, Equatable {
  let id: String
  let date: Date
  let amount: Int
  let method: String
  let reference: String?
  let transactionID: String?
  let isInitial: Bool
}

enum BusinessReceiptStatus: Equatable {
  case paid, partial, unpaid, cancelled

  init(_ sale: ShopSale) {
    if sale.isCancelled { self = .cancelled }
    else if sale.paid <= 0 { self = .unpaid }
    else if sale.paid < sale.total { self = .partial }
    else { self = .paid }
  }
  var label: String {
    switch self {
    case .paid: return "Paid"
    case .partial: return "Partially paid"
    case .unpaid: return "No payment recorded"
    case .cancelled: return "Cancelled"
    }
  }
}

// Project payments from the actual recorded amounts. Historical cash entries
// did not always have a linked receipt; show the residual initial amount once.
// Reject inconsistent legacy records rather than print a misleading receipt.
enum BusinessReceiptData {
  static func payments(for sale: ShopSale) -> [BusinessRecordedPayment]? {
    guard sale.total >= 0, sale.paid >= 0, sale.paid <= sale.total,
      sale.date.timeIntervalSince1970.isFinite else { return nil }
    let receipts = sale.paymentReceipts ?? []
    if sale.isCancelled { return sale.paid == 0 && receipts.isEmpty ? [] : nil }
    var remaining = sale.paid
    var seen = Set<UUID>()
    var payments = [BusinessRecordedPayment]()
    for receipt in receipts.sorted(by: {
      $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date
    }) {
      guard receipt.amount > 0, receipt.amount <= remaining,
        receipt.date.timeIntervalSince1970.isFinite, seen.insert(receipt.id).inserted else { return nil }
      remaining -= receipt.amount
      payments.append(BusinessRecordedPayment(id: receipt.id.uuidString, date: receipt.date,
        amount: receipt.amount, method: receipt.method?.clean.isEmpty == false ?
          receipt.method! : "Method not recorded",
        reference: receipt.reference, transactionID: receipt.transactionID, isInitial: false))
    }
    if remaining > 0 {
      let method = sale.payment == "Credit" || sale.payment.clean.isEmpty ?
        "Method not recorded" : sale.payment
      payments.insert(BusinessRecordedPayment(id: "initial", date: sale.date,
        amount: remaining, method: method, reference: nil, transactionID: nil, isInitial: true), at: 0)
    }
    return payments
  }

  static func documentTitle(for sale: ShopSale, payment: BusinessRecordedPayment?) -> String {
    if payment != nil { return "Payment receipt" }
    switch BusinessReceiptStatus(sale) {
    case .paid: return "Sale receipt"
    case .partial: return "Partial payment receipt"
    case .unpaid: return "Unpaid sale record"
    case .cancelled: return "Cancelled sale record"
    }
  }
}

struct BusinessReceiptDocument {
  let shopName: String
  let sale: ShopSale
  let payments: [BusinessRecordedPayment]
  let selectedPayment: BusinessRecordedPayment?
  let generatedAt: Date
  var status: BusinessReceiptStatus { BusinessReceiptStatus(sale) }
  var title: String { BusinessReceiptData.documentTitle(for: sale, payment: selectedPayment) }
  var filename: String {
    let saleKey = String(sale.id.uuidString.prefix(8))
    let paymentKey = selectedPayment.map { "-payment-" + String($0.id.prefix(8)) } ?? ""
    return "PayTrail-sale-\(saleKey)\(paymentKey).pdf"
  }

  init?(shopName: String, sale: ShopSale, paymentID: String? = nil, generatedAt: Date = Date()) {
    guard let payments = BusinessReceiptData.payments(for: sale) else { return nil }
    if let paymentID {
      guard let found = payments.first(where: { $0.id == paymentID }) else { return nil }
      selectedPayment = found
    } else { selectedPayment = nil }
    self.shopName = shopName.clean.isEmpty ? "Business" : shopName
    self.sale = sale
    self.payments = payments
    self.generatedAt = generatedAt
  }
}

// Produce a clean, paginated PDF using only the stored sale and selected
// payment. The original transfer total may span several sales; never present
// it as the amount paid for this one.
enum BusinessReceiptPDF {
  static func generate(_ document: BusinessReceiptDocument) -> Data {
    let ink = UIColor(red: 0.04, green: 0.24, blue: 0.21, alpha: 1)
    let gray = UIColor(white: 0.32, alpha: 1)
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
    return renderer.pdfData { ctx in
      var page = 0
      var y: CGFloat = 0
      let width: CGFloat = 523
      func fixed(_ text: String, x: CGFloat, top: CGFloat, width: CGFloat,
        size: CGFloat, color: UIColor, bold: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        (text as NSString).draw(in: CGRect(x: x, y: top, width: width,
          height: ceil(font.lineHeight) + 2),
          withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
      }
      func begin() {
        ctx.beginPage()
        page += 1
        ctx.cgContext.setFillColor(ink.cgColor)
        ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 595, height: 90))
        fixed("PayTrail  /  Business", x: 36, top: 21, width: 523, size: 12, color: .white, bold: true)
        fixed(document.title, x: 36, top: 42, width: 523, size: 24, color: .white, bold: true)
        fixed("PayTrail-generated record. Not a tax invoice or provider confirmation.",
          x: 36, top: 799, width: 440, size: 10, color: gray)
        fixed("Page \(page)", x: 500, top: 799, width: 70, size: 10, color: ink, bold: true)
        y = 112
      }
      func space(_ height: CGFloat) { if y + height > 770 { begin() } }
      func paragraph(_ text: String, size: CGFloat = 12, bold: Bool = false,
        color: UIColor = .black, trailing: CGFloat = 7) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color,
          .paragraphStyle: style]
        // Bound each block so extraordinarily long legacy names/references
        // can continue across pages without clipping any content.
        var remainder = text[...]
        repeat {
          let block = String(remainder.prefix(240))
          remainder = remainder.dropFirst(min(240, remainder.count))
          let value = block as NSString
          let height = max(ceil(font.lineHeight), ceil(value.boundingRect(
            with: CGSize(width: width, height: 10000),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs,
            context: nil).height)) + 2
          space(height + trailing)
          value.draw(with: CGRect(x: 36, y: y, width: width, height: height),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
          y += height + trailing
        } while !remainder.isEmpty
      }
      func heading(_ title: String) {
        space(55)
        y += 11
        paragraph(title, size: 15, bold: true, color: ink, trailing: 12)
      }
      func rule() {
        space(12)
        ctx.cgContext.setFillColor(UIColor(white: 0.86, alpha: 1).cgColor)
        ctx.cgContext.fill(CGRect(x: 36, y: y, width: width, height: 0.6))
        y += 11
      }
      func paymentLine(_ payment: BusinessRecordedPayment) {
        space(68)
        paragraph(money(payment.amount) + "  ·  " + payment.method, size: 13, bold: true, color: ink)
        paragraph(payment.date.formatted(date: .abbreviated, time: .shortened) +
          (payment.isInitial ? "  ·  Initial recorded payment" : ""), size: 11, color: gray)
        if let reference = payment.reference, !reference.clean.isEmpty {
          paragraph("Reference: " + reference, size: 11)
        }
        if let transaction = payment.transactionID, !transaction.clean.isEmpty {
          paragraph("Transaction ID: " + transaction, size: 11)
        }
        if !payment.isInitial { paragraph("Receipt ID: " + payment.id, size: 10, color: gray) }
        rule()
      }

      begin()
      paragraph(document.shopName, size: 20, bold: true, color: ink, trailing: 8)
      paragraph("Customer: " + document.sale.customer)
      paragraph("Sale ID: " + document.sale.id.uuidString, size: 10, color: gray)
      paragraph("Sale date: " + document.sale.date.formatted(date: .abbreviated, time: .shortened))
      if !document.sale.seller.clean.isEmpty {
        paragraph("Recorded by: " + document.sale.seller, size: 11, color: gray)
      }
      paragraph("Generated: " + document.generatedAt.formatted(date: .abbreviated, time: .shortened),
        size: 10, color: gray)
      heading(document.status.label)
      if let payment = document.selectedPayment {
        paragraph("Amount recorded for this payment", size: 11, color: gray)
        paragraph(money(payment.amount), size: 25, bold: true, color: ink, trailing: 12)
        paragraph("Only the amount applied to this sale is shown.", size: 11, color: gray)
        paymentLine(payment)
      } else if document.status == .cancelled {
        paragraph("Original sale value: " + money(document.sale.total), size: 15, bold: true, color: ink)
        paragraph("No payment recorded. The cancelled sale has no outstanding balance.", size: 12, bold: true)
        if let cancellation = document.sale.cancellation {
          paragraph("Cancelled: " + cancellation.date.formatted(date: .abbreviated, time: .shortened))
        }
      } else {
        paragraph("Recorded amount paid", size: 11, color: gray)
        paragraph(money(document.sale.paid), size: 25, bold: true, color: ink, trailing: 12)
        if document.status == .unpaid {
          paragraph("This sale record is not proof of payment.", size: 12, bold: true)
        }
      }

      if document.status != .cancelled {
        heading("Sale balance at generation")
        paragraph("Sale total: " + money(document.sale.total), bold: true)
        paragraph("Total recorded paid: " + money(document.sale.paid), bold: true)
        paragraph("Outstanding: " + money(document.sale.balanceDue), bold: true)
        paragraph("Payment arrangement: " + document.sale.payment, size: 11, color: gray)
      }
      heading("Items sold")
      if (document.sale.items ?? []).isEmpty {
        paragraph("Item details were not recorded.", color: gray)
      }
      for item in document.sale.items ?? [] {
        space(60)
        paragraph(item.productName, size: 13, bold: true, color: ink)
        if item.isService == true {
          let label = item.quantity == 1 ? "Service" : item.quantity.formatted() + " sessions"
          paragraph(label + (item.performerName.map { " · Served by " + $0 } ?? ""),
            size: 11, color: gray)
        } else {
          paragraph("Quantity: " + item.quantity.formatted(), size: 11, color: gray)
        }
        if let price = item.unitPrice,
          let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price) {
          paragraph("Unit price: " + money(price) + "  ·  Amount: " + money(amount),
            size: 12, bold: true)
        } else {
          paragraph("Historical item price not recorded.", size: 11, color: gray)
        }
        rule()
      }
      if document.selectedPayment == nil && !document.payments.isEmpty {
        heading("Recorded payments")
        for payment in document.payments { paymentLine(payment) }
      }
      paragraph("This is a local PayTrail business record. It is not a fiscal or tax invoice and does not confirm funds independently.", size: 10, color: gray)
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
          Text("The PDF contains full payment references. It is a local payment record, not a provider confirmation or tax invoice.")
        }
      }
      .navigationTitle("Payment").navigationBarTitleDisplayMode(.inline)
    } else {
      ContentUnavailableView("Payment not found", systemImage: "doc.text")
    }
  }
}
