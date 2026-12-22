import AppIntents
import SwiftUI

@MainActor final class MoneyInbox: ObservableObject {
  static let shared = MoneyInbox()
  @Published var pending: Entry?
  @Published var issue: String?
  @Published var waiting = [Entry]()
  @Published var summary = ""
  @Published var revision = 0

  func receive(_ message: String) {
    guard pending == nil else {
      issue =
        "Finish reviewing this SMS before pasting another."
      return
    }
    guard let parsed = MoneyMessage.parse(message) else {
      issue =
        "Unable to read this confirmation. Enter it manually. Never paste PINs or security codes."
      return
    }
    pending = parsed
  }
}

struct ImportMoneyMessage: AppIntent {
  static var title: LocalizedStringResource = "Review M-Money confirmation"
  static var openAppWhenRun: Bool = true
  @Parameter(title: "Confirmation message") var message: String

  @MainActor func perform() async throws -> some IntentResult {
    MoneyInbox.shared.receive(message)
    return .result()
  }
}

// Shortcuts can run without a foreground scene. Queue parsed fields only, never SMS bodies.
struct QueuePaymentSMS: AppIntent {
  static var title: LocalizedStringResource = "Import payment SMS"
  static var openAppWhenRun: Bool = false
  @Parameter(title: "Message content") var message: String

  @MainActor func perform() async throws -> some IntentResult {
    guard let sms = MoneyMessage.parse(message) else { return .result() }
    try SMSQueue.put(sms)
    MoneyInbox.shared.revision += 1
    return .result()
  }
}

enum SMSQueue {
  static func folder() throws -> URL {
    var url = URL.applicationSupportDirectory.appending(path: "SMSInbox", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    var flags = URLResourceValues()
    flags.isExcludedFromBackup = true
    try url.setResourceValues(flags)
    return url
  }

  static func put(_ entry: Entry) throws {
    let file = try folder().appending(path: entry.id.uuidString)
    try JSONEncoder().encode(entry).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  static func read() throws -> [Entry] {
    let files = try FileManager.default.contentsOfDirectory(at: folder(), includingPropertiesForKeys: nil)
    return try files.filter { UUID(uuidString: $0.lastPathComponent) != nil }.map {
      try JSONDecoder().decode(Entry.self, from: Data(contentsOf: $0))
    }.sorted { $0.date < $1.date }
  }

  static func remove(_ id: UUID) throws {
    let url = try folder().appending(path: id.uuidString)
    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
  }
}

extension MoneyInbox {
  func refresh(_ store: Store) {
    guard store.ready else { return }
    do {
      let entries = try SMSQueue.read()
      waiting = entries
      guard !entries.isEmpty, !UserDefaults.standard.bool(forKey: "reviewEverySMS") else { return }
      let result = SMSBatch(store.book, entries)
      let count = result.added.count + result.linked.count
      if count > 0 && !store.save(result.ledger) { return }
      let remaining = Set(result.review.map(\.id))
      for entry in entries where !remaining.contains(entry.id) { try SMSQueue.remove(entry.id) }
      waiting = result.review
      summary = result.summary
    } catch { issue = "Could not process the local SMS queue. Try again after unlocking." }
  }

  func discard(_ entry: Entry) {
    do {
      try SMSQueue.remove(entry.id)
      waiting.removeAll { $0.id == entry.id }
    } catch { issue = "Could not remove the queued receipt." }
  }

  func resetQueue() {
    do {
      for entry in try SMSQueue.read() { try SMSQueue.remove(entry.id) }
      waiting = []
      summary = ""
    } catch { issue = "Some queued receipts could not be removed." }
  }
}

extension SMSBatch {
  var summary: String {
    "\(added.count) new · \(linked.count) matched · \(duplicates) duplicates · \(review.count) to review"
  }
}
