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
    let months = PersonalInsightsData.monthlyComparison(comparisonRows(now: now),
      through: PersonalInsightsData.comparisonEnd(for: filters, now: now), now: now)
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
        PersonalMonthlyComparison(months: months)
      } header: {
        Text("Monthly comparison")
      } footer: {
        Text("Six calendar months ending in the selected period’s final month, using the same non-period filters. The current month is through today; earlier months are complete.")
      }
    }
    .navigationTitle("Insights")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { ReportButton(filters: filters) }
    }
    .onChange(of: filters) { expanded = false }
  }

  private func comparisonRows(now: Date) -> [Entry] {
    var scope = filters
    scope.period = "All time"
    return scope.select(store.book.trackedEntries, now: now)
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

private struct PersonalMonthlyComparison: View {
  let months: [PersonalMonthPoint]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 16) {
        legend("Income", color: brandAccent)
        legend("Gross spending", color: .orange)
      }
      Chart {
        ForEach(months) { month in
          BarMark(x: .value("Month", month.id, unit: .month),
            y: .value("RWF", month.totals.income))
            .position(by: .value("Type", "Income"))
            .foregroundStyle(brandAccent)
            .accessibilityLabel(Text(month.id.formatted(.dateTime.month().year()) + " income"))
            .accessibilityValue(Text(money(month.totals.income)))
          BarMark(x: .value("Month", month.id, unit: .month),
            y: .value("RWF", month.totals.grossSpending))
            .position(by: .value("Type", "Gross spending"))
            .foregroundStyle(Color.orange)
            .accessibilityLabel(Text(month.id.formatted(.dateTime.month().year()) + " gross spending"))
            .accessibilityValue(Text(money(month.totals.grossSpending)))
        }
      }
      .chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in
        AxisTick()
        AxisValueLabel(format: .dateTime.month(.abbreviated))
      } }
      .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
      .frame(height: 190)

      // A compact readout keeps the two most relevant months easy to compare
      // without having to infer the values from bars.
      ForEach(Array(months.suffix(2).reversed())) { month in
        Divider()
        VStack(alignment: .leading, spacing: 5) {
          HStack {
            Text(month.id, format: .dateTime.month(.wide).year()).font(.subheadline.bold())
            if month.isCurrentMonth {
              Text("To date").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
          }
          LabeledContent("Income", value: money(month.totals.income))
          LabeledContent("Gross spending", value: money(month.totals.grossSpending))
        }.font(.caption)
      }
    }.padding(.vertical, 7)
  }

  private func legend(_ title: String, color: Color) -> some View {
    HStack(spacing: 5) {
      RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
      Text(title).font(.caption).foregroundStyle(.secondary)
    }
  }
}
