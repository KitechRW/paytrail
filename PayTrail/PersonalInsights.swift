import Charts
import SwiftUI

struct PersonalInsightsPage: View {
  @EnvironmentObject private var store: Store
  @Binding var historyFilters: Filters
  @Binding var tab: Int
  @State private var filters = Filters(period: "This month")
  @State private var expanded = false

  var body: some View {
    let now = Date()
    let rows = filters.select(store.book.trackedEntries, now: now)
    let totals = PersonalCashflowTotals(rows: rows)
    let trend = PersonalInsightsData.trend(rows: rows, filters: filters, now: now)
    List {
      Controls(f: $filters)
      Section {
        PersonalIncomeSpendingCard(totals: totals)
      } header: {
        Text("Income & expenses")
      } footer: {
        Text("Successful income only. Spending includes fees, not transfer principal. Net spending subtracts successful refunds and reversals; pending payments are separate.")
      }
      if rows.isEmpty {
        Section {
          ContentUnavailableView("No transactions in this period", systemImage: "chart.bar.xaxis",
            description: Text("Choose another period or record a transaction."))
        }
      } else if totals.grossSpending > 0 {
        Section {
          SpendingTrend(rows: rows, filters: filters)
        }
        Breakdown(rows: rows, total: totals.grossSpending, expanded: $expanded) { group in
          var next = filters
          next.category = group.parent ?? group.id
          next.child = group.parent == nil ? nil : group.id
          next.status = "Successful"
          historyFilters = next
          tab = 1
        }
      } else {
        Section("Spending breakdown") {
          Text("No gross spending in this period.").foregroundStyle(.secondary)
        }
      }
      Section {
        PersonalPeriodComparison(trend: trend, filters: filters)
      } header: {
        Text(trend.title)
      } footer: {
        Text("Income and gross spending follow the selected period and all active filters. Touch a point to inspect its amounts.")
      }
    }
    .navigationTitle("Insights")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { ReportButton(filters: filters) }
    }
    .onChange(of: filters) { expanded = false }
  }

}

private struct PersonalIncomeSpendingCard: View {
  let totals: PersonalCashflowTotals
  private var scale: Double { Double(max(1, max(totals.income, totals.grossSpending))) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      metric("Income", symbol: "arrow.down.left.circle", amount: totals.income, color: brandAccent)
      metric("Gross spending", symbol: "arrow.up.right.circle", amount: totals.grossSpending,
        color: Color.orange)
      Divider()
      VStack(alignment: .leading, spacing: 8) {
        if totals.returned > 0 {
          LabeledContent("Returned", value: money(totals.returned))
            .font(.subheadline).foregroundStyle(.secondary)
        }
        LabeledContent("Net spending") {
          Text(money(totals.netSpending)).font(.title3.bold()).monospacedDigit()
            .foregroundStyle(.primary)
        }.font(.subheadline.weight(.semibold))
      }
    }.padding(.vertical, 7)
  }

  private func metric(_ title: String, symbol: String, amount: Int, color: Color) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
          .foregroundStyle(color)
        Spacer(minLength: 8)
        Text(money(amount)).font(.headline).monospacedDigit().minimumScaleFactor(0.6)
      }
      ProgressView(value: Double(amount), total: scale).tint(color)
        .accessibilityHidden(true)
    }
  }
}

private struct PersonalPeriodComparison: View {
  let trend: PersonalTrend
  let filters: Filters
  @State private var selection: Date?

  private func label(_ date: Date) -> String {
    switch trend.bucket {
    case .hour: return date.formatted(.dateTime.hour().minute())
    case .month: return date.formatted(.dateTime.month(.abbreviated).year())
    case .year: return date.formatted(.dateTime.year())
    default: return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
  }

  var body: some View {
    let values = trend.points
    let active = values.filter { $0.totals.income > 0 || $0.totals.grossSpending > 0 }
    let selected = selection.flatMap { date in
      values.min { abs($0.id.timeIntervalSince(date)) < abs($1.id.timeIntervalSince(date)) }
    }
    VStack(alignment: .leading, spacing: 12) {
      if let point = selected ?? active.last {
        Text(label(point.id)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        HStack {
          legend("Income", amount: point.totals.income, color: brandAccent)
          Spacer(minLength: 8)
          legend("Gross spending", amount: point.totals.grossSpending, color: .orange)
        }
      }
      if active.isEmpty {
        Text("No recorded income or gross spending in this period.")
          .font(.subheadline).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 105)
      } else {
        chart(values, selected: selected)
        ForEach(Array(active.suffix(2).reversed())) { point in
          Divider()
          VStack(alignment: .leading, spacing: 5) {
            Text(label(point.id)).font(.subheadline.bold())
            LabeledContent("Income", value: money(point.totals.income))
            LabeledContent("Gross spending", value: money(point.totals.grossSpending))
          }.font(.caption)
        }
      }
    }.padding(.vertical, 7)
    .onChange(of: filters) { _, _ in selection = nil }
  }

  private func chart(_ values: [PersonalTrendPoint], selected: PersonalTrendPoint?) -> some View {
    Chart {
      ForEach(values) { point in
        LineMark(x: .value("Date", point.id), y: .value("RWF", point.totals.income),
          series: .value("Series", "Income"))
          .foregroundStyle(brandAccent)
          .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [2, 4]))
        LineMark(x: .value("Date", point.id), y: .value("RWF", point.totals.grossSpending),
          series: .value("Series", "Gross spending"))
          .foregroundStyle(Color.orange)
          .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [1, 5]))
        if point.totals.income > 0 || values.count <= 24 {
          PointMark(x: .value("Date", point.id), y: .value("Income", point.totals.income))
            .foregroundStyle(brandAccent).symbolSize(24)
        }
        if point.totals.grossSpending > 0 || values.count <= 24 {
          PointMark(x: .value("Date", point.id), y: .value("Gross spending", point.totals.grossSpending))
            .foregroundStyle(Color.orange).symbol(.diamond).symbolSize(24)
        }
      }
      if let selected {
        RuleMark(x: .value("Selected", selected.id)).foregroundStyle(brandAccent.opacity(0.35))
        PointMark(x: .value("Date", selected.id), y: .value("Income", selected.totals.income))
          .foregroundStyle(brandAccent).symbolSize(75)
        PointMark(x: .value("Date", selected.id), y: .value("Gross spending", selected.totals.grossSpending))
          .foregroundStyle(Color.orange).symbol(.diamond).symbolSize(75)
      }
    }
    .chartXSelection(value: $selection)
    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
    .chartYScale(domain: 0...max(1, values.map { max($0.totals.income, $0.totals.grossSpending) }.max() ?? 1))
    .frame(height: 190)
    .accessibilityIdentifier("personal.insights.trend")
  }

  private func legend(_ title: String, amount: Int, color: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 5) {
        Circle().fill(color).frame(width: 8, height: 8)
        Text(title).font(.caption).foregroundStyle(.secondary)
      }
      Text(money(amount)).font(.subheadline.bold()).monospacedDigit()
        .minimumScaleFactor(0.65).lineLimit(1)
    }.accessibilityElement(children: .combine)
  }
}
