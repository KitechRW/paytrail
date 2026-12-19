import Charts
import SwiftUI

struct SpendingTrend: View {
  let rows: [Entry]
  let filters: Filters
  @State private var selection: Date?
  @Environment(\.colorScheme) var scheme
  var body: some View {
    let (unit, points) = filters.trend(rows)
    let accent = scheme == .dark ? Color.mint : pine
    let focus = selection.flatMap { date in
      points.min { abs($0.id.timeIntervalSince(date)) < abs($1.id.timeIntervalSince(date)) }
    }
    let peak = points.max { $0.amount < $1.amount }
    let title =
      unit == .hour ? "Hourly" : unit == .day ? "Daily" : unit == .month ? "Monthly" : "Yearly"
    VStack(alignment: .leading, spacing: 12) {
      Label(title + " spending", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
      if let point = focus ?? peak {
        HStack {
          Text(focus == nil ? "Peak" : "Selected").font(.caption.bold()).foregroundStyle(accent)
          Text(
            point.id,
            format: unit == .hour ? .dateTime.hour().minute() : .dateTime.day().month().year()
          ).font(.caption)
          Spacer()
          Text(money(point.amount)).bold().monospacedDigit()
        }
      }
      Chart {
        ForEach(points) { point in
          AreaMark(x: .value("Date", point.id), y: .value("RWF", point.amount))
            .foregroundStyle(
              LinearGradient(
                colors: [accent.opacity(0.28), accent.opacity(0.015)], startPoint: .top,
                endPoint: .bottom))
          LineMark(x: .value("Date", point.id), y: .value("RWF", point.amount))
            .foregroundStyle(accent).lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
          if point.amount > 0 {
            PointMark(x: .value("Date", point.id), y: .value("RWF", point.amount)).foregroundStyle(
              accent
            ).symbolSize(24)
          }
        }
        if let focus {
          RuleMark(x: .value("Selected", focus.id)).foregroundStyle(accent.opacity(0.5))
          PointMark(x: .value("Date", focus.id), y: .value("RWF", focus.amount)).foregroundStyle(
            accent
          ).symbolSize(85)
        }
      }.chartXSelection(value: $selection)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
        .frame(height: 175)
      Text("Touch the chart for amounts in RWF.").font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 8)
  }
}

struct PaymentActions: View {
  @EnvironmentObject var store: Store
  var body: some View {
    let top = store.book.favorites
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        NavigationLink {
          MotoPayment(quick: true, seed: top.first)
        } label: {
          tile("Quick Pay", "arrow.up.right")
        }
        NavigationLink {
          if let first = top.first { MotoPayment(quick: true, seed: first) } else { MotoPayment() }
        } label: {
          VStack(spacing: 3) {
            tile(top.first.map { store.book.actionName($0) } ?? "Pay Moto", "bolt.fill")
            if let first = top.first { Text(store.book.templateName(first)).font(.caption.bold()) }
          }
        }
      }.buttonStyle(.plain)
      if top.count > 1 {
        Text("More payment actions").font(.subheadline.bold())
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            ForEach(Array(top.dropFirst())) { entry in
              NavigationLink {
                MotoPayment(quick: true, seed: entry)
              } label: {
                VStack(alignment: .leading, spacing: 5) {
                  Label(
                    store.book.actionName(entry),
                    systemImage: store.book.pins?.contains(entry.shortcutKey ?? "") == true
                      ? "pin.fill" : "arrow.clockwise"
                  )
                  .font(.subheadline.bold()).lineLimit(1)
                  Text(store.book.name(entry.category)).font(.caption)
                  Text(store.book.templateName(entry)).font(.caption.bold())
                }.padding(12).frame(width: 158, alignment: .leading)
                  .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
              }.buttonStyle(.plain)
            }
          }
        }
      }
    }.padding(.vertical, 5)
  }
  private func tile(_ name: String, _ icon: String) -> some View {
    VStack(spacing: 8) {
      Image(systemName: icon).font(.title2)
      Text(name).font(.headline)
    }.frame(maxWidth: .infinity, minHeight: 84).foregroundStyle(pine)
      .background(Color(red: 0.82, green: 0.96, blue: 0.89), in: RoundedRectangle(cornerRadius: 16))
  }
}
