import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ReportButton: View {
  @EnvironmentObject var store: Store
  let filters: Filters
  @State private var report = LocalFile(Data())
  @State private var exporting = false
  var body: some View {
    Button {
      Task {
        guard await authorize("Export an unencrypted PDF report") else {
          store.error = "Device authentication required."
          return
        }
        report = LocalFile(Statement.generate(store.book, filters))
        exporting = true
      }
    } label: {
      Label("Export PDF", systemImage: "doc.richtext")
    }
    .fileExporter(
      isPresented: $exporting, document: report, contentType: .pdf,
      defaultFilename: "PayTrail-report.pdf"
    ) { result in
      report = LocalFile(Data())
      if case .failure(let error) = result { store.error = error.localizedDescription }
    }
  }
}

enum Statement {
  static func generate(_ book: Ledger, _ filters: Filters) -> Data {
    let rows = filters.select(book.trackedEntries)
    let ink = UIColor(red: 0.04, green: 0.24, blue: 0.21, alpha: 1)
    let gray = UIColor(white: 0.28, alpha: 1)
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
    let date = Date().formatted(date: .abbreviated, time: .omitted)
    return renderer.pdfData { ctx in
      var page = 0
      var y: CGFloat = 0
      func line(
        _ value: String, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ size: CGFloat,
        _ bold: Bool, _ color: UIColor
      ) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        (value.components(separatedBy: .newlines).joined(separator: " ") as NSString).draw(
          in: CGRect(x: x, y: top, width: width, height: ceil(font.lineHeight) + 1),
          withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
      }
      func begin() {
        ctx.beginPage()
        page += 1
        ink.setFill()
        ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 595, height: 78))
        line("PayTrail", 36, 24, 250, 24, true, .white)
        line("Personal report   /   " + date, 340, 32, 230, 12, true, .white)
        line(
          "PayTrail-generated record • User entered • No provider verification", 36, 803, 455, 10,
          false, gray)
        line("Page \(page)", 500, 803, 75, 10, true, ink)
        y = 101
      }
      func space(_ height: CGFloat) { if y + height > 780 { begin() } }
      func heading(_ title: String) {
        space(96)
        line(title, 36, y, 515, 17, true, ink)
        y += 32
      }
      begin()
      let range =
        filters.period == "Custom"
        ? filters.start.formatted(date: .numeric, time: .omitted) + " – "
          + filters.end.formatted(date: .numeric, time: .omitted) : filters.period
      let scope = [
        range, filters.account, filters.direction, paymentLabel(filters.method), filters.status,
        book.name(filters.category),
        book.name(filters.child), filters.tag.isEmpty ? "" : "#" + filters.tag, filters.query,
      ].filter { !$0.isEmpty }
      line(scope.joined(separator: " · "), 36, y, 523, 12, true, gray)
      y += 35
      let pending = rows.filter { $0.status == "Pending" && $0.direction == "Expense" }.map(
        \.cost
      ).reduce(0, +)
      let insights = PersonalCashflowTotals(rows: rows)
      let total = insights.grossSpending
      for (leftLabel, leftValue, rightLabel, rightValue) in [
        ("INCOME", insights.income, "GROSS SPENDING", total),
        ("NET SPENDING", insights.netSpending, "PENDING EXPENSES", pending),
      ] {
        line(leftLabel, 36, y, 253, 10, true, gray)
        line(money(leftValue), 36, y + 17, 253, 17, true, ink)
        line(rightLabel, 305, y, 253, 10, true, gray)
        line(money(rightValue), 305, y + 17, 253, 17, true, ink)
        y += 49
      }
      line(
        "Includes " + money(rows.map(\.expenseFees).reduce(0, +))
          + " in fees. Returned " + money(rows.map(\.moneyBack).reduce(0, +)), 36, y, 520, 11, false, gray)
      y += 30
      heading("Gross spending by category")
      let totals = Dictionary(grouping: rows.filter { $0.spending > 0 }, by: { $0.category })
        .mapValues { $0.map(\.spending).reduce(0, +) }
      if total == 0 {
        line("No successful expenses", 36, y, 500, 12, false, gray)
        y += 24
      }
      for (id, value) in totals.sorted(by: { $0.value > $1.value }) {
        space(25)
        line(book.name(id), 36, y, 215, 12, true, ink)
        line(
          (Double(value) / Double(total)).formatted(.percent.precision(.fractionLength(1))), 260, y,
          65, 12, false, gray)
        line(money(value), 340, y, 219, 12, true, ink)
        y += 25
      }
      y += 15
      heading("Transactions (\(rows.count))")
      for entry in rows {
        space(70)
        line(entry.payee, 36, y, 275, 13, true, ink)
        line(
          entry.convertedDisplay ?? money(entry.direction == "Expense" ? entry.cost : entry.amount), 325, y, 235, 13, true,
          ink)
        line(
          [
            entry.date.formatted(
              date: .numeric, time: entry.balance?.dayOnly == true ? .omitted : .shortened),
            entry.paymentTitle, entry.direction,
            entry.status,
          ].joined(separator: "  ·  "), 36, y + 20, 523, 11, false, gray)
        line(
          [
            entry.fee.map { "Fee " + money($0) } ?? "", book.name(entry.category),
            book.name(entry.child), entry.purpose,
            (entry.tags ?? []).map { "#" + $0 }.joined(separator: " "),
          ].filter { !$0.isEmpty }
            .joined(separator: "  /  "), 36, y + 37, 523, 11, false, gray)
        y += 55
        ctx.cgContext.setFillColor(UIColor(white: 0.87, alpha: 1).cgColor)
        ctx.cgContext.fill(CGRect(x: 36, y: y, width: 523, height: 0.6))
        y += 15
      }
    }
  }
}
