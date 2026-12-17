import SwiftUI
import UIKit

struct BottomMenu: View {
  @Binding var tab: Int
  @Environment(\.colorScheme) private var scheme
  private let items = [
    ("Overview", "chart.pie.fill"), ("Transactions", "list.bullet"),
    ("New", "plus"), ("Categories", "square.grid.2x2.fill"), ("Settings", "gearshape.fill"),
  ]

  var body: some View {
    let accent = scheme == .dark ? Color.mint : pine
    HStack(alignment: .bottom, spacing: 0) {
      ForEach(items.indices, id: \.self) { index in
        let selected = tab == index
        Button {
          UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          tab = index
        } label: {
          VStack(spacing: 2) {
            Image(systemName: items[index].1)
              .font(.system(size: index == 2 ? 18 : 19, weight: .semibold))
              .foregroundStyle(index == 2 ? Color.white : selected ? accent : Color.secondary)
              .frame(width: 44, height: 30)
              .background {
                if index == 2 {
                  Capsule().fill(pine)
                } else if selected {
                  Capsule().fill(accent.opacity(0.13))
                }
              }
            Text(items[index].0)
              .font(.caption2.weight(selected ? .bold : .medium))
              .foregroundStyle(selected ? accent : Color.secondary)
              .lineLimit(1).minimumScaleFactor(0.72)
          }
          .frame(maxWidth: .infinity, minHeight: 48)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(items[index].0)
        .accessibilityIdentifier("menu.\(index)")
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .padding(.vertical, 5)
    .background(.regularMaterial)
    .overlay(alignment: .top) { Divider() }
  }
}

extension View {
  // Keep editors inside the current stack, above the shared bottom menu.
  func editorDestination<Value, Destination: View>(
    _ item: Binding<Value?>, @ViewBuilder content: @escaping (Value) -> Destination
  ) -> some View {
    navigationDestination(
      isPresented: Binding(
        get: { item.wrappedValue != nil },
        set: { if !$0 { item.wrappedValue = nil } }
      )
    ) {
      if let value = item.wrappedValue { content(value) }
    }
  }
}
