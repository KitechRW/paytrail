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

private struct PersonalRestorePreview: Identifiable {
  let id = UUID()
  let book: Ledger
}

// A common restore confirmation for both workspace-specific backup formats.
struct WorkspaceBackupReview<Summary: View, Current: View>: View {
  @Environment(\.dismiss) private var dismiss
  let workspace: String
  let summary: Summary
  let current: Current
  @Binding var replacing: Bool
  let replace: () -> Void
  @State private var confirm = false
  private var otherWorkspace: String { workspace == "Personal" ? "Business" : "Personal" }

  init(workspace: String, replacing: Binding<Bool>, @ViewBuilder summary: () -> Summary,
       @ViewBuilder current: () -> Current, replace: @escaping () -> Void) {
    self.workspace = workspace; self._replacing = replacing
    self.summary = summary(); self.current = current(); self.replace = replace
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Backup") { summary }
        Section("Replace local \(workspace) records") {
          current
          Text("Restoring replaces the entire \(workspace) workspace. \(otherWorkspace) records are unchanged.")
            .font(.footnote).foregroundStyle(.secondary)
          Button("Replace \(workspace) records", role: .destructive) { confirm = true }
            .disabled(replacing).accessibilityIdentifier(workspace.lowercased() + ".backup.replace")
        }
      }
      .navigationTitle("Review \(workspace) backup").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() }.disabled(replacing) } }
      .confirmationDialog("Replace all \(workspace) data with this backup?", isPresented: $confirm, titleVisibility: .visible) {
        Button("Replace \(workspace) data", role: .destructive, action: replace)
        Button("Cancel", role: .cancel) {}
      }
    }.interactiveDismissDisabled(replacing)
  }
}

struct SettingsPage: View {
  @EnvironmentObject var store: Store
  @AppStorage("paytrailWorkspace") private var workspace = "Personal"
  @State var file = LocalFile(Data())
  @State var filename = ""
  @State var exporting = false
  @State var importing = false
  @State var clearing = false
  @State private var preview: PersonalRestorePreview?

  @State private var password = ""
  @State private var repeatPassword = ""
  @State private var encrypted: ProtectedBackup?
  @State private var busy = false

  private func restore(_ data: Data) throws {
    let next = try JSONDecoder().decode(Ledger.self, from: data)
    guard next.valid else { throw CocoaError(.fileReadCorruptFile) }
    // Old encrypted or plaintext backups get the same conservative migration.
    var restored = next.migratingStarterCategories() ?? next
    restored.reconcileBKToMomoTransfers()
    preview = PersonalRestorePreview(book: restored)
  }

  private func processBackup() {
    guard !busy else { return }
    let secret = password
    let input = encrypted
    busy = true
    Task {
      defer { busy = false; password = ""; repeatPassword = "" }
      guard await authorize(input == nil ? "Protect your backup" : "Open this backup") else {
        store.error = "Device authentication required."
        return
      }
      do {
        if let input {
          let data = try await Task.detached { try input.open(secret) }.value
          try restore(data)
          encrypted = nil
        } else {
          let book = store.book
          let data = try await Task.detached {
            try ProtectedBackup.seal(JSONEncoder().encode(book), password: secret)
          }.value
          export("PayTrail-Personal-encrypted.json", data)
        }
      } catch {
        store.error = input == nil ? "Could not create the backup." : "Check the password and backup file. Your records are unchanged."
      }
    }
  }

  func export(_ name: String, _ data: Data) {
    filename = name
    file = LocalFile(data)
    exporting = true
  }
  var body: some View {
    Form {
      Section("Workspace") {
        Picker("Using PayTrail for", selection: $workspace) {
          Text("Personal").tag("Personal")
          Text("Business").tag("Business")
        }.accessibilityIdentifier("workspace.switch")
      }
      PrivacySettings()
      Section("Exchange rate") {
        NavigationLink {
          ExchangeRateSettings(rate: store.book.exchangeRate)
        } label: {
          LabeledContent("1 USD", value: money(store.book.exchangeRate))
        }
      }
      Section("MoMo templates") {
        ForEach(Ledger.templateRoutes.filter { $0 != bkEKash }, id: \.self) { route in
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
      Section {
        NavigationLink {
          PaymentTemplates(route: bkEKash)
        } label: {
          let option = store.book.defaultTemplate(bkEKash)
          LabeledContent(option.map { store.book.quickTitle($0) } ?? "Bank of Kigali",
                         value: store.book.showsBK ? "On" : "Off")
        }.accessibilityIdentifier("templates." + bkEKash)
        ForEach(store.book.paymentShortcuts ?? []) { item in
          NavigationLink {
            ShortcutSettings(item: item)
          } label: {
            LabeledContent(item.name, value: item.enabled ? "On" : "Off")
          }
        }
        NavigationLink {
          ShortcutSettings(item: PaymentShortcut())
        } label: {
          Label("Add shortcut", systemImage: "plus.circle")
        }
      } header: {
        Text("Custom payment shortcuts")
      } footer: {
        Text("MoMo is the default. Enabled shortcuts appear under Pay with. SMS imports and balances stay active when shortcuts are off.")
      }
      Section("Messages") {
        NavigationLink("SMS imports") { SMSImports() }
      }
      Section("Tracked accounts") {
        NavigationLink("My eKash recipients") { OwnEKashSettings() }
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
        Text("Encrypted Personal backups include transactions, receipt images, categories, tags and payment templates. Business data is separate. Older Personal backups can still be imported.")
          .font(.footnote).foregroundStyle(.secondary)
        SecureField("Backup password", text: $password)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        if encrypted == nil {
          SecureField("Repeat password", text: $repeatPassword)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          Text("Use at least 12 characters. PayTrail cannot recover your backup password.")
            .font(.caption).foregroundStyle(.secondary)
          Button("Save encrypted Personal backup") { processBackup() }
            .disabled(password.count < 12 || password != repeatPassword)
            .accessibilityIdentifier("personal.backup.export")
          Button("Import Personal backup") { importing = true }
            .accessibilityIdentifier("personal.backup.import")
        } else {
          Button("Unlock Personal backup") { processBackup() }.disabled(password.isEmpty)
          Button("Cancel import") { encrypted = nil; password = ""; repeatPassword = "" }
        }
        if busy { ProgressView() }
        Button("Clear Personal data", role: .destructive) { clearing = true }
          .accessibilityIdentifier("personal.backup.clear")
      }.disabled(busy)
    }.navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .onDisappear { password = ""; repeatPassword = ""; encrypted = nil }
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
          let data = try Data(contentsOf: url)
          password = ""
          repeatPassword = ""
          if let protected = try? JSONDecoder().decode(ProtectedBackup.self, from: data) {
            guard !protected.isBusiness else {
              store.error = "This is a Business backup. Import it from Business Settings."
              return
            }
            encrypted = protected
          } else { try restore(data) }
        } catch { store.error = error.localizedDescription }
      }
      .sheet(item: $preview) { candidate in
        WorkspaceBackupReview(workspace: "Personal", replacing: $busy) {
          LabeledContent("Transactions", value: String(candidate.book.entries.count))
          LabeledContent("Receipt images", value: String(candidate.book.entries.filter { $0.receipt != nil }.count))
          LabeledContent("Categories and subcategories", value: String(candidate.book.groups.count))
          LabeledContent("Custom payment shortcuts", value: String((candidate.book.paymentShortcuts ?? []).count))
          LabeledContent("Pinned categories", value: String(candidate.book.pinnedCategories.count))
        } current: {
          LabeledContent("Current transactions", value: String(store.book.entries.count))
          LabeledContent("Current categories", value: String(store.book.groups.count))
        } replace: {
          guard !busy else { return }
          busy = true
          Task { @MainActor in
            defer { busy = false; preview = nil }
            guard await authorize("Replace Personal records") else {
              store.error = "Device authentication required. Personal records are unchanged."
              return
            }
            if store.save(candidate.book) { store.resetID = UUID() }
          }
        }
      }
      .confirmationDialog("Erase all Personal records?", isPresented: $clearing, titleVisibility: .visible) {
        Button("Erase and reset Personal", role: .destructive) {
          guard !busy else { return }
          busy = true
          Task { @MainActor in
            defer { busy = false }
            guard await authorize("Erase Personal records") else {
              store.error = "Device authentication required. Personal records are unchanged."
              return
            }
            if store.save(Ledger()) {
              UserDefaults.standard.removeObject(forKey: "reviewEverySMS")
              MoneyInbox.shared.resetQueue()
              store.resetID = UUID()
            }
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("This removes Personal transactions, receipts, templates and custom categories. Business records are untouched. Export a backup first if you need these records.")
      }
  }
}

struct PaymentTemplates: View {
  @EnvironmentObject var store: Store
  let route: String
  @State private var shortcutName = ""
  @State private var pattern = ""
  @FocusState private var editingTemplate: Bool
  @State private var saved = false

  var body: some View {
    let current = store.book.defaultTemplate(route)
    let options = store.book.templatesForPayment(route)
    Form {
      if route == bkEKash {
        Section {
          Toggle("Show BK in Quick Pay", isOn: Binding(
            get: { store.book.showsBK },
            set: { enabled in
              var book = store.book
              book.bkQuickEnabled = enabled
              _ = store.save(book)
            }))
        } footer: {
          Text("Turning this off keeps your templates, receipts and reported balance.")
        }
      }
      if !options.isEmpty {
        Section {
          ForEach(options, id: \.key) { option in
            VStack(alignment: .leading, spacing: 6) {
              if option.key != route {
                NavigationLink(option.title) { TemplateForm(value: option) }
              } else {
                Text(store.book.quickTitle(option)).bold()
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
                  if route == bkEKash { book.bkQuickEnabled = store.book.showsBK }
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
            TextField("Shortcut name", text: $shortcutName).focused($editingTemplate)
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
            if route == bkEKash {
              let name = shortcutName.clean
              guard name.count <= 40, name.lowercased() != "momo",
                !(b.paymentShortcuts ?? []).contains(where: { $0.name.lowercased() == name.lowercased() })
              else {
                store.error = "Choose a unique shortcut name up to 40 characters."
                return
              }
              b.bkQuickName = name
              b.bkQuickEnabled = store.book.showsBK
            }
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
        shortcutName = store.book.bkQuickName ?? ""
        pattern = route == bkEKash ? store.book.bkPattern : store.book.templates[route] ?? ""
        saved = false
      }
      .onChange(of: pattern) { saved = false }
      .onChange(of: shortcutName) { saved = false }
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
          if current == bkEKash { value.pattern = bkMenu }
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
          if value.route == bkEKash { book.bkQuickEnabled = store.book.showsBK }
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

private struct ExchangeRateSettings: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) private var dismiss
  @State private var input: String

  init(rate: Int) { _input = State(initialValue: String(rate)) }

  var body: some View {
    Form {
      Section {
        HStack {
          Text("1 USD =")
          TextField("1500", text: $input)
            .keyboardType(.numberPad).multilineTextAlignment(.trailing)
          Text("RWF")
        }
        if let rate = Int(input), rate > 0 {
          Button("Save rate") {
            var next = store.book
            next.usdRate = rate
            if store.save(next) { dismiss() }
          }
        } else {
          Text("Enter a positive whole number.").font(.footnote)
        }
        Button("Use default (\(money(Ledger.defaultRate)))") { input = String(Ledger.defaultRate) }
      } footer: {
        Text("New USD transfers keep this rate. Estimates never change your bank’s reported balance or earlier transfers.")
      }
    }
    .navigationTitle("Exchange rate")
  }
}

private struct OwnEKashSettings: View {
  @EnvironmentObject private var store: Store
  @State private var input = ""
  @FocusState private var focused: Bool

  var body: some View {
    let ids = store.book.ownEKashIDs ?? []
    let number = recipientNumber(input, method: "eKash")
    Form {
      Section {
        TextField("Phone, bank account or eKash ID", text: $input)
          .keyboardType(.phonePad).focused($focused).privacySensitive()
        Button("Add my number") {
          guard let number else { return }
          var next = store.book
          next.ownEKashIDs = ids.union([number])
          if store.save(next) { input = ""; focused = false }
        }.disabled(number == nil || ids.contains(number ?? ""))
        if !input.isEmpty && number == nil { Text(recipientHint("eKash")).font(.footnote) }
        if let number, ids.contains(number) { Text("Already saved").font(.footnote) }
      } footer: {
        Text("Add only your own receiving numbers. New eKash payments to these numbers count only fees as spending. Other outgoing payments count as expenses. Saved numbers are included in backups.")
      }
      Section("My receiving numbers") {
        ForEach(ids.sorted(), id: \.self) { id in
          Text("•••• " + String(id.suffix(4))).privacySensitive()
            .swipeActions {
              Button("Remove", role: .destructive) {
                var next = store.book
                next.ownEKashIDs = ids.subtracting([id])
                store.save(next)
              }
            }
        }
      }
    }.navigationTitle("My eKash recipients").navigationBarTitleDisplayMode(.inline)
  }
}

private struct ShortcutSettings: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @State var item: PaymentShortcut
  @State private var deleting = false

  private var existing: Bool {
    store.book.paymentShortcuts?.contains { $0.id == item.id } == true
  }

  private var duplicate: Bool {
    let book = store.book
    let name = item.name.clean.lowercased()
    if let bk = book.defaultTemplate(bkEKash), book.quickTitle(bk).lowercased() == name { return true }
    return book.paymentShortcuts?.contains { $0.id != item.id && $0.name.lowercased() == name } == true
  }

  private func save(remove: Bool = false) {
    var book = store.book
    var shortcuts = book.paymentShortcuts ?? []
    shortcuts.removeAll { $0.id == item.id }
    if !remove { shortcuts.append(item) }
    book.paymentShortcuts = shortcuts
    if store.save(book) { dismiss() }
  }

  var body: some View {
    Form {
      Section {
        TextField("Shortcut name", text: $item.name)
        Picker("Funding account", selection: $item.source) {
          Text("Other").tag(nil as BalanceSource?)
          ForEach(BalanceSource.allCases, id: \.self) { source in
            Text(source.rawValue).tag(Optional(source))
          }
        }
        Toggle("Enable in Quick Pay", isOn: $item.enabled)
      } footer: {
        Text("Choose the account the money leaves. Other has no balance estimate or automatic SMS matching.")
      }
      Section {
        TextField("Verified USSD template", text: $item.pattern, axis: .vertical)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .font(.body.monospaced())
        HStack {
          Button("Recipient") { item.pattern += "{recipient}" }
          Spacer()
          Button("Amount") { item.pattern += "{amount}" }
          Spacer()
          Button("PIN") { item.pattern += "{pin}" }.disabled(item.pattern.contains("{pin}"))
        }.buttonStyle(.borderless)
      } header: {
        Text("USSD template")
      } footer: {
        Text("Start with * and a 3–6 digit provider code. Separate menu steps (1–3 digits), {recipient} and {amount} with *. Use each field once and end with #. Add {pin} once if required. Quick Pay asks for it each time. Never type your actual PIN here. The iOS call prompt and history may show it. Verify the code with your provider before calling.")
      }
      Section {
        if duplicate || item.name.clean.lowercased() == "momo" {
          Text("Choose a different shortcut name.")
        } else if !item.pattern.isEmpty && !item.valid {
          Text("Check the name, funding account and template. Use MTN MoMo for *182 and Bank of Kigali for *334.")
        }
        Button("Save shortcut") { save() }.disabled(!item.valid || duplicate)
        if existing {
          Button("Remove shortcut") { deleting = true }
        }
      }
    }.navigationTitle(existing ? "Edit shortcut" : "Add shortcut")
      .navigationBarTitleDisplayMode(.inline)
      .confirmationDialog("Remove this shortcut? Transactions will stay in your history.", isPresented: $deleting) {
        Button("Remove shortcut", role: .destructive) { save(remove: true) }
      }
  }
}
