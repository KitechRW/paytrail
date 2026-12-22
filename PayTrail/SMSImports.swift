import SwiftUI
import UniformTypeIdentifiers

struct SMSImports: View {
  @EnvironmentObject private var store: Store
  @ObservedObject private var inbox = MoneyInbox.shared
  @AppStorage("reviewEverySMS") private var reviewEverySMS = false
  @AppStorage("maskNumbers") private var mask = true
  @State private var outstanding = [Entry]()
  @State private var importing = false
  @State private var loading = false
  @State private var archive: SMSFile?
  @State private var preview: SMSBatch?
  @State private var selected: Entry?
  @State private var message = ""

  private func load(_ url: URL) {
    loading = true
    message = ""
    Task {
      defer { loading = false }
      do {
        let book = store.book
        let result = try await Task.detached {
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          let handle = try FileHandle(forReadingFrom: url)
          defer { try? handle.close() }
          let file = try SMSFile(handle.read(upToCount: 2_000_001) ?? Data())
          return (file, SMSBatch(book, file.messages))
        }.value
        archive = result.0
        preview = result.1
      } catch { message = "Use a UTF-8 text file or JSON array of SMS strings, up to 500 messages and 2 MB." }
    }
  }

  private func commit() {
    guard let archive else { return }
    let batch = SMSBatch(store.book, archive.messages)
    guard batch.ledger.exchangeRate == preview?.ledger.exchangeRate,
          batch.added.map({ $0.id }) == preview?.added.map({ $0.id }),
          batch.linked.map({ $0.id }) == preview?.linked.map({ $0.id }) else {
      preview = batch
      message = "Your ledger changed. Check the updated preview before saving."
      return
    }
    guard store.save(batch.ledger) else { return }
    outstanding = batch.review
    inbox.summary = batch.summary + " · \(archive.skipped) unsupported"
    message = inbox.summary
    self.archive = nil
    preview = nil
  }

  private func row(_ source: Entry) -> some View {
    var entry = source
    if entry.appliedRate == nil { entry.appliedRate = store.book.exchangeRate }
    return VStack(alignment: .leading, spacing: 4) {
      Text(privateLabel(entry.payee, masked: mask)).bold()
      Text(entry.paymentTitle + " · " + (entry.convertedDisplay ?? money(entry.amount)))
      Text(entry.date.formatted() + " · " + entry.status).font(.caption)
    }
  }

  var body: some View {
    List {
      Section("Incoming messages") {
        Toggle("Review every SMS", isOn: $reviewEverySMS)
          .onChange(of: reviewEverySMS) { if !reviewEverySMS { inbox.refresh(store) } }
        Text("PayTrail automatically records supported receipts from Shortcuts when unlocked. Conflicting matches stay here for review. Limit your automation to trusted senders.").font(.footnote)
        DisclosureGroup("Set up in Apple Shortcuts") {
          Text("Create a personal Message automation for a trusted provider. Filter by sender and a receipt phrase. Select Run Immediately if available. Add Import payment SMS and set Message content to the incoming message’s Content. Never forward PINs or security codes.")
        }
        if !inbox.summary.isEmpty { Text(inbox.summary).font(.footnote) }
      }
      if !inbox.waiting.isEmpty {
        Section("Review incoming receipts") {
          ForEach(inbox.waiting) { entry in
            Button { selected = entry } label: { row(entry) }
              .swipeActions { Button("Discard", role: .destructive) { inbox.discard(entry) } }
          }
        }
      }
      if !outstanding.isEmpty {
        Section("Review remaining file receipts") {
          ForEach(outstanding) { entry in Button { selected = entry } label: { row(entry) } }
          Button("Close remaining receipts") { outstanding = [] }
        }
      }
      Section("Import history") {
        Text("Choose a UTF-8 .txt file with one complete SMS per line or a JSON array of message strings. Up to 500 messages and 2 MB.").font(.footnote)
        if loading { ProgressView() }
        if preview == nil && outstanding.isEmpty {
          Button("Choose SMS file") { importing = true }.disabled(loading)
        }
        if !message.isEmpty { Text(message).font(.footnote) }
      }
      if let preview, let archive {
        Section("Review before saving") {
          Text(preview.summary)
          Text("\(archive.skipped) unsupported. Review items and duplicates are excluded from bulk saving.").font(.footnote)
          Button("Save new and matched receipts") { commit() }
            .disabled(preview.added.isEmpty && preview.linked.isEmpty)
          Button("Close preview") { self.preview = nil; self.archive = nil }
        }
        Section("Needs individual review") {
          ForEach(preview.review) { entry in Button { selected = entry } label: { row(entry) } }
        }
        Section("Pending matches") { ForEach(preview.linked) { row($0) } }
        Section("New records") {
          ForEach(preview.added) { entry in
            VStack(alignment: .leading) {
              row(entry)
              Text(entry.direction + " · " + store.book.name(entry.child ?? entry.category)).font(.caption)
            }
          }
        }
      }
    }
    .navigationTitle("SMS imports").navigationBarTitleDisplayMode(.inline)
    .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .json]) { result in
      switch result {
      case .success(let url): load(url)
      case .failure(let error): message = error.localizedDescription
      }
    }
    .editorDestination($selected) { entry in
      if let existing = store.book.enrichedReceipt(entry) {
        Editor(initial: existing) { _ in finish(entry) }.id(existing.id)
      } else if entry.repeatsConfirmation(in: store.book) {
        ContentUnavailableView("Already recorded", systemImage: "checkmark.circle")
        Button("Dismiss receipt") { finish(entry) }
      } else if store.book.entries.contains(where: {
        entry.matchesRide($0, categoryID: store.book.motoCategoryID)
      }) {
        RideReview(message: entry) { finish(entry) }
      } else {
        Editor(initial: entry) { _ in finish(entry) }.id(entry.id)
      }
    }
  }

  private func finish(_ entry: Entry) {
    outstanding.removeAll { $0.id == entry.id }
    inbox.discard(entry)
    selected = nil
    if let archive { preview = SMSBatch(store.book, archive.messages) }
  }
}
