import AppIntents
import SwiftUI

@MainActor final class MoneyInbox: ObservableObject {
  static let shared = MoneyInbox()
  @Published var pending: Entry?
  @Published var issue: String?

  func receive(_ message: String) {
    guard pending == nil else {
      issue =
        "Finish reviewing your current M-Money draft first. Import the next message afterwards."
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
