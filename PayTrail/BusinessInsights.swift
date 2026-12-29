import Charts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct BusinessSalesControls: View {
  let book: BusinessBook
  @Binding var period: Filters
  @Binding var filters: BusinessSalesFilters
  var showPeriod = true
  @AppStorage("maskNumbers") private var maskNumbers = true

  var body: some View {
    Section {
      if showPeriod { PeriodControls(f: $period, accessibilityID: "business.filters.period") }
      if !filters.query.isEmpty {
        Button("Clear search “\(filters.query)”") { filters.query = "" }
      }
      DisclosureGroup("Sales filters" + (filters.hasAdvancedFilters ? " • Active" : "")) {
        choice("Customer", selection: $filters.customer, options: BusinessSalesFilters.customerChoices(book.sales), mask: true)
        choice("Item", selection: $filters.item, options: BusinessSalesFilters.itemChoices(book))
        choice("Staff", selection: $filters.staff, options: BusinessSalesFilters.staffChoices(book.sales))
        Picker("Payment method", selection: $filters.method) {
          Text("All").tag("")
          ForEach(Array(Set(book.sales.map(\.payment))).sorted(), id: \.self) { Text($0) }
          if !filters.method.isEmpty && !book.sales.contains(where: { $0.payment == filters.method }) {
            Text(filters.method).tag(filters.method)
          }
        }
        Picker("Credit", selection: $filters.credit) {
          Text("All").tag("")
          Text("Any credit").tag("Any")
          Text("Outstanding").tag("Outstanding")
          Text("Settled").tag("Settled")
        }
        Picker("Sale status", selection: $filters.lifecycle) {
          Text("All").tag("")
          Text("Active").tag("Active")
          Text("Cancelled").tag("Cancelled")
        }
        Button("Reset sales filters") { if showPeriod { period = Filters() }; filters = BusinessSalesFilters() }
      }
      .accessibilityIdentifier("business.sales.filters")
    }
  }

  private func choice(_ title: String, selection: Binding<String>,
                      options: [BusinessFilterChoice], mask: Bool = false) -> some View {
    Picker(title, selection: selection) {
      Text("All").tag("")
      ForEach(options) { option in
        Text(privateLabel(option.name, masked: mask && maskNumbers)).tag(option.id)
      }
      if !selection.wrappedValue.isEmpty && !options.contains(where: { $0.id == selection.wrappedValue }) {
        Text("Previous selection").tag(selection.wrappedValue)
      }
    }
  }
}

struct BusinessInsightsPage: View {
  @ObservedObject var store: BusinessStore
  @Binding var period: Filters
  let openSales: (Filters, BusinessSalesFilters) -> Void

  var body: some View {
    let now = Date()
    let rows = store.book.sales(in: period, now: now)
    let trend = BusinessInsightsData.trend(book: store.book, period: period, now: now)
    let totals = store.book.profit(in: period, now: now)
    List {
      Section { PeriodControls(f: $period, accessibilityID: "business.insights.period") }
      Section {
        summary(totals: totals, now: now)
      } footer: {
        Text("Estimated profit = recorded sales − purchase costs of sold products − operating expenses. Inventory purchases are cash outflow, not an extra profit deduction. Costs come from catalog snapshots when sales are recorded; older or delayed sales with unknown costs make profit incomplete. Collections are actual payments received, including older repayments.")
      }
      Section {
        BusinessSalesTrend(trend: trend, timeline: period)
      }
      Section {
        BusinessProfitTrend(trend: trend, timeline: period, complete: totals.netProfit != nil)
      }
      if rows.isEmpty {
        ContentUnavailableView("No sales in this period", systemImage: "chart.bar.xaxis",
          description: Text("Choose another period or record a sale."))
      } else {
        rankingSection("Top-selling items", ranks: BusinessInsightsData.items(rows, book: store.book)) { rank in
          openSales(period, BusinessSalesFilters(lifecycle: "Active", item: rank.id))
        }
        rankingSection("Sales recorded by staff", ranks: BusinessInsightsData.recordedBy(rows)) { rank in
          openSales(period, BusinessSalesFilters(lifecycle: "Active", staff: rank.id))
        }
        let serviceRanks = BusinessInsightsData.servedBy(rows)
        if !serviceRanks.isEmpty {
          rankingSection("Service revenue by performer", ranks: serviceRanks) { rank in
            openSales(period, BusinessSalesFilters(lifecycle: "Active", staff: rank.id))
          }
        }
      }
      Section {
        BusinessPeriodBreakdown(trend: trend)
      } header: { Text(trend.title) } footer: {
        Text("Sales and product cost use sale dates; collections use payment dates and paid expenses use expense dates. Incomplete profit is not treated as zero.")
      }
    }
    .navigationTitle("Insights").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        BusinessReportButton(store: store, timeline: period, filters: BusinessSalesFilters(lifecycle: "Active"),
          expenseFilters: BusinessExpenseFilters(status: "Active"))
      }
    }
  }

  private func summary(totals: BusinessProfitSummary, now: Date) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Estimated net profit").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85))
      Text(totals.netProfit.map(money) ?? "Incomplete")
        .font(.largeTitle.bold()).minimumScaleFactor(0.5).monospacedDigit()
        .accessibilityIdentifier("business.insights.netProfit")
      if totals.netProfit == nil {
        Text(totals.missingCostSales > 0 ?
          "Purchase costs missing for \(totals.missingCostSales) sale(s)." : "Profit cannot be calculated reliably.")
          .font(.caption).foregroundStyle(.white.opacity(0.9))
      }
      Divider().overlay(.white.opacity(0.35))
      metric("Sales", amount: money(totals.revenue))
      metric("Known cost of sales", amount: totals.knownCostOfSales.map(money) ?? "Unavailable")
      metric("Operating expenses", amount: money(totals.operatingExpenses))
      Divider().overlay(.white.opacity(0.35))
      metric("Collected", amount: money(totals.collections))
      metric("Inventory cash purchases", amount: money(totals.inventoryPurchases))
      metric("Outstanding credit", amount: money(store.book.creditDue(in: period, now: now)))
    }.foregroundStyle(.white).padding(.vertical, 12).listRowBackground(pine)
  }

  private func metric(_ title: String, amount: String) -> some View {
    HStack {
      Text(title).font(.subheadline).foregroundStyle(.white.opacity(0.85))
      Spacer()
      Text(amount).font(.subheadline.bold()).monospacedDigit().minimumScaleFactor(0.65)
    }
  }

  private func rankingSection(_ title: String, ranks: [BusinessRanking],
                              open: @escaping (BusinessRanking) -> Void) -> some View {
    Section(title) {
      if ranks.isEmpty {
        Text("No item amounts recorded.").font(.subheadline).foregroundStyle(.secondary)
      }
      ForEach(Array(ranks.prefix(10))) { rank in
        Button { open(rank) } label: {
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text(rank.name).foregroundStyle(.primary)
              Spacer()
              Text(money(rank.amount)).bold().monospacedDigit()
              if !rank.id.isEmpty {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
              }
            }.font(.subheadline)
            ProgressView(value: Double(rank.amount) / Double(max(1, ranks.first?.amount ?? 1)))
              .tint(brandAccent)
          }.contentShape(Rectangle()).padding(.vertical, 3)
        }.buttonStyle(.plain).disabled(rank.id.isEmpty)
      }
    }
  }
}

private struct BusinessProfitTrend: View {
  let trend: BusinessTrend
  let timeline: Filters
  let complete: Bool
  @State private var selection: Date?
  @Environment(\.colorScheme) private var scheme
  private var salesColor: Color { scheme == .dark ? .mint : pine }
  private var costsColor: Color { scheme == .dark ? Color(red: 0.72, green: 0.76, blue: 0.76) : Color(red: 0.43, green: 0.48, blue: 0.48) }
  private var profitColor: Color { scheme == .dark ? Color(red: 0.47, green: 0.76, blue: 0.94) : Color(red: 0.20, green: 0.45, blue: 0.63) }

  var body: some View {
    let values = trend.points
    let chosen = selection.flatMap { date in
      values.min { abs($0.id.timeIntervalSince(date)) < abs($1.id.timeIntervalSince(date)) }
    }
    let point = chosen ?? values.last(where: \.hasActivity)
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("Profit & loss", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
        Spacer()
        Text(timeline.period).font(.caption).foregroundStyle(.secondary)
      }
      if let point {
        HStack(alignment: .top, spacing: 10) {
          legend("Sales", value: money(point.sales), color: salesColor)
          Spacer(minLength: 2)
          legend("Known costs", value: point.knownExpensesAndCost.map(money) ?? "Unavailable", color: costsColor)
          Spacer(minLength: 2)
          legend("Profit", value: complete ? point.netProfit.map(money) ?? "Incomplete" : "Incomplete", color: profitColor)
        }
        chart(values, chosen: chosen)
      } else {
        Text("Recorded sales, expenses and cost snapshots will appear here.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      Text(complete ? "Known costs combine cost of sales and operating expenses. Inventory cash purchases are separate." :
        "Profit is incomplete because some cost data is missing. The chart shows recorded revenue and known costs only.")
        .font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 8)
      .onChange(of: timeline) { _, _ in selection = nil }
  }

  private func legend(_ title: String, value: String, color: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 5) {
        Circle().fill(color).frame(width: 7, height: 7)
        Text(title).font(.caption2).foregroundStyle(.secondary)
      }
      Text(value).font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
    }.accessibilityElement(children: .combine)
  }

  private func chart(_ values: [BusinessTrendPoint], chosen: BusinessTrendPoint?) -> some View {
    Chart {
      RuleMark(y: .value("Break-even", 0))
        .foregroundStyle(Color.secondary.opacity(0.20))
      ForEach(values) { point in
        LineMark(x: .value("Date", point.id), y: .value("RWF", point.sales),
          series: .value("Series", "Sales"))
          .foregroundStyle(salesColor)
          .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [2, 4]))
        if let cost = point.knownExpensesAndCost {
          LineMark(x: .value("Date", point.id), y: .value("RWF", cost),
            series: .value("Series", "Known costs"))
            .foregroundStyle(costsColor)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [1, 5]))
        }
        if complete, let profit = point.netProfit {
          LineMark(x: .value("Date", point.id), y: .value("RWF", profit),
            series: .value("Series", "Profit"))
            .foregroundStyle(profitColor)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [3, 4]))
        }
        if point.hasActivity {
          PointMark(x: .value("Date", point.id), y: .value("Sales", point.sales))
            .foregroundStyle(salesColor).symbolSize(22)
          if let cost = point.knownExpensesAndCost {
            PointMark(x: .value("Date", point.id), y: .value("Costs", cost))
              .foregroundStyle(costsColor).symbol(.diamond).symbolSize(22)
          }
          if complete, let profit = point.netProfit {
            PointMark(x: .value("Date", point.id), y: .value("Profit", profit))
              .foregroundStyle(profitColor).symbolSize(24)
          }
        }
      }
      if let chosen {
        RuleMark(x: .value("Selected", chosen.id)).foregroundStyle(salesColor.opacity(0.35))
      }
    }
    .chartXSelection(value: $selection)
    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
    .frame(height: 180).accessibilityIdentifier("business.profit.chart")
  }
}

private struct BusinessPeriodBreakdown: View {
  let trend: BusinessTrend
  @State private var expanded = false
  private var rows: [BusinessTrendPoint] {
    Array(trend.points.filter(\.hasActivity).reversed())
  }

  private func label(_ date: Date) -> String {
    switch trend.bucket {
    case .hour: return date.formatted(.dateTime.hour().minute())
    case .month: return date.formatted(.dateTime.month(.abbreviated).year())
    case .year: return date.formatted(.dateTime.year())
    default: return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
  }

  var body: some View {
    if rows.isEmpty {
      Text("No recorded transactions in this period.").foregroundStyle(.secondary)
    } else {
      ForEach(expanded ? rows : Array(rows.prefix(10))) { point in
        HStack(alignment: .firstTextBaseline) {
          Text(label(point.id)).font(.subheadline.weight(.semibold))
          Spacer()
          VStack(alignment: .trailing, spacing: 3) {
            Text("Sales " + money(point.sales)).font(.subheadline.weight(.semibold))
            Text("Collected " + money(point.collected)).font(.caption).foregroundStyle(.secondary)
            Text("Operating " + money(point.operatingExpenses)).font(.caption).foregroundStyle(.secondary)
            Text("Known cost " + (point.knownCostOfSales.map(money) ?? "Unavailable")).font(.caption).foregroundStyle(.secondary)
            if point.inventoryPurchases > 0 {
              Text("Inventory paid " + money(point.inventoryPurchases)).font(.caption).foregroundStyle(.secondary)
            }
            Text("Profit " + (point.netProfit.map(money) ?? "Incomplete")).font(.caption.weight(.semibold))
          }.monospacedDigit()
        }.padding(.vertical, 3)
      }
      if rows.count > 10 {
        Button(expanded ? "Show less" : "View all intervals") { expanded.toggle() }.tint(brandAccent)
      }
    }
  }
}

struct BusinessReportButton: View {
  @ObservedObject var store: BusinessStore
  let timeline: Filters
  let filters: BusinessSalesFilters
  var expenseFilters = BusinessExpenseFilters()
  var scope: BusinessTransactionScope = .all
  var includePeriodSummary = true
  @State private var report = LocalFile(Data())
  @State private var exporting = false
  var body: some View {
    Button {
      Task {
        guard await authorize("Export an unencrypted Business PDF report") else {
          store.error = "Device authentication required."
          return
        }
        report = LocalFile(BusinessStatement.generate(store.book, timeline: timeline, filters: filters,
          expenseFilters: expenseFilters, scope: scope, includePeriodSummary: includePeriodSummary))
        exporting = true
      }
    } label: {
      Label("Export PDF", systemImage: "doc.richtext")
    }
    .accessibilityIdentifier("business.report.export")
    .fileExporter(isPresented: $exporting, document: report, contentType: .pdf,
      defaultFilename: "PayTrail-Business-report.pdf") { result in
      report = LocalFile(Data())
      if case .failure(let error) = result { store.error = error.localizedDescription }
    }
  }
}

enum BusinessStatement {
  static func generate(_ book: BusinessBook, timeline: Filters,
                       filters: BusinessSalesFilters, expenseFilters: BusinessExpenseFilters = BusinessExpenseFilters(),
                       scope: BusinessTransactionScope = .all, includePeriodSummary: Bool = true) -> Data {
    // Keep the same selections and accounting as the on-screen report. Row limits
    // apply only to presentation; totals always include every matching active record.
    let rows = scope.showsSales ? filters.select(book.saleHistory(in: timeline)) : []
    let expenses = scope.showsExpenses ? expenseFilters.select(book.expenseHistory(in: timeline)) : []
    let active = rows.filter { !$0.isCancelled }
    let activeExpenses = expenses.filter { !$0.isVoided }
    let totals = book.profit(in: timeline)
    let ink = UIColor(red: 0.04, green: 0.24, blue: 0.21, alpha: 1)
    let gray = UIColor(white: 0.28, alpha: 1)
    let pale = UIColor(red: 0.94, green: 0.97, blue: 0.96, alpha: 1)
    let rule = UIColor(white: 0.87, alpha: 1)
    let left: CGFloat = 32
    let width: CGFloat = 531
    let gap: CGFloat = 16
    let half = (width - gap) / 2
    let right = left + half + gap
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
    return renderer.pdfData { context in
      // One fixed A4 page. Bounded rows, fixed heights and a reserved footer
      // prevent even extreme record counts or names from causing another page.
      context.beginPage()
      var y: CGFloat = 85
      func line(_ value: String, x: CGFloat = 32, top: CGFloat, width: CGFloat = 531,
                size: CGFloat = 11, bold: Bool = false, color: UIColor = .black,
                align: NSTextAlignment = .left, fit: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byTruncatingTail
        var text = value.components(separatedBy: .newlines).joined(separator: " ") as NSString
        var font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        // Exact monetary amounts should not be ellipsized. Integer RWF values,
        // including large ledger totals, fit these reserved widths at this size.
        if fit {
          while text.size(withAttributes: [.font: font]).width > width && font.pointSize > 8.5 {
            font = UIFont.systemFont(ofSize: font.pointSize - 0.5, weight: bold ? .semibold : .regular)
          }
          // Currency is explicit in the page header; exceptionally large values
          // can omit the repeated unit rather than truncate a monetary amount.
          if text.size(withAttributes: [.font: font]).width > width {
            text = ((text as String).replacingOccurrences(of: " RWF", with: "")
              .replacingOccurrences(of: "RWF ", with: "")) as NSString
          }
        }
        text.draw(in: CGRect(x: x, y: top, width: width, height: ceil(font.lineHeight) + 1),
          withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
      }
      func fill(_ color: UIColor, _ rect: CGRect) {
        context.cgContext.setFillColor(color.cgColor)
        context.cgContext.fill(rect)
      }
      func divider(_ top: CGFloat, x: CGFloat = 32, width: CGFloat = 531) {
        fill(rule, CGRect(x: x, y: top, width: width, height: 0.6))
      }
      func metric(_ label: String, _ value: String, x: CGFloat, top: CGFloat,
                  width: CGFloat, emphasis: Bool = false) {
        line(label, x: x, top: top, width: width, size: 10, color: gray)
        line(value, x: x, top: top + 14, width: width,
          size: emphasis ? 15 : 13, bold: true, color: ink, fit: true)
      }
      func metricGrid(_ values: [(String, String)], x: CGFloat, top: CGFloat,
                      width: CGFloat, columns: Int, rowHeight: CGFloat = 34) {
        let spacing: CGFloat = 10
        let cell = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        for (index, value) in values.enumerated() {
          metric(value.0, value.1, x: x + CGFloat(index % columns) * (cell + spacing),
                 top: top + CGFloat(index / columns) * rowHeight,
                 width: cell, emphasis: value.0 == "Estimated net profit")
        }
      }
      func count(_ total: Int, shown: Int) -> String {
        "Showing \(shown) of \(total) · \(total - shown) omitted"
      }
      func heading(_ title: String, x: CGFloat = 32, width: CGFloat = 531, top: CGFloat) {
        line(title, x: x, top: top, width: width, size: 13, bold: true, color: ink)
      }

      fill(ink, CGRect(x: 0, y: 0, width: 595, height: 72))
      line("PayTrail", top: 21, width: 250, size: 23, bold: true, color: .white)
      line("BUSINESS / SUMMARY", x: 315, top: 22, width: 248, size: 12,
        bold: true, color: .white, align: .right)
      line("Amounts in RWF · " + Date().formatted(date: .abbreviated, time: .omitted), x: 315, top: 40,
        width: 248, size: 10, color: .white, align: .right)

      line(book.shopName.isEmpty ? "Business" : book.shopName, top: y, size: 21, bold: true, color: ink)
      y += 30
      let range = timeline.period == "Custom" ?
        timeline.start.formatted(date: .numeric, time: .omitted) + " – " +
          timeline.end.formatted(date: .numeric, time: .omitted) : timeline.period
      line("Period: " + range + "  ·  Records included: " + scope.rawValue,
        top: y, bold: true, color: gray)
      y += 18
      let customer = BusinessSalesFilters.customerChoices(book.sales).first { $0.id == filters.customer }?.name
      let item = BusinessSalesFilters.itemChoices(book).first { $0.id == filters.item }?.name
      let staff = BusinessSalesFilters.staffChoices(book.sales).first { $0.id == filters.staff }?.name
      let salesScope = [filters.lifecycle,
        filters.customer.isEmpty ? "" : "Customer: " + (customer ?? "Previous selection"),
        filters.item.isEmpty ? "" : "Item: " + (item ?? "Previous selection"),
        filters.staff.isEmpty ? "" : "Staff: " + (staff ?? "Previous selection"),
        filters.method, filters.credit, filters.query.isEmpty ? "" : "Search: " + filters.query]
        .filter { !$0.isEmpty }
      let expenseScope = [expenseFilters.category?.rawValue ?? "", expenseFilters.status,
        expenseFilters.query.isEmpty ? "" : "Search: " + expenseFilters.query].filter { !$0.isEmpty }
      if scope.showsSales && !salesScope.isEmpty {
        line("Sales filters: " + salesScope.joined(separator: " · "), top: y, size: 10, color: gray); y += 15
      }
      if scope.showsExpenses && !expenseScope.isEmpty {
        line("Expense filters: " + expenseScope.joined(separator: " · "), top: y, size: 10, color: gray); y += 15
      }
      y += 4

      if includePeriodSummary {
        // Period profit uses all active records, even when selected row filters differ.
        // Collection dates are independent of sale dates and inventory purchases only
        // represent cash outflow, not a second profit deduction.
        fill(pale, CGRect(x: left, y: y, width: width, height: 131))
        heading("Period profit & loss · all active records", x: left + 10, width: width - 20, top: y + 8)
        metricGrid([
          ("Recorded sales revenue", money(totals.revenue)),
          ("Known cost of sales", totals.knownCostOfSales.map(money) ?? "Unavailable"),
          ("Operating expenses", money(totals.operatingExpenses)),
          ("Estimated net profit", totals.netProfit.map(money) ?? "Incomplete"),
          ("Collected during period", money(totals.collections)),
          ("Inventory purchases paid", money(totals.inventoryPurchases))
        ], x: left + 10, top: y + 28, width: width - 20, columns: 3, rowHeight: 33)
        line("Collected: actual payment dates, including earlier sales.", x: left + 10,
          top: y + 97, width: width - 20, size: 9.5, color: gray)
        line("Inventory purchases are cash outflow, not a second profit deduction.", x: left + 10,
          top: y + 111, width: width - 20, size: 9.5, color: gray)
        y += 139
        if totals.netProfit == nil {
          line(totals.missingCostSales > 0 ?
            "Unknown purchase costs for \(totals.missingCostSales) sale(s); profit is incomplete." :
            "Profit cannot be calculated reliably.", top: y, size: 10, bold: true, color: gray)
          y += 15
        }
      }

      let both = scope.showsSales && scope.showsExpenses
      let sectionWidth = both ? half : width
      let expenseX = both ? right : left
      if scope.showsSales {
        heading("Selected sales summary", x: left, width: sectionWidth, top: y)
        metricGrid([
          ("Sales total", money(BusinessSalesFilters.sum(active.map(\.total)))),
          ("Paid · all payment dates", money(BusinessSalesFilters.sum(active.map(\.paid)))),
          ("Outstanding", money(BusinessSalesFilters.sum(active.map(\.balanceDue)))),
          ("Credit outstanding", money(BusinessSalesFilters.sum(active.filter { $0.payment == "Credit" }.map(\.balanceDue))))
        ], x: left, top: y + 20, width: sectionWidth, columns: both ? 2 : 4, rowHeight: 32)
      }
      if scope.showsExpenses {
        heading("Selected expenses summary", x: expenseX, width: sectionWidth, top: y)
        metricGrid([
          ("Cash expenses", money(BusinessSalesFilters.sum(activeExpenses.map(\.amount)))),
          ("Operating expenses", money(BusinessSalesFilters.sum(activeExpenses.filter { !$0.details.category.isInventory }.map(\.amount)))),
          ("Inventory payments", money(BusinessSalesFilters.sum(activeExpenses.filter { $0.details.category.isInventory }.map(\.amount))))
        ], x: expenseX, top: y + 20, width: sectionWidth, columns: both ? 2 : 3, rowHeight: 32)
      }
      y += both ? 86 : 54
      line("Totals exclude cancelled sales and voided expenses; history may include them.", top: y,
        size: 10, color: gray)
      y += 19
      divider(y)
      y += 10

      if scope.showsSales {
        let rankings: [(String, [BusinessRanking])] = [
          ("Top-selling items", BusinessInsightsData.items(active, book: book)),
          ("Recorded by · sales", BusinessInsightsData.recordedBy(active)),
          ("Served by · services", BusinessInsightsData.servedBy(active))
        ]
        let column = (width - 2 * gap) / 3
        for (index, group) in rankings.enumerated() {
          let x = left + CGFloat(index) * (column + gap)
          heading(group.0, x: x, width: column, top: y)
          let shown = group.1.prefix(2)
          for (rowIndex, row) in shown.enumerated() {
            let top = y + 19 + CGFloat(rowIndex) * 24
            line(row.name, x: x, top: top, width: column, size: 10, color: gray)
            line(money(row.amount), x: x, top: top + 12, width: column,
              size: 10, bold: true, color: ink, fit: true)
          }
          line(count(group.1.count, shown: shown.count), x: x, top: y + 70,
            width: column, size: 9.5, color: gray)
        }
        y += 90
        divider(y)
        y += 10
      }

      // Every row uses 31 points and the footer starts at 779. The available
      // height is known here, so the list cannot overlap the reserved footer.
      let cap = max(0, min(12, Int((752 - (y + 35)) / 31)))
      if scope.showsSales {
        heading("Recent sales (\(rows.count))", x: left, width: sectionWidth, top: y)
        let shown = rows.prefix(cap)
        line(count(rows.count, shown: shown.count), x: left, top: y + 18,
          width: sectionWidth, size: 10, color: gray)
        for (index, sale) in shown.enumerated() {
          let top = y + 35 + CGFloat(index) * 31
          line(sale.customer, x: left, top: top, width: sectionWidth - 132, size: 11, bold: true, color: ink)
          line(money(sale.total), x: left + sectionWidth - 127, top: top, width: 127,
            size: 11, bold: true, color: sale.isCancelled ? gray : ink, align: .right, fit: true)
          let detail = [sale.isCancelled ? "Cancelled" : sale.paymentStatus.rawValue,
            sale.date.formatted(date: .numeric, time: .omitted), sale.payment, sale.seller]
            .filter { !$0.isEmpty }.joined(separator: " · ")
          line(detail, x: left, top: top + 14, width: sectionWidth, size: 9.5, color: gray)
          divider(top + 28, x: left, width: sectionWidth)
        }
      }
      if scope.showsExpenses {
        heading("Recent expenses (\(expenses.count))", x: expenseX, width: sectionWidth, top: y)
        let shown = expenses.prefix(cap)
        line(count(expenses.count, shown: shown.count), x: expenseX, top: y + 18,
          width: sectionWidth, size: 10, color: gray)
        for (index, expense) in shown.enumerated() {
          let value = expense.details
          let top = y + 35 + CGFloat(index) * 31
          line(value.payee, x: expenseX, top: top, width: sectionWidth - 132, size: 11, bold: true, color: ink)
          line(money(value.amount), x: expenseX + sectionWidth - 127, top: top, width: 127,
            size: 11, bold: true, color: expense.isVoided ? gray : ink, align: .right, fit: true)
          let detail = [expense.isVoided ? "Voided" : value.category.rawValue,
            value.date.formatted(date: .numeric, time: .omitted), value.payment.rawValue,
            expense.receipt == nil ? "" : "Receipt", value.recordedBy]
            .filter { !$0.isEmpty }.joined(separator: " · ")
          line(detail, x: expenseX, top: top + 14, width: sectionWidth, size: 9.5, color: gray)
          divider(top + 28, x: expenseX, width: sectionWidth)
        }
      }

      divider(775)
      line("One-page summary · complete records are in PayTrail; long labels may be shortened.",
        top: 785, size: 10, bold: true, color: gray)
      line("PayTrail-generated local records · Not a verified provider statement",
        top: 802, width: 450, size: 10, color: gray)
      line("1 / 1", x: 501, top: 802, width: 62, size: 10, bold: true,
        color: ink, align: .right)
    }
  }
}
