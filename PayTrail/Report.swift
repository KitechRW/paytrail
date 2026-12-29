import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ReportButton: View {
  @EnvironmentObject var store: Store
  let filters: Filters
  @AppStorage("maskNumbers") private var maskNumbers = true
  @State private var report = LocalFile(Data())
  @State private var exporting = false
  var body: some View {
    Button {
      Task {
        guard await authorize("Export an unencrypted PDF report") else {
          store.error = "Device authentication required."
          return
        }
        report = LocalFile(Statement.generate(store.book, filters, maskNumbers: maskNumbers))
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

// A one-page overview, not an exhaustive statement. Totals always include all
// matching records; only the category and recent-record display is bounded.
enum Statement {
  static func generate(_ book: Ledger, _ filters: Filters, maskNumbers: Bool = true) -> Data {
    let rows = filters.select(book.trackedEntries)
    let ink = UIColor(red: 0.04, green: 0.24, blue: 0.21, alpha: 1)
    let accent = UIColor(red: 0.10, green: 0.44, blue: 0.35, alpha: 1)
    let gray = UIColor(white: 0.28, alpha: 1)
    let pale = UIColor(red: 0.95, green: 0.97, blue: 0.96, alpha: 1)
    let rule = UIColor(white: 0.89, alpha: 1)
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
    let date = Date().formatted(date: .abbreviated, time: .omitted)
    return renderer.pdfData { ctx in
      func line(
        _ value: String, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ size: CGFloat,
        _ bold: Bool, _ color: UIColor, align: NSTextAlignment = .left
      ) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = align
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        let clean = value.components(separatedBy: .newlines).joined(separator: " ")
        (clean as NSString).draw(
          in: CGRect(x: x, y: top, width: width, height: ceil(font.lineHeight) + 1),
          withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
      }
      func fill(_ color: UIColor, _ rect: CGRect) {
        ctx.cgContext.setFillColor(color.cgColor)
        ctx.cgContext.fill(rect)
      }
      func separator(_ y: CGFloat) {
        fill(rule, CGRect(x: 32, y: y, width: 531, height: 0.6))
      }
      func card(_ x: CGFloat, _ y: CGFloat, _ label: String, _ amount: Int) {
        pale.setFill()
        UIBezierPath(roundedRect: CGRect(x: x, y: y, width: 260, height: 43), cornerRadius: 6).fill()
        line(label, x + 10, y + 5, 240, 10, true, gray)
        line(money(amount), x + 10, y + 18, 240, 15, true, ink)
      }
      func masked(_ value: String) -> String {
        privateLabel(value, masked: maskNumbers)
      }

      // Fixed A4 bounds. No data-dependent page breaks, even for very large ledgers.
      ctx.beginPage()
      fill(ink, CGRect(x: 0, y: 0, width: 595, height: 70))
      line("PayTrail", 32, 17, 240, 23, true, .white)
      line("PERSONAL / SUMMARY", 300, 20, 263, 12, true, .white, align: .right)
      line(date, 300, 37, 263, 10, false, .white, align: .right)

      let range =
        filters.period == "Custom"
        ? filters.start.formatted(date: .numeric, time: .omitted) + " – "
          + filters.end.formatted(date: .numeric, time: .omitted) : filters.period
      let scope = [
        filters.account, filters.direction, paymentLabel(filters.method), filters.status,
        book.name(filters.category), book.name(filters.child),
        filters.tag.isEmpty ? "" : "#" + masked(filters.tag),
        filters.query.isEmpty ? "" : "Search: " + masked(filters.query),
      ].filter { !$0.isEmpty }
      line("Personal financial summary", 32, 81, 531, 19, true, ink)
      line(range + "  ·  \(rows.count) matching records", 32, 106, 531, 11, true, gray)
      line(scope.isEmpty ? "All records in this period" : "Filters: " + scope.joined(separator: " · "),
        32, 122, 531, 10, false, gray)

      let pending = rows.filter { $0.status == "Pending" && $0.direction == "Expense" }
        .map(\.cost).reduce(0, +)
      let insights = PersonalCashflowTotals(rows: rows)
      let total = insights.grossSpending
      card(32, 143, "INCOME", insights.income)
      card(303, 143, "GROSS SPENDING", total)
      card(32, 192, "NET SPENDING", insights.netSpending)
      card(303, 192, "PENDING EXPENSES", pending)
      line("Includes " + money(rows.map(\.expenseFees).reduce(0, +))
        + " in fees. Returned " + money(insights.returned), 32, 242, 531, 10, false, gray)

      // Top categories, plus an exact remainder total if there are too many.
      let totals = Dictionary(grouping: rows.filter { $0.spending > 0 }, by: { $0.category })
        .mapValues { $0.map(\.spending).reduce(0, +) }
        .sorted { lhs, rhs in
          if lhs.value != rhs.value { return lhs.value > rhs.value }
          return (lhs.key?.uuidString ?? "") < (rhs.key?.uuidString ?? "")
        }
      line("Gross spending by category", 32, 267, 531, 15, true, ink)
      var y: CGFloat = 290
      func categoryLine(_ label: String, _ amount: Int, highlighted: Bool = false) {
        line(label, 32, y, 208, 11, true, ink)
        let fraction = total == 0 ? 0 : Double(amount) / Double(total)
        fill(pale, CGRect(x: 242, y: y + 5, width: 66, height: 4))
        fill(accent, CGRect(x: 242, y: y + 5, width: 66 * CGFloat(max(0, min(1, fraction))), height: 4))
        line(fraction.formatted(.percent.precision(.fractionLength(1))), 315, y, 60, 10, false, gray, align: .right)
        line(money(amount), 383, y, 180, 11, highlighted, ink, align: .right)
        y += 18
      }
      if total == 0 {
        line("No successful spending", 32, y, 531, 11, false, gray)
        y += 18
      } else {
        let shown = totals.count > 5 ? 4 : totals.count
        for (id, amount) in totals.prefix(shown) {
          let name = book.name(id)
          categoryLine(name.isEmpty ? "Uncategorized" : name, amount)
        }
        if totals.count > shown {
          let remaining = totals.dropFirst(shown)
          categoryLine("Additional \(remaining.count) categories", remaining.map { $0.value }.reduce(0, +), highlighted: true)
        }
      }

      y += 12
      line("Recent matching transactions", 32, y, 370, 15, true, ink)
      y += 21
      // Allocate only fully fitting rows (3 compact lines, plus a rule).
      // Keep an explicit count even when a large date range is selected.
      let limit = max(0, Int((753 - y - 18) / 42))
      let visibleCount = min(rows.count, limit)
      let omitted = rows.count - visibleCount
      line("Showing \(visibleCount) of \(rows.count)  ·  \(omitted) omitted", 32, y, 531, 10, false, gray)
      y += 18
      if rows.isEmpty {
        line("No transactions match the selected filters.", 32, y, 531, 11, false, gray)
      }
      for entry in rows.prefix(visibleCount) {
        let payee = entry.payee.isEmpty ? "Unnamed recipient" : masked(entry.payee)
        let amount = entry.convertedDisplay ?? money(entry.direction == "Expense" ? entry.cost : entry.amount)
        line(payee, 32, y, 310, 11, true, ink)
        line(amount, 350, y, 213, 11, true, ink, align: .right)
        line([
          entry.date.formatted(date: .numeric, time: entry.balance?.dayOnly == true ? .omitted : .shortened),
          entry.paymentTitle, entry.direction, entry.status,
        ].joined(separator: "  ·  "), 32, y + 14, 531, 10, false, gray)
        line([
          entry.fee.map { "Fee " + money($0) } ?? "",
          book.name(entry.category), book.name(entry.child), masked(entry.purpose),
          (entry.tags ?? []).map { "#" + masked($0) }.joined(separator: " "),
        ].filter { !$0.isEmpty }.joined(separator: "  /  "), 32, y + 28, 531, 10, false, gray)
        separator(y + 40)
        y += 42
      }

      separator(772)
      line("One-page summary • Totals cover all matching records; complete records are in PayTrail.", 32, 782, 531, 10, true, ink)
      line("User-entered records; no provider verification. Some labels are shortened to fit.", 32, 798, 531, 10, false, gray)
      line("1 / 1", 480, 816, 83, 10, false, gray, align: .right)
    }
  }
}
