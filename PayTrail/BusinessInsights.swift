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
    let rows = scope.showsSales ? filters.select(book.saleHistory(in: timeline)) : []
    let expenses = scope.showsExpenses ? expenseFilters.select(book.expenseHistory(in: timeline)) : []
    let active = rows.filter { !$0.isCancelled }
    let activeExpenses = expenses.filter { !$0.isVoided }
    let totals = book.profit(in: timeline)
    let ink = UIColor(red: 0.04, green: 0.24, blue: 0.21, alpha: 1)
    let gray = UIColor(white: 0.28, alpha: 1)
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
    return renderer.pdfData { context in
      var page = 0
      var y: CGFloat = 100
      func line(_ value: String, x: CGFloat = 36, top: CGFloat, width: CGFloat = 523,
                size: CGFloat = 12, bold: Bool = false, color: UIColor = .black) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        (value.components(separatedBy: .newlines).joined(separator: " ") as NSString).draw(
          in: CGRect(x: x, y: top, width: width, height: ceil(font.lineHeight) + 1),
          withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
      }
      func begin() {
        context.beginPage(); page += 1
        ink.setFill(); context.cgContext.fill(CGRect(x: 0, y: 0, width: 595, height: 78))
        line("PayTrail", top: 22, width: 270, size: 24, bold: true, color: .white)
        line("Business report", x: 340, top: 22, width: 230, size: 14, bold: true, color: .white)
        line(Date().formatted(date: .abbreviated, time: .omitted), x: 340, top: 43, width: 230, size: 11, color: .white)
        line("PayTrail-generated local records • Not a verified provider statement", top: 803,
          width: 450, size: 10, color: gray)
        line("Page \(page)", x: 500, top: 803, width: 75, size: 10, bold: true, color: ink)
        y = 101
      }
      func space(_ height: CGFloat) { if y + height > 780 { begin() } }
      func heading(_ value: String) {
        space(65); line(value, top: y, size: 16, bold: true, color: ink); y += 28
      }
      func amountText(_ label: String, _ value: String) {
        space(24)
        line(label, top: y, width: 325, color: gray)
        line(value, x: 375, top: y, width: 184, bold: true, color: ink)
        y += 24
      }
      func amount(_ label: String, _ amount: Int) { amountText(label, money(amount)) }

      begin()
      heading(book.shopName.isEmpty ? "Business" : book.shopName)
      let range = timeline.period == "Custom" ?
        timeline.start.formatted(date: .numeric, time: .omitted) + " – " +
          timeline.end.formatted(date: .numeric, time: .omitted) : timeline.period
      line("Period: " + range, top: y, bold: true, color: gray); y += 22
      let customer = BusinessSalesFilters.customerChoices(book.sales).first { $0.id == filters.customer }?.name
      let item = BusinessSalesFilters.itemChoices(book).first { $0.id == filters.item }?.name
      let staff = BusinessSalesFilters.staffChoices(book.sales).first { $0.id == filters.staff }?.name
      let salesScope = [filters.lifecycle, customer ?? "", item ?? "", staff ?? "", filters.method, filters.credit, filters.query]
        .filter { !$0.isEmpty }
      let expenseScope = [expenseFilters.category?.rawValue ?? "", expenseFilters.status, expenseFilters.query]
        .filter { !$0.isEmpty }
      line("Records included: " + scope.rawValue, top: y, color: gray); y += 20
      if scope.showsSales && !salesScope.isEmpty {
        line("Sales filters: " + salesScope.joined(separator: " · "), top: y, color: gray); y += 20
      }
      if scope.showsExpenses && !expenseScope.isEmpty {
        line("Expense filters: " + expenseScope.joined(separator: " · "), top: y, color: gray); y += 20
      }

      if includePeriodSummary {
      heading("Period profit & loss (all active records)")
      amount("Recorded sales revenue", totals.revenue)
      amountText("Known cost of sales", totals.knownCostOfSales.map(money) ?? "Unavailable")
      amount("Operating expenses", totals.operatingExpenses)
      amountText("Estimated net profit", totals.netProfit.map(money) ?? "Incomplete")
      if totals.netProfit == nil {
        space(28)
        line(totals.missingCostSales > 0 ? "Unknown purchase costs for \(totals.missingCostSales) sale(s)." : "Profit cannot be calculated reliably.",
          top: y, size: 10, color: gray); y += 20
      }
      amount("Collected during period (all sale dates)", totals.collections)
      amount("Inventory purchase cash outflow", totals.inventoryPurchases)
      space(48)
      line("Inventory purchases are cash outflow, not a second profit deduction.", top: y, size: 10, color: gray); y += 15
      line("Profit uses recorded unit purchase costs; missing historical costs are not estimated.", top: y, size: 10, color: gray); y += 25
      }
      if scope.showsSales {
      heading("Selected sales summary")
      amount("Sales total", BusinessSalesFilters.sum(active.map(\.total)))
      amount("Paid against selected sales (all payment dates)", BusinessSalesFilters.sum(active.map(\.paid)))
      amount("Outstanding on selected sales", BusinessSalesFilters.sum(active.map(\.balanceDue)))
      amount("Credit outstanding", BusinessSalesFilters.sum(active.filter { $0.payment == "Credit" }.map(\.balanceDue)))
      space(30)
      line("Cancelled sales are listed for history only and excluded from totals.", top: y, size: 10, color: gray); y += 26

      heading("Top-selling items")
      let ranked = BusinessInsightsData.items(active, book: book)
      if ranked.isEmpty { line("No item amounts recorded", top: y, color: gray); y += 24 }
      for row in ranked.prefix(10) { amount(row.name, row.amount) }
      y += 12
      heading("Sales (\(rows.count))")
      for sale in rows {
        space(115)
        line(sale.customer, top: y, width: 320, size: 13, bold: true, color: ink)
        line(money(sale.total), x: 375, top: y, width: 184, size: 13, bold: true, color: sale.isCancelled ? gray : ink)
        y += 20
        line([sale.date.formatted(date: .numeric, time: .shortened), sale.payment,
          sale.seller, sale.isCancelled ? "Cancelled" : ""].filter { !$0.isEmpty }.joined(separator: " · "),
          top: y, size: 11, color: gray); y += 18
        let items = (sale.items ?? []).map(\.productName).joined(separator: ", ")
        if !items.isEmpty { line(items, top: y, size: 11, color: gray); y += 17 }
        if let reference = sale.staffReportReference { line("Report: " + reference, top: y, size: 10, color: gray); y += 16 }
        if !sale.isCancelled {
          line("Paid " + money(sale.paid) + "  ·  Due " + money(sale.balanceDue), top: y, size: 11, color: gray); y += 16
        }
        context.cgContext.setFillColor(UIColor(white: 0.87, alpha: 1).cgColor)
        context.cgContext.fill(CGRect(x: 36, y: y + 2, width: 523, height: 0.6))
        y += 15
      }
      }
      if scope.showsExpenses {
        heading("Selected expenses (\(expenses.count))")
        amount("Total selected cash expenses", BusinessSalesFilters.sum(activeExpenses.map(\.amount)))
        amount("Selected operating expenses", BusinessSalesFilters.sum(activeExpenses.filter { !$0.details.category.isInventory }.map(\.amount)))
        amount("Selected inventory payments", BusinessSalesFilters.sum(activeExpenses.filter { $0.details.category.isInventory }.map(\.amount)))
        for expense in expenses {
          let value = expense.details
          space(95)
          line(value.payee, top: y, width: 320, size: 13, bold: true, color: ink)
          line(money(value.amount), x: 375, top: y, width: 184, size: 13, bold: true, color: expense.isVoided ? gray : ink)
          y += 20
          line([value.date.formatted(date: .numeric, time: .shortened), value.category.rawValue,
            value.payment.rawValue, value.recordedBy, expense.isVoided ? "Voided" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · "), top: y, size: 11, color: gray)
          y += 18
          if !value.note.isEmpty { line(value.note, top: y, size: 11, color: gray); y += 17 }
          if expense.receipt != nil { line("Supporting receipt attached in app", top: y, size: 10, color: gray); y += 16 }
          if let void = expense.voided { line("Void: " + void.reason, top: y, size: 10, color: gray); y += 16 }
          context.cgContext.setFillColor(UIColor(white: 0.87, alpha: 1).cgColor)
          context.cgContext.fill(CGRect(x: 36, y: y + 2, width: 523, height: 0.6))
          y += 15
        }
      }
    }
  }
}
