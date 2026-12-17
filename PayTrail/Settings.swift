import SwiftUI
import UniformTypeIdentifiers

struct BackupFile: FileDocument {
  static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
  var data: Data
  init(_ data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

struct SettingsPage: View {
  @EnvironmentObject var store: Store
  @AppStorage("tryPhone") private var enabled = false
  @State var method = methods[0]
  @State var pattern = ""
  @State var file = BackupFile(Data())
  @State var filename = ""
  @State var exporting = false
  @State var importing = false
  @State var clearing = false
  @State var preview: Ledger?
  @State var saved = false

  func export(_ name: String, _ data: Data) {
    filename = name
    file = BackupFile(data)
    exporting = true
  }
  var body: some View {
    Form {
      Section("USSD templates") {
        Picker("Method", selection: $method) { ForEach(methods, id: \.self) { Text($0) } }
        TextField("Verified provider template", text: $pattern).textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Text(
          "Use * and # with numeric menu steps, {amount} and optionally {recipient}. Verify on your SIM first. Never include a PIN. Clear the field to disable."
        ).font(.footnote)
        Button(saved ? "Saved" : "Save template") {
          var b = store.book
          b.templates[method] = pattern.clean.isEmpty ? nil : pattern.clean
          saved = store.save(b)
        }
      }
      Section("Experimental") {
        Toggle("Show Try in Phone", isOn: $enabled)
        Text(
          "Offer a confirmed handoff for configured codes. iOS may block USSD links or open Phone without dialing. Use Copy code if needed."
        ).font(.footnote)
      }
      Section("Local data") {
        Text(
          "Records stay on this device. No account or analytics. Back up before removing or reinstalling the app. Exports are unencrypted and JSON includes receipt images."
        )
        Button("Export JSON backup") {
          do { export("PayTrail.json", try JSONEncoder().encode(store.book)) } catch {
            store.error = error.localizedDescription
          }
        }
        Button("Export transactions CSV") {
          export("Transactions.csv", Data(store.book.csv(categories: false).utf8))
        }
        Button("Export categories CSV") {
          export("Categories.csv", Data(store.book.csv(categories: true).utf8))
        }
        Button("Import JSON backup") { importing = true }
        Button("Clear all data", role: .destructive) { clearing = true }
      }
    }.navigationTitle("Settings")
      .onChange(of: method, initial: true) {
        pattern = store.book.templates[method] ?? ""
        saved = false
      }
      .onChange(of: pattern) { saved = false }
      .fileExporter(
        isPresented: $exporting, document: file,
        contentType: filename.hasSuffix(".json") ? .json : .commaSeparatedText,
        defaultFilename: filename
      ) { result in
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
          if store.save(next) { pattern = next.templates[method] ?? "" }
        }
      }
      .confirmationDialog(
        "Erase transactions, receipts, templates and custom categories?", isPresented: $clearing,
        titleVisibility: .visible
      ) {
        Button("Erase and reset", role: .destructive) {
          if store.save(Ledger()) {
            pattern = ""
            enabled = false
          }
        }
      }
  }
}
