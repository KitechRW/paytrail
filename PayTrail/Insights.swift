import Charts
import SwiftUI
import UIKit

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
      Label { Text(title + " spending") } icon: {
        Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(accent)
      }.font(.headline)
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

let paymentMint = Color(red: 0.82, green: 0.96, blue: 0.89)

private struct PaymentLabel: View {
  let title: String
  let icon: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: icon)
      Text(title)
    }
    .font(.subheadline.bold())
    .multilineTextAlignment(.center)
    .padding(.horizontal, 6)
    .padding(.vertical, 8)
    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 52)
    .foregroundStyle(Color.white)
    .background(pine, in: RoundedRectangle(cornerRadius: 15))
  }
}

// Share only the clipboard revision across screens. Never cache the SMS.
@MainActor private final class SMSClipboard: ObservableObject {
  static let shared = SMSClipboard()
  @Published private(set) var available = false
  private var pastedRevision: Int?

  func refresh() {
    let board = UIPasteboard.general
    let ready = board.changeCount != pastedRevision && board.hasStrings
    if available != ready { available = ready }
  }

  func paste() -> String? {
    let board = UIPasteboard.general
    let revision = board.changeCount
    defer { refresh() }
    guard revision != pastedRevision, board.hasStrings, let text = board.string else {
      return nil
    }
    pastedRevision = revision
    return text.clean.isEmpty ? nil : text
  }
}

struct SMSPaste: View {
  var title = "Paste message"
  var compact = false
  var outlined = false
  var receive: @MainActor (String) -> Void = { MoneyInbox.shared.receive($0) }

  @Environment(\.scenePhase) private var scenePhase
  @ObservedObject private var clipboard = SMSClipboard.shared
  @State private var missingText = false

  var body: some View {
    Button {
      guard let message = clipboard.paste() else {
        missingText = true
        return
      }
      receive(message)
    } label: {
      if compact {
        HStack(spacing: 12) {
          Image(systemName: "doc.on.clipboard").frame(width: 22)
          Text(title).font(.subheadline.weight(.medium))
          Spacer()
          Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
        .foregroundStyle(clipboard.available ? pine : Color.secondary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      } else if outlined {
        Label(title, systemImage: "doc.on.clipboard")
          .font(.subheadline.bold())
          .foregroundStyle(brandAccent)
          .frame(maxWidth: .infinity, minHeight: 52)
          .background(Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 15))
          .overlay(RoundedRectangle(cornerRadius: 15).stroke(brandAccent.opacity(0.55)))
      } else {
        PaymentLabel(title: title, icon: "doc.on.clipboard")
      }
    }
    .buttonStyle(.plain)
    .disabled(!clipboard.available)
    .opacity(compact ? 1 : (clipboard.available ? 1 : 0.42))
    .onAppear { clipboard.refresh() }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { clipboard.refresh() }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
      if scenePhase == .active { clipboard.refresh() }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.removedNotification)) { _ in
      clipboard.refresh()
    }
    .accessibilityHint(clipboard.available ? "Paste a copied message for review" : "Copy a supported message first")
    .alert("No message available", isPresented: $missingText) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Copy a supported message, then try again and allow pasting if prompted.")
    }
  }
}

struct PaymentActions: View {
  let openPayment: () -> Void

  @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 52
  @Environment(\.dynamicTypeSize) private var typeSize

  private var quickPay: some View {
    Button(action: openPayment) {
      PaymentLabel(title: "Quick Pay", icon: "bolt.fill")
    }.buttonStyle(.plain)
  }

  var body: some View {
    if typeSize.isAccessibilitySize {
      VStack(spacing: 10) {
        quickPay
        SMSPaste()
      }
    } else {
      GeometryReader { proxy in
        HStack(spacing: 10) {
          quickPay.frame(width: max(0, proxy.size.width - 10) * 0.46)
          SMSPaste()
        }.frame(height: proxy.size.height)
      }.frame(height: max(52, rowHeight))
    }
  }
}
