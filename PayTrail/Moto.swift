import SwiftUI
import UIKit

struct QuickPayment: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var scheme
  @AppStorage("motoMethod") private var preferred = ""
  @State private var stagedGroups = [Grouping]()
  @State private var motoID: UUID?
  private var paymentBook: Ledger {
    var book = store.book
    if let motoID, child == motoID {
      for group in stagedGroups where !book.groups.contains(where: { $0.id == group.id }) {
        book.groups.append(group)
      }
      book.motoCategoryID = motoID
    }
    return book
  }
  @State private var purpose = ""
  @State private var category: UUID?
  @State private var child: UUID?
  @State private var selected = ""
  @State private var loaded = false
  private var choice: NamedTemplate? {
    store.book.quickChoice(selected: selected, preferred: preferred)
  }
  @State private var fare = ""
  @State private var recipient = ""
  @State private var savedID: UUID?
  @State private var review: Entry?
  @State private var error = ""
  @FocusState private var field: Field?
  private enum Field { case fare, recipient, purpose }

  private var method: String {
    choice?.route ?? ""
  }
  private var fares: [Int] {
    let action = currentAction
    let values = store.book.entries.filter { entry in
      guard entry.shortcutKey != nil else { return false }
      if let action { return entry.shortcutKey == action.shortcutKey }
      return entry.route == method
    }
    let counts = Dictionary(grouping: values, by: { $0.amount })
    var amounts = counts.keys.sorted { a, b in
      let x = counts[a]!.count
      let y = counts[b]!.count
      return x == y ? a < b : x > y
    }
    for value in [500, 800, 1000, 1500] where !amounts.contains(value) { amounts.append(value) }
    return Array(amounts.prefix(4)).sorted()
  }

  private func start(_ ride: Entry, url: URL) {
    guard savedID == nil else { return }
    field = nil
    guard let next = paymentBook.startingQuick(ride) else {
      error = "Check your template and active categories."
      return
    }
    guard store.save(next) else { return }
    savedID = ride.id
    preferred = ride.route
    UIApplication.shared.open(url, options: [:]) { opened in
      if !opened { error = "Phone didn’t open. The payment is pending in Transactions." }
    }
  }

  private func finish(_ status: String) {
    var next = store.book
    guard let i = next.entries.firstIndex(where: { $0.id == savedID && $0.status == "Pending" })
    else {
      dismiss()
      return
    }
    next.entries[i].status = status
    if store.save(next) { dismiss() }
  }

  private func payment(_ book: Ledger) -> Entry? {
    guard let choice,
      var entry = method == bkEKash
        ? book.bkTransfer(amount: fare, recipient: recipient)
        : book.motoRide(
        fare: fare, recipient: recipient, method: method,
        templateKey: choice.key == method ? nil : choice.key)
    else { return nil }
    entry.templateKey = choice.key == method ? nil : choice.key
    entry.quick = true
    guard !purpose.clean.isEmpty, let category else { return nil }
    entry.purpose = purpose.clean
    entry.payee = entry.reference
    entry.category = category
    entry.child = child
    return entry
  }

  private func applyMoto() {
    guard let book = store.book.preparingMoto(),
      let group = book.groups.first(where: { $0.id == book.motoCategoryID })
    else {
      error = "Restore the archived Transport or Moto category first."
      return
    }
    stagedGroups = book.groups.filter { g in !store.book.groups.contains { $0.id == g.id } }
    motoID = group.id
    category = group.parent
    child = group.id
    purpose = "Moto ride"
    error = ""
    field = recipient.isEmpty ? .recipient : .fare
  }

  private func applyPreset(_ action: Entry?) {
    error = ""
    let book = store.book
    let roots = book.options().filter { !$0.archived }
    category =
      action?.category ?? roots.first { $0.name.lowercased() == "other" }?.id ?? roots.first?.id
    child = action?.child
    purpose = action?.actionPurpose ?? ""
    if purpose.isEmpty { purpose = book.name(child ?? category) }
    if let action { selected = "exact:" + (action.templateKey ?? action.route) }
  }

  private var currentAction: Entry? {
    guard let choice, let category, !purpose.clean.isEmpty else { return nil }
    let method = paymentMethod(for: choice.route)
    var e = Entry(
      method: method, status: "Successful", purpose: purpose.clean, category: category, child: child
    )
    e.templateKey = choice.key == choice.route ? nil : choice.key
    if method == "eKash" { e.funding = .momo }
    if choice.route == bkEKash {
      e.funding = .bk
      e.quick = true
      e.direction = "Transfer"
    }
    return e
  }

  @State private var editingDetails = false

  private func shortcutButton(_ action: Entry) -> some View {
    let book = paymentBook
    let active = currentAction?.shortcutKey == action.shortcutKey
    let pinned = book.pins?.contains(action.shortcutKey ?? "") == true
    return Button {
      applyPreset(action)
      editingDetails = false
      field = recipient.isEmpty ? .recipient : (fare.isEmpty ? .fare : nil)
    } label: {
      VStack(spacing: 3) {
        Label(book.actionName(action), systemImage: pinned ? "pin.fill" : "clock")
          .font(.subheadline.bold())
        Text(action.paymentTitle).font(.caption)
        if action.templateKey != nil { Text(book.templateName(action)).font(.caption2) }
        if editingDetails { Text(book.name(action.child ?? action.category)).font(.caption) }
      }
      .frame(maxWidth: .infinity, minHeight: 52).padding(4)
      .foregroundStyle(active ? Color.white : brandAccent)
      .background(active ? pine : brandAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
    }.buttonStyle(.plain)
  }

  private var shortcuts: some View {
    let book = paymentBook
    let visible = editingDetails ? book.favorites : book.quickTiles
    return VStack(spacing: 6) {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
        if !visible.contains(where: { book.actionName($0).lowercased() == "pay moto" }) {
          Button(action: applyMoto) {
            Label("Pay Moto", systemImage: "road.lanes").font(.subheadline.bold())
              .frame(maxWidth: .infinity, minHeight: 60)
              .background(brandAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
          }.buttonStyle(.plain).foregroundStyle(brandAccent)
        }
        ForEach(visible) { action in shortcutButton(action) }
        Button {
          field = nil
          editingDetails.toggle()
        } label: {
          Label(editingDetails ? "Close" : "Customize", systemImage: "slider.horizontal.3")
            .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
        }
      }
      if editingDetails {
        presetControls
      } else {
        Text([purpose.clean, book.name(child ?? category)].filter { !$0.isEmpty }.joined(separator: " · "))
          .font(.caption).foregroundStyle(.secondary)
      }
    }.tint(brandAccent)
  }

  private var presetControls: some View {
    let book = paymentBook
    return VStack(alignment: .leading, spacing: 12) {
      LabeledContent("Purpose") {
        TextField("Purpose", text: $purpose).multilineTextAlignment(.trailing).focused(
          $field, equals: .purpose
        ).submitLabel(.done)
      }
      LabeledContent("Category") {
        Menu {
          ForEach(book.options().filter { !$0.archived }) { group in
            Button(group.name) {
              category = group.id
              child = nil
            }
            ForEach(book.options(group.id).filter { !$0.archived }) { sub in
              Button(group.name + " · " + sub.name) {
                category = group.id
                child = sub.id
              }
            }
          }
        } label: {
          Text(
            [book.name(category), book.name(child)].filter { !$0.isEmpty }.joined(separator: " · ")
              + " ⌄")
        }
      }
      Divider()
      if let entry = currentAction, let key = book.actionKey(entry) {
        let saved = book.pins?.contains(key) == true
        Button {
          field = nil
          var next = book
          next.toggleAction(entry)
          _ = store.save(next)
        } label: {
          Label(saved ? "Unpin shortcut" : "Pin this shortcut",
                systemImage: saved ? "pin.slash" : "pin")
        }
      }
      Text("A shortcut saves the template, purpose and category. It leaves the recipient and amount unchanged.")
        .font(.caption).foregroundStyle(.secondary)
    }.padding(14).background(
      Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
  }

  private var recipientCard: some View {
    let match = RecipientMatch(recipient)
    let active = choice?.route ?? selected
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Recipient").font(.headline)
        Spacer()
        RecentRecipients(route: active) { entry in
          recipient = entry.reference
          field = fare.isEmpty ? .fare : nil
        }.font(.subheadline)
      }
      HStack {
        TextField("Code, phone, eKash ID or account", text: $recipient)
          .keyboardType(.phonePad).focused($field, equals: .recipient)
          .font(.body.monospacedDigit()).frame(minHeight: 44)
          .accessibilityLabel("Recipient")
        if !recipient.isEmpty {
          Button {
            recipient = ""
            field = .recipient
          } label: {
            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
          }.accessibilityLabel("Clear recipient")
        }
      }
      if let match, !match.routes.contains(active) {
        Text("Choose a highlighted method below.").font(.caption)
      } else if !recipient.isEmpty && match == nil {
        Text("Use a 4–8 digit code, mobile or 12/15-digit account.").font(.caption)
      }
      Divider()
      amountControls
    }
    .tint(brandAccent).padding(14)
    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
  }

  private func methodButton(_ route: String) -> some View {
    let active = (choice?.route ?? selected) == route
    let compatible = RecipientMatch(recipient)?.routes.contains(route) ?? true
    let title = route == bkEKash ? "eKash · BK" :
      (route == paymentRoute("eKash", .momo) ? "eKash · MoMo" : paymentLabel(route))
    return Button {
      selected = route
      error = ""
      field = recipient.isEmpty ? .recipient : (fare.isEmpty ? .fare : nil)
    } label: {
      HStack(spacing: 4) {
        if active && compatible { Image(systemName: "checkmark.circle.fill") }
        Text(title)
      }.font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 46)
        .foregroundStyle(active && compatible ? Color.white : brandAccent)
        .background(active && compatible ? pine : brandAccent.opacity(0.1),
                    in: RoundedRectangle(cornerRadius: 12))
    }.buttonStyle(.plain).disabled(!compatible).opacity(compatible ? 1 : 0.35)
      .accessibilityAddTraits(active && compatible ? .isSelected : [])
  }

  private var paymentOptions: some View {
    let route = choice?.route ?? selected
    let options = store.book.templatesForPayment(route)
    return VStack(spacing: 6) {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
        methodButton("MoMo Pay")
        methodButton("MTN MoMo")
        methodButton(paymentRoute("eKash", .momo))
        methodButton(bkEKash)
      }
      if let choice, choice.key != route || route == bkEKash {
        Text(choice.title).font(.caption).foregroundStyle(.secondary)
      }
      if editingDetails && options.count > 1 {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))]) {
          ForEach(options, id: \.key) { option in
            Button {
              selected = "exact:" + option.key
              error = ""
            } label: {
              Label(option.title,
                    systemImage: choice?.key == option.key ? "checkmark.circle.fill" : "circle")
                .font(.subheadline).frame(minHeight: 44)
            }
          }
        }
      }
      if let suggested = choice?.suggestedRoute {
        Text("Check this template before calling. Its prefix matches " + paymentLabel(suggested) + ".")
          .font(.footnote).foregroundStyle(.orange)
      }
      if choice == nil || editingDetails || choice?.suggestedRoute != nil {
        NavigationLink(choice == nil ? "Set up " + paymentLabel(route) : "Manage templates") {
          PaymentTemplates(route: route)
        }.frame(minHeight: 44)
      }
    }.tint(brandAccent)
  }

  private var amountControls: some View {
    let accent = scheme == .dark ? Color.mint : pine
    return VStack(alignment: .leading, spacing: 10) {
        HStack {
          TextField("Amount", text: $fare).keyboardType(.numberPad).focused(
            $field, equals: .fare
          )
          .font(.largeTitle.bold().monospacedDigit()).accessibilityLabel("Amount in RWF")
          Text("RWF").bold().foregroundStyle(.secondary)
        }
        HStack(spacing: 6) {
          ForEach(fares, id: \.self) { value in
            Button {
              fare = String(value)
              field = recipient.isEmpty ? .recipient : nil
            } label: {
              Text(value.formatted()).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(fare == String(value) ? Color.white : accent)
                .background(
                  fare == String(value) ? pine : accent.opacity(0.1),
                  in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
          }
        }
    }
  }

  @ViewBuilder private var form: some View {
    let book = paymentBook
    let ride = payment(book)
    let base = paymentMethod(for: method)
    VStack(alignment: .leading, spacing: 8) {
      if let option = choice, option.canCorrectToEKash(recipient) {
        VStack(alignment: .leading, spacing: 10) {
          Text("This template is set to phone transfers. Check that its code sends MTN MoMo to a bank account via eKash.")
            .font(.footnote)
          Text(verbatim: option.pattern).font(.footnote.monospaced())
          Button("Change template to eKash · MTN MoMo") {
            field = nil
            guard let updated = store.book.correctingEKashTemplate(option.id),
              store.save(updated) else { return }
            selected = "exact:" + option.key
            error = ""
          }.buttonStyle(.bordered)
        }
      } else if let ride, let code = ride.launchCode(book.pattern(for: ride)),
        let url = Ledger.phoneURL(code)
      {
        if ride.isBKQuick {
          Text(ride.paymentTitle + " · " + ride.reference).font(.headline)
          LabeledContent("Transfer", value: money(ride.amount))
          if choice?.pattern == bkShortcut {
            Text("Check the recipient and amount. Calling may complete this transfer immediately.").font(.footnote)
            BKPaymentControls(transfer: ride) { destination in
              start(ride, url: destination)
            }
          } else {
            Text("Enter your PIN, eKash ID and amount in the BK menu.").font(.footnote)
          }
          Button("Open BK menu (*334#)") { start(ride, url: url) }
            .frame(minHeight: 44)
        } else {
          Text(verbatim: code).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
        }
        Text(
          "Check the number before tapping Call. The payment stays pending until you confirm the result."
        ).font(.footnote).foregroundStyle(.secondary)
      } else if !fare.isEmpty && !recipient.isEmpty {
        Text(
          recipientNumber(recipient, method: base) == nil
            ? recipientHint(base) : "Enter a positive whole amount."
        ).foregroundStyle(.secondary)
      }
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if let savedID {
          if let ride = store.book.entries.first(where: { $0.id == savedID }) {
            Label("Quick Pay", systemImage: "road.lanes").bold()
            Text(money(ride.amount)).font(.largeTitle.bold())
            Text(ride.paymentTitle + " · " + ride.reference)
            if ride.status == "Pending" {
              Text("Did the payment go through?").font(.headline)
              Text("Paste the SMS confirmation to add the recipient’s name and fee.").font(
                .footnote
              ).foregroundStyle(.secondary)
              SMSPaste(title: "Paste payment confirmation") { value in
                guard let message = MoneyMessage.parse(value),
                  message.matchesRide(ride, categoryID: store.book.motoCategoryID),
                  !message.repeatsConfirmation(in: store.book)
                else {
                  error = "No new match. Check the amount, recipient, method and time."
                  return
                }
                error = ""
                review = message
              }
              Button("Mark successful") { finish("Successful") }.buttonStyle(.borderedProminent)
                .tint(pine)
              HStack {
                Button("Failed") { finish("Failed") }
                Button("Cancelled") { finish("Cancelled") }
              }.buttonStyle(.bordered)
              Button("Keep pending") { dismiss() }
            } else {
              Text(ride.status)
              Text(ride.payee)
              if let fee = ride.fee {
                LabeledContent("Service charge", value: money(fee))
                LabeledContent("Total paid", value: money(ride.cost)).bold()
              }
              Button("Done") { dismiss() }
            }
          } else {
            Text("This payment was removed.")
          }
        } else {
          recipientCard
          paymentOptions
          shortcuts
          if choice != nil { form }
        }
        if !error.isEmpty { Text(error).foregroundStyle(.red) }
      }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if savedID == nil, let ride = payment(paymentBook), !ride.isBKQuick,
         let code = ride.launchCode(paymentBook.pattern(for: ride)), let url = Ledger.phoneURL(code) {
        VStack(spacing: 4) {
          Text(ride.paymentTitle + " · " + ride.reference).font(.subheadline.bold())
          Button { start(ride, url: url) } label: {
            Label("Pay " + money(ride.amount), systemImage: "phone.arrow.up.right")
              .frame(maxWidth: .infinity, minHeight: 44)
          }.buttonStyle(.borderedProminent).tint(pine)
        }.padding(8).background(.regularMaterial)
      }
    }
    .editorDestination($review) { message in
      RideReview(message: message, target: savedID) {
        review = nil
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Color(uiColor: .systemGroupedBackground))
    .navigationTitle("Quick Pay")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if field != nil {
        ToolbarItem(placement: .topBarTrailing) {
          if field == .recipient && fare.isEmpty {
            Button("Next") { field = .fare }
          } else {
            Button("Done") { field = nil }
          }
        }
      }
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      applyPreset(nil)
    }
  }
}

struct RideReview: View {
  @EnvironmentObject private var store: Store
  let message: Entry
  var target: UUID? = nil
  let finished: () -> Void
  @State private var failed = false

  var body: some View {
    let matches = store.book.entries.filter {
      (target == nil || target == $0.id)
        && message.matchesRide($0, categoryID: store.book.motoCategoryID)
    }.sorted { $0.date > $1.date }
    List {
      Section(message.paymentTitle) {
        LabeledContent("SMS status", value: message.status)
        Text(message.payee).font(.title3.bold())
        if message.merchantCode == nil && !message.reference.isEmpty { Text(message.reference) }
        ForEach(message.receiptDetails, id: \.self) { detail in
          Text(detail).font(.footnote).textSelection(.enabled)
        }
        Text(message.date, format: .dateTime.day().month().hour().minute().second())
        LabeledContent("Amount", value: money(message.amount))
        LabeledContent("Service charge", value: message.fee.map(money) ?? "Not shown")
        if message.status == "Successful", message.fee != nil {
          LabeledContent("Total paid", value: money(message.cost)).bold()
        }
      }
      Section {
        Text(
          message.unnumberedEKashReceipt
          ? "The SMS omits the account number. Check the beneficiary and destination before linking. The payment keeps its original expense or transfer classification."
          : "Check the name, amount and time. Choose the payment to update. This sets its status to \(message.status) without adding another entry."
        )
        ForEach(matches) { ride in
          VStack(alignment: .leading, spacing: 10) {
            Text(ride.paymentTitle + " · " + ride.reference).font(.headline)
            if message.unnumberedEKashReceipt { Text(ride.direction + " · " + ride.purpose) }
            Text(ride.date, format: .dateTime.day().month().hour().minute().second())
            Text(ride.status + " · " + money(ride.amount))
            Button(
              ride.status == "Pending" ? "Confirm and update payment" : "Update payment details"
            ) {
              guard let next = store.book.linkingRide(ride.id, to: message) else {
                failed = true
                return
              }
              if store.save(next) { finished() }
            }.buttonStyle(.borderedProminent).tint(pine)
          }.padding(.vertical, 6)
        }
        if failed {
          Text("The payment changed. Check Transactions before trying again.").foregroundStyle(.red)
        }
      } header: {
        Text(message.unnumberedEKashReceipt ? "Possible matches" : (matches.count == 1 ? "Matching payment" : "Choose a matching payment"))
      }
      NavigationLink("Record as a different transaction") {
        Editor(initial: message) { _ in finished() }
      }
    }.navigationTitle("Review SMS").navigationBarTitleDisplayMode(.inline)
  }
}

private struct BKPaymentControls: View {
  let transfer: Entry
  let launch: (URL) -> Void
  @Environment(\.scenePhase) private var phase
  @State private var pin = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("The iOS Call prompt and call history may show your PIN. Use the BK menu below to keep it out of the dial string.")
        .font(.footnote)
      SecureField("BK PIN (4–6 digits)", text: $pin)
        .keyboardType(.numberPad)
        .textFieldStyle(.roundedBorder)
        .privacySensitive()
        .submitLabel(.done)
      if !pin.isEmpty && !Entry.validBKPin(pin) {
        Text("Enter 4–6 digits.").font(.caption)
      }
      Button {
        guard let destination = transfer.bkPaymentURL(pin: pin) else {
          pin = ""
          return
        }
        pin = ""
        launch(destination)
      } label: {
        Label("Pay " + money(transfer.amount), systemImage: "phone.arrow.up.right")
          .frame(maxWidth: .infinity, minHeight: 44)
      }
      .buttonStyle(.borderedProminent).tint(pine).font(.headline)
      .disabled(!Entry.validBKPin(pin))
    }
    .onChange(of: transfer.reference) { pin = "" }
    .onChange(of: transfer.amount) { pin = "" }
    .onChange(of: phase) { if phase != .active { pin = "" } }
    .onDisappear { pin = "" }
  }
}
