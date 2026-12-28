import SwiftUI
import UniformTypeIdentifiers

private struct BusinessRestorePreview: Identifiable {
  let id = UUID()
  let document: BusinessBackupDocument
}

// Uses the same password workflow and device-owner authentication as Personal,
// but reads and writes only BusinessStore. Never accepts a Personal document.
struct BusinessBackupControls: View {
  @ObservedObject var store: BusinessStore
  @State private var file = LocalFile(Data())
  @State private var exporting = false
  @State private var importing = false
  @State private var clearing = false
  @State private var password = ""
  @State private var repeatPassword = ""
  @State private var encrypted: ProtectedBackup?
  @State private var busy = false
  @State private var preview: BusinessRestorePreview?

  var body: some View {
    Section("Backup and restore") {
      Text("Encrypted Business backups contain products, services, stock activity, sales, expenses with receipt images and activity, customer credit, repayments, team and Business catalog settings. Personal data is separate. Keep your password safe.")
        .font(.footnote).foregroundStyle(.secondary)
      SecureField("Backup password", text: $password)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
      if encrypted == nil {
        SecureField("Repeat password", text: $repeatPassword)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        Text("Use at least 12 characters. PayTrail cannot recover your backup password.")
          .font(.caption).foregroundStyle(.secondary)
        Button("Save encrypted Business backup") { processBackup() }
          .disabled(password.count < 12 || password != repeatPassword)
          .accessibilityIdentifier("business.backup.export")
        Button("Import Business backup") { importing = true }
          .accessibilityIdentifier("business.backup.import")
      } else {
        Button("Unlock Business backup") { processBackup() }.disabled(password.isEmpty)
        Button("Cancel import") { encrypted = nil; password = ""; repeatPassword = "" }
      }
      if busy { ProgressView() }
      Button("Clear Business data", role: .destructive) { clearing = true }
        .accessibilityIdentifier("business.backup.clear")
    }
    .disabled(busy)
    .fileExporter(isPresented: $exporting, document: file, contentType: .json,
      defaultFilename: "PayTrail-Business-encrypted.json") { result in
        file = LocalFile(Data())
        if case .failure(let error) = result { store.error = error.localizedDescription }
      }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      do {
        let url = try result.get()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > BusinessBackup.maxFileSize { throw BusinessBackupError.tooLarge }
        let data = try Data(contentsOf: url)
        let candidate = try BusinessBackup.inspect(data)
        password = ""; repeatPassword = ""
        encrypted = candidate
      } catch {
        encrypted = nil; password = ""; repeatPassword = ""
        store.error = error.localizedDescription
      }
    }
    .sheet(item: $preview) { candidate in
      WorkspaceBackupReview(workspace: "Business", replacing: $busy) {
        LabeledContent("Business", value: candidate.document.book.shopName.isEmpty ? "Business" : candidate.document.book.shopName)
        LabeledContent("Created", value: candidate.document.createdAt.formatted(date: .abbreviated, time: .shortened))
        LabeledContent("Products", value: String(candidate.document.book.products.filter(\.tracksStock).count))
        LabeledContent("Services", value: String(candidate.document.book.products.filter { !$0.tracksStock }.count))
        LabeledContent("Sales including history", value: String(candidate.document.book.sales.count))
        LabeledContent("Expenses including history", value: String((candidate.document.book.expenses ?? []).count))
        LabeledContent("Expense receipt images", value: String((candidate.document.book.expenses ?? []).filter { $0.receipt != nil }.count))
        LabeledContent("Credit sales", value: String(candidate.document.book.sales.filter { $0.payment == "Credit" }.count))
        LabeledContent("Outstanding credit", value: money(candidate.document.book.creditDue))
        LabeledContent("Repayments and receipts", value: String(candidate.document.book.sales.reduce(0) { $0 + ($1.paymentReceipts ?? []).count }))
        LabeledContent("Customers", value: String((candidate.document.book.customers ?? []).count))
        LabeledContent("Team", value: String(candidate.document.book.teamMembers.count))
        LabeledContent("Unassigned receipts", value: String((candidate.document.book.unassignedPayments ?? []).count))
      } current: {
        LabeledContent("Current sales", value: String(store.book.sales.count))
        LabeledContent("Current expenses", value: String((store.book.expenses ?? []).count))
        LabeledContent("Current catalog items", value: String(store.book.products.count))
      } replace: {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
          defer { busy = false }
          guard await authorize("Replace Business records") else {
            preview = nil; store.error = "Device authentication required. Business records are unchanged."
            return
          }
          // Do not merge or write any Personal records.
          if store.replaceData(candidate.document.book) { preview = nil }
          else { preview = nil }
        }
      }
    }
    .confirmationDialog("Erase all Business records?", isPresented: $clearing, titleVisibility: .visible) {
      Button("Erase and reset Business", role: .destructive) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
          defer { busy = false }
          guard await authorize("Erase Business records") else {
            store.error = "Device authentication required. Business records are unchanged."
            return
          }
          if store.clearData() { password = ""; repeatPassword = ""; encrypted = nil; preview = nil }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This removes all Business sales, expenses and attached receipts, stock, products, services, customers, credit, repayments and team settings. Personal records are untouched. Export a backup first if you need these records.")
    }
    .onDisappear { password = ""; repeatPassword = "" }
  }

  private func processBackup() {
    guard !busy else { return }
    let secret = password
    let input = encrypted
    busy = true
    Task { @MainActor in
      defer { busy = false; password = ""; repeatPassword = "" }
      guard await authorize(input == nil ? "Protect Business backup" : "Open Business backup") else {
        store.error = "Device authentication required."
        return
      }
      do {
        if let input {
          let document = try await Task.detached {
            try BusinessBackup.open(input, password: secret)
          }.value
          encrypted = nil
          preview = BusinessRestorePreview(document: document)
        } else {
          let book = store.book
          let data = try await Task.detached {
            try BusinessBackup.seal(book, password: secret)
          }.value
          file = LocalFile(data)
          exporting = true
        }
      } catch let error as BusinessBackupError {
        store.error = error.localizedDescription
      } catch {
        store.error = input == nil ? "Could not create the Business backup. Your records are unchanged." :
          "Check the password and encrypted Business backup. Your records are unchanged."
      }
    }
  }
}

