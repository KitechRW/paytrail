import SwiftUI
import LocalAuthentication

@MainActor func authorize(_ reason: String) async -> Bool {
  let context = LAContext()
  return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
}

struct PrivacyGate: View {
  @Environment(\.scenePhase) private var phase
  @AppStorage("lockLedger") private var enabled = false
  @AppStorage("lockDelay") private var delay = 0
  @State private var unlocked = false
  @State private var away: Date?
  @State private var attempt: LAContext?
  @State private var failed = false

  @MainActor private func unlock() {
    guard enabled, !unlocked, phase == .active, attempt == nil else { return }
    let context = LAContext()
    attempt = context
    failed = false
    Task { @MainActor in
      let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
        localizedReason: "Unlock your PayTrail ledger")) == true
      guard attempt === context else { return }
      attempt = nil
      unlocked = ok
      failed = !ok
    }
  }

  private func resetAttempt() {
    attempt?.invalidate()
    attempt = nil
    failed = false
  }

  var body: some View {
    let locked = enabled && !unlocked
    ZStack {
      Root().disabled(locked).accessibilityHidden(locked || phase != .active)
        .opacity(locked || phase != .active ? 0 : 1)
      if locked || phase != .active {
        Color(uiColor: .systemBackground).ignoresSafeArea()
        VStack(spacing: 20) {
          PayTrailHeader()
          Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(brandAccent)
          if locked && phase == .active {
            if failed {
              Text("PayTrail is locked.").font(.footnote)
              Button("Try again") { unlock() }.buttonStyle(.borderedProminent)
            } else {
              ProgressView("Unlocking PayTrail…")
            }
          }
        }
      }
    }
    .onChange(of: enabled) {
      resetAttempt()
      // Changing this setting already required device authentication.
      unlocked = enabled && away == nil
    }
    .onChange(of: phase, initial: true) { _, next in
      if next == .background {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        resetAttempt()
        away = Date()
        if delay == 0 { unlocked = false }
      } else if next == .active {
        if let start = away {
          if Date().timeIntervalSince(start) >= Double(delay) { unlocked = false }
          away = nil
        }
        // Face ID itself can temporarily make the scene inactive.
        if !failed { unlock() }
      }
    }
  }
}

struct PrivacySettings: View {
  @EnvironmentObject var store: Store
  @AppStorage("lockLedger") private var enabled = false
  @AppStorage("lockDelay") private var delay = 0
  @AppStorage("hideBalances") private var hidden = false
  @AppStorage("maskNumbers") private var mask = true
  var body: some View {
    Section("Security and privacy") {
      Toggle("Require device unlock", isOn: Binding(get: { enabled }, set: { value in
        Task {
          if await authorize("Change PayTrail lock settings") { enabled = value }
          else { store.error = "Device authentication failed. Check your passcode settings." }
        }
      }))
      if enabled {
        Text("Authentication starts automatically when you open a locked PayTrail.").font(.footnote)
        Picker("Lock after leaving", selection: $delay) {
          Text("Immediately").tag(0)
          Text("1 minute").tag(60)
          Text("5 minutes").tag(300)
        }
      }
      Toggle("Hide balances", isOn: $hidden)
      Toggle("Mask numbers in lists", isOn: $mask)
    }
  }
}

func privateLabel(_ text: String, masked: Bool) -> String {
  guard masked, text.filter({ $0.isNumber }).count >= 7 else { return text }
  return "•••• " + String(text.filter { $0.isNumber }.suffix(4))
}
