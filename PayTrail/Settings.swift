import SwiftUI
import UniformTypeIdentifiers

struct LocalFile: FileDocument {
  static var readableContentTypes: [UTType] { [.json, .pdf] }
  var data: Data
  init(_ data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

struct PaymentRoutePicker: View {
  @Binding var route: String

  var body: some View {
    let method = paymentMethod(for: route)
    LabeledContent("Payment method") {
      Picker("Payment method", selection: Binding(
          get: { method },
          set: { if $0 != method { route = paymentRoute($0, .momo) } }
      )) {
        ForEach(methods, id: \.self) { name in
          Text(paymentLabel(name)).tag(name)
        }
      }
      .labelsHidden()
    }
    if method == "eKash" {
      LabeledContent("Pay from") {
          Picker("Pay from", selection: $route) {
          Text("MTN MoMo").tag(paymentRoute("eKash", .momo))
        Text("Bank of Kigali").tag(bkEKash)
        }.labelsHidden()
      }
    }
  }
}

struct SettingsPage: View {
  @EnvironmentObject var store: Store
  @State var file = LocalFile(Data())
  @State var filename = ""
  @State var exporting = false
  @State var importing = false
  @State var clearing = false
  @State var preview: Ledger?

  func export(_ name: String, _ data: Data) {
    filename = name
    file = LocalFile(data)
    exporting = true
  }
  var body: some View {
    Form {
      Section("Payment templates") {
        ForEach(Ledger.templateRoutes, id: \.self) { route in
          NavigationLink {
            PaymentTemplates(route: route)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(paymentLabel(route)).font(.headline)
              let option = store.book.defaultTemplate(route)
              Text(verbatim: Ledger.prefix(for: route) + " · " + (option?.title ?? "Set up"))
                .font(.subheadline).foregroundStyle(.secondary)
              if store.book.templatesForPayment(route).contains(where: { $0.suggestedRoute != nil }) {
                Label("Review payment method", systemImage: "exclamationmark.triangle").font(.caption)
              }
            }
          }.accessibilityIdentifier("templates." + route)
        }
      }
      Section("Tracked accounts") {
        ForEach(BalanceSource.allCases, id: \.self) { provider in
          let known = store.book.suffixes(provider)
          if known.count > 1 {
            Picker(
              provider.rawValue,
              selection: Binding(
                get: { store.book.trackedSuffix(provider) ?? "" },
                set: { newValue in
                  guard known.contains(newValue) else { return }
                  var next = store.book
                  var map = next.trackedSuffixes ?? [:]
                  map[provider.rawValue] = newValue
                  next.trackedSuffixes = map
                  _ = store.save(next)
                })
            ) {
              Text("Choose").tag("")
              ForEach(known, id: \.self) { suffix in Text("•••• " + suffix).tag(suffix) }
            }
          } else {
            LabeledContent(
              provider.rawValue,
              value: store.book.trackedSuffix(provider).map { "•••• " + $0 } ?? "One account")
          }
        }
        Text(
          "Track one account per institution. Only paste receipts for that account. Receipts without digits are included automatically. Other numbered accounts stay in your backup."
        ).font(.footnote)
      }
      Section("Backup and restore") {
        Text(
          "Records stay on this device. No account or analytics. Back up before removing or reinstalling the app. Exports are unencrypted and JSON includes receipt images."
        )
        Button("Save JSON backup") {
          do { export("PayTrail.json", try JSONEncoder().encode(store.book)) } catch {
            store.error = error.localizedDescription
          }
        }
        Button("Import JSON backup") { importing = true }
        Button("Clear all data", role: .destructive) { clearing = true }
      }
    }.navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .fileExporter(
        isPresented: $exporting, document: file,
        contentType: .json,
        defaultFilename: filename
      ) { result in
        file = LocalFile(Data())
        if case .failure(let error) = result { store.error = error.localizedDescription }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
        do {
          let url = try result.get()
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          let next = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: url))
          guard next.valid else { throw CocoaError(.fileReadCorruptFile) }
          preview = next
        } catch { store.error = error.localizedDescription }
      }
      .confirmationDialog(
        "Replace all local records and templates with \(preview?.entries.count ?? 0) transactions and \(preview?.groups.count ?? 0) categories including subcategories?",
        isPresented: Binding(get: { preview != nil }, set: { _ in preview = nil }),
        titleVisibility: .visible, presenting: preview
      ) { next in
        Button("Replace everything", role: .destructive) {
          if store.save(next) {
            store.resetID = UUID()
          }
        }
      }
      .confirmationDialog(
        "Erase transactions, receipts, templates and custom categories?", isPresented: $clearing,
        titleVisibility: .visible
      ) {
        Button("Erase and reset", role: .destructive) {
          if store.save(Ledger()) {
            store.resetID = UUID()
          }
        }
      }
  }
}

struct PaymentTemplates: View {
  @EnvironmentObject var store: Store
  let route: String
  @State private var pattern = ""
  @FocusState private var editingTemplate: Bool
  @State private var saved = false

  var body: some View {
    let current = store.book.defaultTemplate(route)
    let options = store.book.templatesForPayment(route)
    Form {
      if !options.isEmpty {
        Section {
          ForEach(options, id: \.key) { option in
            VStack(alignment: .leading, spacing: 6) {
              if option.key != route {
                NavigationLink(option.title) { TemplateForm(value: option) }
              } else {
                Text(option.title).bold()
              }
              Text(verbatim: option.pattern).font(.caption.monospaced())
              if let suggested = option.suggestedRoute {
                Text("Check this code. Its prefix matches " + paymentLabel(suggested) + ".")
                  .font(.footnote).foregroundStyle(.orange)
              }
              if current?.key == option.key {
                Label("Quick Pay default", systemImage: "checkmark.circle.fill").foregroundStyle(brandAccent)
              } else {
                Button("Make default") {
                  var book = store.book
                  book.prefer(option)
                  _ = store.save(book)
                }.buttonStyle(.bordered)
              }
            }
          }
        } footer: {
          Text("Quick Pay uses the default. Category pins leave your payment method and template unchanged.")
        }
      }
      if current == nil || options.contains(where: { $0.key == route }) || store.book.templates[route] != nil {
        Section(current == nil ? "Set up" : "Edit " + paymentLabel(route)) {
          Text(verbatim: "Provider prefix " + Ledger.prefix(for: route)).font(.footnote)
          if route == bkEKash {
            BKTemplatePicker(pattern: $pattern)
          } else {
            TextField("Verified provider template", text: $pattern).textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .accessibilityIdentifier("template")
              .focused($editingTemplate)
              .submitLabel(.done)
              .onSubmit { editingTemplate = false }
            Text(
              "Start with *182* and use numeric menu steps, {amount} and {recipient} once each. Verify on your SIM first. Never include a PIN. Clear the field to disable."
            ).font(.footnote)
          }
          Button(saved ? "Saved" : "Save template") {
            editingTemplate = false
            if !pattern.clean.isEmpty && !Ledger.verifiedTemplate(pattern.clean, route: route) {
              store.error = "Check the code for the selected provider."
              return
            }
            var b = store.book
            b.templates[route] = pattern.clean.isEmpty ? nil : pattern.clean
            saved = store.save(b)
          }
          .accessibilityIdentifier("saveTemplate")
        }
      }
      Section {
        NavigationLink {
          TemplateForm(value: NamedTemplate(route: route, pattern: route == bkEKash ? store.book.bkPattern : ""))
        } label: {
          Label("Add alternative", systemImage: "plus.circle")
        }
      }
    }.navigationTitle(paymentLabel(route))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if editingTemplate {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { editingTemplate = false }.bold()
          }
        }
      }
      .onDisappear { editingTemplate = false }
      .onChange(of: route, initial: true) {
        editingTemplate = false
        pattern = route == bkEKash ? store.book.bkPattern : store.book.templates[route] ?? ""
        saved = false
      }
      .onChange(of: pattern) { saved = false }
  }
}

struct TemplateForm: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var value: NamedTemplate
  @State private var deleting = false
  @State private var issue = ""
  var body: some View {
    let existing = store.book.extraTemplates?.contains { $0.id == value.id } == true
    Form {
      Section("Payment template") {
        TextField("Name", text: $value.name)
        PaymentRoutePicker(route: $value.route)
        .onChange(of: value.route) { previous, current in
          if current == bkEKash { value.pattern = bkShortcut }
          else if previous == bkEKash { value.pattern = "" }
          issue = ""
        }
        if value.route == bkEKash {
          BKTemplatePicker(pattern: $value.pattern)
        } else {
          if value.route == "MTN MoMo" {
            Text("Phone numbers only. For a bank account, choose eKash · MTN MoMo.")
              .font(.footnote)
          }
          if let suggested = value.suggestedRoute {
            Button("Use " + paymentLabel(suggested)) { value.route = suggested }
          }
          TextField("Verified *182* code", text: $value.pattern, axis: .vertical)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          Text(
            "Include {recipient} and {amount} once each. Never include a PIN. Verify the menu on your SIM first."
          ).font(.footnote)
        }
        if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        Button("Save template") {
          var book = store.book
          value.name = value.name.clean
          value.pattern = value.pattern.clean
          book.updateTemplate(value)
          guard book.valid else {
            issue = "Use a unique name up to 40 characters and a valid code for this provider."
            return
          }
          if store.save(book) { dismiss() }
        }
      }
      if existing { Button("Delete template", role: .destructive) { deleting = true } }
    }.navigationTitle(existing ? "Edit template" : "Add template")
      .navigationBarTitleDisplayMode(.inline)
      .confirmationDialog("Remove this template?", isPresented: $deleting) {
        Button("Delete", role: .destructive) {
          var book = store.book
          book.extraTemplates?.removeAll { $0.id == value.id }
          if store.save(book) { dismiss() }
        }
      }
  }
}

private struct BKTemplatePicker: View {
  @Binding var pattern: String
  var body: some View {
    Picker("Verified BK code", selection: $pattern) {
      Text("eKash shortcut").tag(bkShortcut)
      Text("Bank menu").tag(bkMenu)
    }
    Text(verbatim: pattern).font(.footnote.monospaced())
    Text(pattern == bkMenu
      ? "Enter the PIN, recipient and amount in the BK menu."
      : "Quick Pay asks for your PIN each time. The iOS Call prompt may show it.")
      .font(.footnote)
  }
}
