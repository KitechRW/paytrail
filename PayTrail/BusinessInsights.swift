import Charts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct BusinessSalesControls: View {
  let book: BusinessBook
  @Binding var period: Filters
  @Binding var filters: BusinessSalesFilters
  @AppStorage("maskNumbers") private var maskNumbers = true

  var body: some View {
    Section {
      PeriodControls(f: $period, accessibilityID: "business.filters.period")
      if !filters.query.isEmpty {
        Button("Clear search “\(filters.query)”") { filters.query = "" }
      }
      DisclosureGroup("Filters" + (filters.hasAdvancedFilters ? " • Active" : "")) {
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
        Button("Reset filters") { period = Filters(); filters = BusinessSalesFilters() }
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
  @State private var period: Filters
  let openSales: (Filters, BusinessSalesFilters) -> Void

  init(store: BusinessStore, initialTimeline: Filters,
       openSales: @escaping (Filters, BusinessSalesFilters) -> Void) {
    self.store = store
    _period = State(initialValue: initialTimeline)
    self.openSales = openSales
  }

  var body: some View {
    let now = Date()
    let rows = store.book.sales(in: period, now: now)
    let months = BusinessInsightsData.months(book: store.book, period: period, now: now)
    List {
      Section { PeriodControls(f: $period, accessibilityID: "business.insights.period") }
      Section {
        summary(now: now)
      } footer: {
        Text("Sales use their original date. Collected uses payment dates, including repayments from earlier sales. Credit is the current outstanding amount on sales from the selected period.")
      }
      Section {
        BusinessSalesTrend(sales: rows, timeline: period, now: now)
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
        BusinessMonthlyComparison(months: months)
      } header: { Text("Monthly comparison") } footer: {
        Text("Six calendar months ending in the selected period’s final month. Sales and collections are shown separately; the current month is through today.")
      }
    }
    .navigationTitle("Insights").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        BusinessReportButton(store: store, timeline: period, filters: BusinessSalesFilters(lifecycle: "Active"))
      }
    }
  }

  private func summary(now: Date) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Sales & collections").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85))
      Text(money(store.book.salesTotal(in: period, now: now)))
        .font(.largeTitle.bold()).minimumScaleFactor(0.5).monospacedDigit()
      Divider().overlay(.white.opacity(0.35))
      HStack {
        Text("Collected")
        Spacer()
        Text(money(store.book.collected(in: period, now: now))).bold().monospacedDigit()
      }
      HStack {
        Text("Outstanding credit")
        Spacer()
        Text(money(store.book.creditDue(in: period, now: now))).bold().monospacedDigit()
      }
    }.foregroundStyle(.white).padding(.vertical, 12).listRowBackground(pine)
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

private struct BusinessMonthlyComparison: View {
  let months: [BusinessMonthPoint]
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Chart(months) { point in
        BarMark(x: .value("Month", point.id, unit: .month),
          y: .value("RWF", point.sales))
          .foregroundStyle(by: .value("Series", "Sales"))
          .position(by: .value("Series", "Sales"))
        BarMark(x: .value("Month", point.id, unit: .month),
          y: .value("RWF", point.collected))
          .foregroundStyle(by: .value("Series", "Collected"))
          .position(by: .value("Series", "Collected"))
      }
      .chartForegroundStyleScale(["Sales": pine, "Collected": Color.gray])
      .chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
      .frame(height: 180)
      ForEach(months.reversed()) { month in
        HStack(alignment: .firstTextBaseline) {
          Text(month.id.formatted(.dateTime.month(.abbreviated).year())).font(.caption.weight(.semibold))
          if month.toDate {
            Text("To date").font(.caption2).foregroundStyle(.secondary)
          }
          Spacer()
          VStack(alignment: .trailing, spacing: 3) {
            Text(money(month.sales)).font(.subheadline.weight(.semibold))
            Text("Collected " + money(month.collected)).font(.caption).foregroundStyle(.secondary)
          }.monospacedDigit()
        }.padding(.vertical, 3)
      }
    }.padding(.vertical, 8)
  }
}

struct BusinessReportButton: View {
  @ObservedObject var store: BusinessStore
  let timeline: Filters
  let filters: BusinessSalesFilters
  @State private var report = LocalFile(Data())
  @State private var exporting = false
  var body: some View {
    Button {
      Task {
        guard await authorize("Export an unencrypted Business PDF report") else {
          store.error = "Device authentication required."
          return
        }
        report = LocalFile(BusinessStatement.generate(store.book, timeline: timeline, filters: filters))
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
                       filters: BusinessSalesFilters) -> Data {
    let rows = filters.select(book.saleHistory(in: timeline))
    let active = rows.filter { !$0.isCancelled }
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
      func amount(_ label: String, _ amount: Int) {
        space(24)
        line(label, top: y, width: 325, color: gray)
        line(money(amount), x: 375, top: y, width: 184, bold: true, color: ink)
        y += 24
      }

      begin()
      heading(book.shopName.isEmpty ? "Business" : book.shopName)
      let range = timeline.period == "Custom" ?
        timeline.start.formatted(date: .numeric, time: .omitted) + " – " +
          timeline.end.formatted(date: .numeric, time: .omitted) : timeline.period
      line("Period: " + range, top: y, bold: true, color: gray); y += 22
      let customer = BusinessSalesFilters.customerChoices(book.sales).first { $0.id == filters.customer }?.name
      let item = BusinessSalesFilters.itemChoices(book).first { $0.id == filters.item }?.name
      let staff = BusinessSalesFilters.staffChoices(book.sales).first { $0.id == filters.staff }?.name
      let scope = [filters.lifecycle, customer ?? "", item ?? "", staff ?? "", filters.method, filters.credit, filters.query]
        .filter { !$0.isEmpty }
      if !scope.isEmpty { line("Filters: " + scope.joined(separator: " · "), top: y, color: gray); y += 24 }

      amount("Sales total", BusinessSalesFilters.sum(active.map(\.total)))
      amount("Paid against selected sales (all payment dates)", BusinessSalesFilters.sum(active.map(\.paid)))
      amount("Outstanding on selected sales", BusinessSalesFilters.sum(active.map(\.balanceDue)))
      amount("Credit outstanding", BusinessSalesFilters.sum(active.filter { $0.payment == "Credit" }.map(\.balanceDue)))
      if filters.customer.isEmpty && filters.item.isEmpty && filters.staff.isEmpty &&
          filters.method.isEmpty && filters.credit.isEmpty && filters.query.isEmpty &&
          filters.lifecycle != "Cancelled" {
        amount("Collected during period (all sale dates)", book.collected(in: timeline))
      }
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
  }
}
