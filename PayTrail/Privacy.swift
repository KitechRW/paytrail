import SwiftUI
import LocalAuthentication

@MainActor func authorize(_ reason: String) async -> Bool {
  let context = LAContext()
  return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
}

private struct LockScreen: View {
  let authenticating: Bool
  let retryAvailable: Bool
  let symbol: String
  let retry: () -> Void

  var body: some View {
    GeometryReader { bounds in
      ScrollView {
        VStack(spacing: 0) {
          Spacer(minLength: 48)
          VStack(spacing: 20) {
            Image("HeaderLogo")
              .renderingMode(.original).resizable().scaledToFit()
              .frame(width: 94, height: 94)
              .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
              .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous)
                .stroke(paymentMint.opacity(0.35), lineWidth: 1))
              .shadow(color: .black.opacity(0.17), radius: 16, y: 8)
              .background {
                ForEach([148, 218, 308, 420], id: \.self) { diameter in
                  Circle().stroke(paymentMint.opacity(0.085), lineWidth: 1)
                    .frame(width: CGFloat(diameter), height: CGFloat(diameter))
                }
              }
              .accessibilityHidden(true)
            Text("PayTrail")
              .font(.system(.largeTitle, design: .rounded, weight: .bold))
              .accessibilityAddTraits(.isHeader)
          }
          Spacer(minLength: 64)
          VStack(spacing: 14) {
            Image(systemName: authenticating || retryAvailable ? symbol : "lock.fill")
              .font(.system(size: 38, weight: .medium))
              .foregroundStyle(paymentMint).accessibilityHidden(true)
            if retryAvailable {
              Text("PayTrail is locked").font(.title3.bold())
              Button(action: retry) {
                Text("Try again").font(.headline).foregroundStyle(pine)
                  .frame(maxWidth: .infinity, minHeight: 54)
                  .background(paymentMint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
              }.buttonStyle(.plain).accessibilityIdentifier("lock.retry")
            } else if authenticating {
              HStack(spacing: 10) {
                ProgressView().tint(paymentMint)
                Text("Unlocking…").font(.headline)
              }
            }
          }.frame(maxWidth: 340, minHeight: 140)
          Spacer(minLength: 32)
          Label("Your records stay on this device", systemImage: "lock.shield")
            .font(.footnote).foregroundStyle(paymentMint)
            .padding(.bottom, 24)
        }
        .multilineTextAlignment(.center).foregroundStyle(.white)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, minHeight: bounds.size.height)
      }.scrollBounceBehavior(.basedOnSize)
    }
    .background {
      LinearGradient(colors: [pine, Color(red: 0.015, green: 0.16, blue: 0.15)],
                     startPoint: .topLeading, endPoint: .bottomTrailing)
        .ignoresSafeArea()
    }
    .environment(\.colorScheme, .dark)
  }
}

struct PrivacyGate: View {
  @Environment(\.scenePhase) private var phase
  @AppStorage("lockLedger") private var enabled = false
  @AppStorage("lockDelay") private var delay = 0
  @State private var unlocked = false
  @State private var away: Date?
  @State private var attempt: LAContext?
  @State private var failed = false
  @State private var symbol = "lock.fill"

  @MainActor private func unlock() {
    guard enabled, !unlocked, phase == .active, attempt == nil else { return }
    let context = LAContext()
    _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    switch context.biometryType {
    case .faceID: symbol = "faceid"
    case .touchID: symbol = "touchid"
    default: symbol = "lock.fill"
    }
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
      Root(canImportSMS: !locked && phase == .active && away == nil).disabled(locked).accessibilityHidden(locked || phase != .active)
        .opacity(locked || phase != .active ? 0 : 1)
      if locked || phase != .active {
        LockScreen(authenticating: locked && attempt != nil && phase != .background,
                   retryAvailable: locked && failed && phase == .active,
                   symbol: symbol) { unlock() }
      }
    }
    .preferredColorScheme(locked || phase != .active ? .dark : nil)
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
      FinancialVisibilitySetting()
      Toggle("Mask numbers in lists", isOn: $mask)
    }
  }
}

// Settings owns the shared persisted default. The overview buttons only change
// an in-memory binding supplied by Root for the current session.
struct FinancialVisibilitySetting: View {
  @AppStorage("hideBalances") private var hidden = false
  var body: some View {
    Toggle("Hide amounts by default", isOn: $hidden)
      .accessibilityIdentifier("privacy.visibility.default")
    Text("Applies to Personal balances and the overview totals in both workspaces. The eye button only changes the current session.")
      .font(.footnote).foregroundStyle(.secondary)
  }
}

struct FinancialVisibilityButton: View {
  @Binding var hidden: Bool
  let subject: String
  var body: some View {
    Button { hidden.toggle() } label: {
      Image(systemName: hidden ? "eye.slash" : "eye")
        .font(.subheadline.weight(.semibold))
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel((hidden ? "Show " : "Hide ") + subject)
    .accessibilityIdentifier("privacy.visibility.toggle")
  }
}

func privateLabel(_ text: String, masked: Bool) -> String {
  guard masked, text.filter({ $0.isNumber }).count >= 7 else { return text }
  return "•••• " + String(text.filter { $0.isNumber }.suffix(4))
}
