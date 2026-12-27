import SwiftUI

/// Tags are unobtrusive, reusable labels attached only when the record is saved.
struct PersonalTagPicker: View {
  @EnvironmentObject private var store: Store
  @Binding var tags: [String]
  @Binding var expanded: Bool
  @State private var browsing = false
  @State private var query = ""
  @FocusState private var searching: Bool

  private var available: [String] {
    Set(store.book.availableTags + tags).sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    }
  }
  private var term: String { query.clean.hasPrefix("#") ? String(query.clean.dropFirst()) : query.clean }
  private var matches: [String] {
    let search = PersonalTag.normalized(query) ?? term
    return available.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
  }
  private var canAdd: Bool {
    !term.isEmpty && matches.isEmpty && PersonalTag.normalized(query) != nil &&
      tags.count < PersonalTag.maxCount
  }
  private var visible: [String] {
    if !term.isEmpty { return Array(matches.prefix(8)) }
    if browsing { return available }
    return Array(store.book.recentTags.prefix(5))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        searching = false
        withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
      } label: {
        HStack {
          Label("Tags", systemImage: "tag")
            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
          Spacer()
          Text(tags.isEmpty ? "Optional" : "\(tags.count) selected")
            .font(.caption).foregroundStyle(.secondary)
          Image(systemName: expanded ? "chevron.up" : "plus.circle")
            .font(.body.weight(.semibold)).foregroundStyle(brandAccent)
        }.frame(minHeight: 40).contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityIdentifier("personal.tags.toggle")
      if !tags.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(tags, id: \.self) { tag in
              Button {
                tags.removeAll { $0 == tag }
              } label: {
                HStack(spacing: 5) {
                  Text("#" + tag).font(.caption.weight(.medium)).lineLimit(1)
                  Image(systemName: "xmark.circle.fill").font(.caption2)
                }.foregroundStyle(brandAccent).padding(.horizontal, 10)
                  .frame(minHeight: 36)
                  .background(brandAccent.opacity(0.11), in: Capsule())
              }.buttonStyle(.plain).accessibilityLabel("Remove tag " + tag)
            }
          }
        }
      }
      if expanded {
        searchBar
        if tags.count >= PersonalTag.maxCount {
          Text("Up to \(PersonalTag.maxCount) tags per transaction.")
            .font(.caption).foregroundStyle(.secondary)
        } else if canAdd {
          Text("No match. Tap + to add this tag.").font(.caption).foregroundStyle(.secondary)
        } else if !term.isEmpty && matches.isEmpty {
          Text("Use up to 32 letters, numbers, hyphens or underscores.")
            .font(.caption).foregroundStyle(.secondary)
        }
        if term.isEmpty {
          HStack {
            Text(browsing ? "All tags" : "Recent")
              .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            Button(browsing ? "Show recent" : "Browse all") {
              searching = false
              browsing.toggle()
            }.buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(brandAccent)
              .frame(minHeight: 36)
          }
        }
        ForEach(visible, id: \.self) { tag in
          tagRow(tag)
        }
        if term.isEmpty && visible.isEmpty {
          Text("Search a name to create your first tag.")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .onChange(of: expanded) { _, open in
      if !open { searching = false; query = ""; browsing = false }
    }
  }

  private var searchBar: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("Search or add tags", text: $query)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .focused($searching).submitLabel(.done)
        .onSubmit { searching = false }
        .accessibilityIdentifier("personal.tags.search")
      if canAdd {
        Button {
          if let tag = PersonalTag.normalized(query) { select(tag) }
        } label: {
          Image(systemName: "plus.circle.fill").font(.title2.weight(.semibold))
            .frame(width: 44, height: 44).foregroundStyle(brandAccent)
        }.buttonStyle(.plain).accessibilityLabel("Add tag")
          .accessibilityIdentifier("personal.tags.inlineAdd")
      } else if !query.isEmpty {
        Button { query = "" } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("Clear tag search")
      }
    }
    .padding(.horizontal, 12).frame(minHeight: 44)
    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
  }

  private func tagRow(_ tag: String) -> some View {
    let selected = tags.contains(tag)
    return Button { 
      if selected { tags.removeAll { $0 == tag } }
      else { select(tag) }
    } label: {
      HStack {
        Text("#" + tag).font(.subheadline)
        Spacer()
        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
          .foregroundStyle(brandAccent)
      }.frame(minHeight: 42).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .disabled(!selected && tags.count >= PersonalTag.maxCount)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func select(_ tag: String) {
    guard tags.count < PersonalTag.maxCount, !tags.contains(tag),
      PersonalTag.normalized(tag) == tag else { return }
    tags.append(tag)
    query = ""
    searching = false
  }
}
