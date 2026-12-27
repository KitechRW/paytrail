import SwiftUI

// Only one contextual panel is open within a Personal details card.
enum PersonalDetailPanel: Equatable { case category, subcategory, tags }

func panelBinding(_ selection: Binding<PersonalDetailPanel?>, _ panel: PersonalDetailPanel) -> Binding<Bool> {
  Binding(get: { selection.wrappedValue == panel }, set: { open in
    if open { selection.wrappedValue = panel }
    else if selection.wrappedValue == panel { selection.wrappedValue = nil }
  })
}

/// Personal-only contextual category selection. Search and browse use the same
/// catalog, so the inline add action is shown only when there is no match.
struct PersonalCategoryPicker: View {
  @EnvironmentObject private var store: Store
  let parent: UUID?
  let selected: UUID?
  @Binding var expanded: Bool
  var allowsNone = false
  var allowsArchivedSelection = false
  var allowsPinning = false
  let choose: (Grouping?) -> Void

  @State private var query = ""
  @State private var browsing = false
  @State private var editing: Grouping?
  @FocusState private var searching: Bool

  private var title: String { parent == nil ? "Category" : "Subcategory" }
  private var key: String { parent == nil ? "category" : "subcategory" }
  private var options: [Grouping] { store.book.options(parent) }
  private var matches: [Grouping] { store.book.categoryMatches(parent: parent, query: query) }
  private var activeParent: Bool {
    parent == nil || store.book.options().contains(where: { $0.id == parent && !$0.archived })
  }
  private var canAdd: Bool { activeParent && !query.clean.isEmpty && matches.isEmpty }
  private var visible: [Grouping] {
    if !query.clean.isEmpty { return matches }
    if browsing { return options }
    var recent = store.book.recentCategories(parent: parent)
    if let current = options.first(where: { $0.id == selected }),
       !recent.contains(where: { $0.id == current.id }) {
      recent.insert(current, at: 0)
    }
    return recent
  }

  private var selectionLabel: String {
    options.first(where: { $0.id == selected })?.name ?? (allowsNone ? "None" : "Choose")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      selectionHeader
      if expanded {
        searchBar
        selectionResults
      }
    }
    .onChange(of: expanded) { _, open in
      if !open { searching = false; query = ""; browsing = false }
    }
    .sheet(item: $editing, onDismiss: validateSelection) { group in
      NavigationStack {
        GroupForm(group: group) { _ in }
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Cancel") { editing = nil }
            }
          }
      }
    }
  }

  private var selectionHeader: some View {
    HStack(spacing: 5) {
      Button {
        searching = false
        withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
      } label: {
        HStack(spacing: 10) {
          Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
          Spacer(minLength: 6)
          Text(selectionLabel).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
          Image(systemName: expanded ? "chevron.up" : "chevron.down")
            .font(.caption.weight(.semibold)).foregroundStyle(brandAccent)
        }.frame(minHeight: 44).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .accessibilityLabel(title + ", " + selectionLabel)
        .accessibilityIdentifier("personal.\(key).toggle")
      if !expanded && allowsPinning && activeParent,
         let group = options.first(where: { $0.id == selected && !$0.archived }) {
        PersonalCategoryPinButton(group: group, identifier: "personal.\(key).pin.\(group.id.uuidString)") {
          searching = false
        }
      }
    }
  }

  private var searchBar: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("Search \(title.lowercased())", text: $query)
        .textInputAutocapitalization(.words).autocorrectionDisabled()
        .focused($searching).submitLabel(.done)
        .onSubmit { searching = false }
        .accessibilityIdentifier("personal.\(key).search")
      if canAdd {
        Button(action: add) {
          Image(systemName: "plus.circle.fill").font(.title2.weight(.semibold))
            .foregroundStyle(brandAccent).frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("Add \(query.clean)")
          .accessibilityIdentifier("personal.\(key).inlineAdd")
      } else if !query.isEmpty {
        Button { query = "" } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("Clear \(title.lowercased()) search")
      }
    }
    .padding(.horizontal, 12).frame(minHeight: 44)
    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
  }

  private var selectionResults: some View {
    VStack(alignment: .leading, spacing: 6) {
      if query.clean.isEmpty {
        HStack {
          Text(browsing ? "All \(parent == nil ? "categories" : "subcategories")" : "Recent")
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          Spacer()
          Button(browsing ? "Show recent" : "Browse all") {
            searching = false
            browsing.toggle()
          }.font(.caption.weight(.semibold)).buttonStyle(.plain).foregroundStyle(brandAccent)
            .frame(minHeight: 36)
            .accessibilityIdentifier("personal.\(key).browse")
        }
        if allowsNone && selected != nil {
          Button { select(nil) } label: {
            Label("No subcategory", systemImage: "minus.circle")
              .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
              .frame(minHeight: 36)
          }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
      }
      if canAdd {
        Text("No match. Tap + to create it.").font(.caption).foregroundStyle(.secondary)
      } else if !query.clean.isEmpty && visible.isEmpty {
        Text("No active matches.").font(.caption).foregroundStyle(.secondary)
      } else if query.clean.isEmpty && visible.isEmpty {
        Text(browsing ? "No \(title.lowercased()) yet. Search a name to add one." : "No recent choices. Search or browse all.")
          .font(.caption).foregroundStyle(.secondary)
      }
      ForEach(Array(visible.prefix(query.clean.isEmpty ? visible.count : 8))) { group in
        row(group)
      }
      if !query.clean.isEmpty && visible.count > 8 {
        Text("Refine your search to see more matches.").font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private func row(_ group: Grouping) -> some View {
    let isSelected = selected == group.id
    return HStack(spacing: 8) {
      Button { select(group) } label: {
        HStack {
          Text(group.name).font(.subheadline.weight(isSelected ? .semibold : .regular))
            .foregroundStyle(group.archived ? Color.secondary : Color.primary)
          if group.archived {
            Text("Archived").font(.caption2).foregroundStyle(.secondary)
          }
          Spacer()
          if isSelected {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(brandAccent)
          }
        }.frame(minHeight: 42).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .disabled(group.archived && !(allowsArchivedSelection && isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("personal.\(key).choice.\(group.id.uuidString)")
      if allowsPinning && activeParent && !group.archived {
        PersonalCategoryPinButton(group: group, identifier: "personal.\(key).pin.\(group.id.uuidString)") {
          searching = false
        }
      }
      if browsing || !query.clean.isEmpty {
        Button {
          searching = false
          editing = group
        } label: {
          Image(systemName: "pencil.circle").font(.body).foregroundStyle(brandAccent)
            .frame(width: 44, height: 42)
        }.buttonStyle(.plain).accessibilityLabel("Edit \(group.name)")
      }
    }
  }

  private func select(_ group: Grouping?) {
    searching = false
    query = ""
    browsing = false
    expanded = false
    choose(group)
  }

  private func add() {
    guard canAdd else { return }
    var next = store.book
    guard let group = next.createCategory(query, parent: parent), store.save(next) else { return }
    select(group)
  }

  private func validateSelection() {
    guard let selected else { return }
    if !options.contains(where: { $0.id == selected && (allowsArchivedSelection || !$0.archived) }) {
      choose(nil)
    }
  }
}

/// Separate hit target so changing a pin never selects a payment category.
struct PersonalCategoryPinButton: View {
  @EnvironmentObject private var store: Store
  let group: Grouping
  let identifier: String
  var beforeChange: () -> Void = {}

  private var pinned: Bool { store.book.pinnedCategories.contains(group.id) }

  var body: some View {
    Button {
      beforeChange()
      var next = store.book
      guard next.groups.contains(where: { $0.id == group.id && !$0.archived }) else { return }
      next.toggleCategoryPin(group.id)
      _ = store.save(next)
    } label: {
      Image(systemName: pinned ? "pin.fill" : "pin")
        .font(.body.weight(.medium))
        .foregroundStyle(pinned ? brandAccent : Color.secondary)
        .frame(width: 30, height: 30)
        .background(pinned ? brandAccent.opacity(0.12) : Color.clear, in: Circle())
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel((pinned ? "Unpin " : "Pin ") + group.name)
      .accessibilityIdentifier(identifier)
  }
}
