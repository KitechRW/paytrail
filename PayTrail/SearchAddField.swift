import SwiftUI

/// Same touch targets, keyboard affordances and search/add appearance everywhere.
/// The parent owns matching, validation and focus so creation cannot bypass business rules.
struct SearchAddField<Field: View>: View {
  @Binding var query: String
  let canAdd: Bool
  let addLabel: String
  let addID: String
  let clearLabel: String
  let add: () -> Void
  let field: Field

  init(query: Binding<String>, canAdd: Bool, addLabel: String, addID: String,
       clearLabel: String = "Clear search", add: @escaping () -> Void,
       @ViewBuilder field: () -> Field) {
    self._query = query; self.canAdd = canAdd; self.addLabel = addLabel
    self.addID = addID; self.clearLabel = clearLabel; self.add = add
    self.field = field()
  }

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        .accessibilityHidden(true)
      field
      if canAdd {
        Button(action: add) {
          Image(systemName: "plus").font(.body.weight(.bold)).foregroundStyle(.white)
            .frame(width: 34, height: 34).background(pine, in: RoundedRectangle(cornerRadius: 10))
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(addLabel).accessibilityIdentifier(addID)
      } else if !query.isEmpty {
        Button { query = "" } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(clearLabel)
      }
    }
    .padding(.horizontal, 12).frame(minHeight: 46)
    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
  }
}
