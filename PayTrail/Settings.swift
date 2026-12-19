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

struct SettingsPage: View {
  @EnvironmentObject var store: Store
  @State var method = "MTN MoMo"
  @AppStorage("sendingLine") private var sendingLine = ""
  @State private var lineInput = ""
  private var route: String { paymentRoute(method, .momo) }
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
        Picker("Method", selection: $method) { ForEach(methods, id: \.self) { Text($0) } }
        if method == "eKash" { LabeledContent("Pay from", value: "MTN MoMo") }
        TextField("Verified provider template", text: $pattern).textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("template")
          .focused($editingTemplate)
          .submitLabel(.done)
          .onSubmit { editingTemplate = false }
        Text(
          "Start with *182* and use numeric menu steps, {amount} and {recipient} once each. Verify on your SIM first. Never include a PIN. Clear the field to disable."
        ).font(.footnote)
        Button(saved ? "Saved" : "Save template") {
          editingTemplate = false
          if !pattern.clean.isEmpty && !Ledger.momoTemplate(pattern.clean) {
            store.error = "Use an MTN *182* template with {recipient} and {amount} once each."
            return
          }
          var b = store.book
          b.templates[route] = pattern.clean.isEmpty ? nil : pattern.clean
          saved = store.save(b)
        }
        .accessibilityIdentifier("saveTemplate")
      }
      Section("MoMo sending line") {
        if sendingLine.isEmpty {
          TextField("Your MoMo number", text: $lineInput).keyboardType(.phonePad)
          Button("Set sending line") {
            if let number = recipientNumber(lineInput, method: "MTN MoMo") {
              sendingLine = String(number.suffix(4))
              lineInput = ""
            }
          }.disabled(recipientNumber(lineInput, method: "MTN MoMo") == nil)
        } else {
          LabeledContent("MTN MoMo", value: "•••• " + String(sendingLine.suffix(4)))
          Button("Remove sending line", role: .destructive) { sendingLine = "" }
        }
        Text(
          "Use this SIM in Phone. iOS chooses the outgoing line. PayTrail cannot verify it. BK transactions are imported by SMS only."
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
        pattern = store.book.templates[route] ?? ""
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
            pattern = next.templates[route] ?? ""
          }
        }
      }
      .confirmationDialog(
        "Erase transactions, receipts, templates and custom categories?", isPresented: $clearing,
        titleVisibility: .visible
      ) {
        Button("Erase and reset", role: .destructive) {
          if store.save(Ledger()) {
            sendingLine = ""
            lineInput = ""
            store.resetID = UUID()
            pattern = ""
          }
        }
      }
  }
}
