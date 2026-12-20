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
          Text(name == "MTN MoMo" ? "MTN MoMo Transfer" : name).tag(name)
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
  @State var route = "MTN MoMo"
  @State var pattern = ""
  @State var file = LocalFile(Data())
  @State var filename = ""
  @State var exporting = false
  @State var importing = false
  @State var clearing = false
  @State var preview: Ledger?
  @FocusState private var editingTemplate: Bool
  @State var saved = false

  func export(_ name: String, _ data: Data) {
    filename = name
    file = LocalFile(data)
    exporting = true
  }
  var body: some View {
    Form {
      Section("USSD templates") {
        PaymentRoutePicker(route: $route)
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
      Section("Additional templates") {
        ForEach(store.book.extraTemplates ?? []) { template in
          NavigationLink {
            TemplateForm(value: template)
          } label: {
            LabeledContent(template.name, value: template.route)
          }
        }
        NavigationLink {
          TemplateForm(value: NamedTemplate(route: route, pattern: route == bkEKash ? store.book.bkPattern : ""))
        } label: {
          Label("Add template", systemImage: "plus.circle")
        }
        Text("Quick Pay uses *182* for MTN and *334* for BK eKash. Never save a personal PIN.").font(.footnote)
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
            pattern = route == bkEKash ? next.bkPattern : next.templates[route] ?? ""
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
            pattern = route == bkEKash ? bkShortcut : ""
          }
        }
      }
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
          var list = book.extraTemplates ?? []
          list.removeAll { $0.id == value.id }
          list.append(value)
          book.extraTemplates = list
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
