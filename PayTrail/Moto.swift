import SwiftUI
import UIKit

struct QuickPayment: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var scheme
  @Binding var hideBalances: Bool
  @AppStorage("motoMethod") private var preferred = ""
  @State private var customPurpose: String?
  private var purpose: String { customPurpose ?? store.book.name(child ?? category) }
  @State private var category: UUID?
  @State private var child: UUID?
  @State private var tags = [String]()
  @State private var detailPanel: PersonalDetailPanel?
  @State private var selected = ""
  @State private var shortcutID: UUID?
  private var custom: PaymentShortcut? {
    store.book.enabledShortcuts.first { $0.id == shortcutID }
  }
  @State private var loaded = false
  private var activeRoute: String {
    if shortcutID != nil { return "" }
    return store.book.payRoute(recipient, selected: selected, preferred: preferred)
  }
  private var choice: NamedTemplate? {
    store.book.defaultTemplate(activeRoute)
  }
  @State private var fare = ""
  @State private var recipient = ""
  @State private var savedID: UUID?
  @State private var confirmation: (entry: Entry, preview: String)?
  @State private var review: Entry?
  @State private var error = ""
  @FocusState private var field: Field?
  private enum Field { case fare, recipient, purpose }

  private var method: String {
    choice?.route ?? ""
  }
  private var fares: [Int] {
    let values = store.book.trackedEntries.filter { entry in
      entry.status == "Successful" && entry.direction != "Income"
        && (entry.child ?? entry.category) == (child ?? category)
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
    guard let next = store.book.startingQuick(ride) else {
      error = "Check your template and active categories."
      return
    }
    guard store.save(next) else { return }
    savedID = ride.id
    if ride.shortcutID == nil && !ride.isBKQuick { preferred = ride.route }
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
    var candidate: Entry?
    if let custom {
      candidate = custom.payment(recipient, amount: fare)
    } else if let choice, choice.suggestedRoute == nil {
      let key = choice.key == method ? nil : choice.key
      candidate = method == bkEKash
        ? book.bkTransfer(amount: fare, recipient: recipient)
        : book.motoRide(fare: fare, recipient: recipient, method: method, templateKey: key)
      candidate?.templateKey = key
    }
    guard var entry = candidate else { return nil }
    book.classifyEKash(&entry)
    entry.quick = true
    guard !purpose.clean.isEmpty, let category else { return nil }
    entry.purpose = purpose.clean
    entry.payee = entry.reference
    entry.category = category
    entry.child = child
    entry.tags = tags.isEmpty ? nil : tags
    return entry
  }

  private func selectCategory(_ group: Grouping) {
    if customPurpose?.clean.isEmpty == true { customPurpose = nil }
    category = group.parent ?? group.id
    child = group.parent == nil ? nil : group.id
  }

  private func pinnedShortcut(_ group: Grouping) -> some View {
    let active = (child ?? category) == group.id
    return HStack(spacing: 0) {
      PersonalCategoryPinButton(group: group, identifier: "personal.shortcut.pin.\(group.id.uuidString)") {
        field = nil
      }
      Button {
        selectCategory(group)
        field = nil
        detailPanel = nil
      } label: {
        HStack(spacing: 6) {
          VStack(alignment: .leading, spacing: 1) {
            Text(group.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            if let parent = group.parent {
              Text(store.book.name(parent)).font(.caption2)
                .foregroundStyle(.secondary).lineLimit(1)
            }
          }
          if active { Image(systemName: "checkmark.circle.fill").font(.caption.weight(.semibold)) }
        }
        .foregroundStyle(active ? brandAccent : Color.primary)
        .padding(.trailing, 12).frame(minHeight: 44).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
    .background(active ? brandAccent.opacity(0.13) : Color(uiColor: .tertiarySystemGroupedBackground),
                in: Capsule())
  }

  private var shortcuts: some View {
    let book = store.book
    let pinned = book.categoryShortcuts.filter { book.pinnedCategories.contains($0.id) }
    return VStack(alignment: .leading, spacing: 5) {
      Text("Payment details").font(.headline).padding(.vertical, 5)
      if !pinned.isEmpty {
        Text("Pinned shortcuts").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(pinned) { group in pinnedShortcut(group) }
          }
        }.padding(.bottom, 5)
        Divider()
      }
      PersonalCategoryPicker(parent: nil, selected: category,
        expanded: panelBinding($detailPanel, .category), allowsPinning: true) { group in
        field = nil
        if let group {
          selectCategory(group)
        } else {
          category = nil
          child = nil
        }
      }
      if let selectedRoot = category, let root = book.options().first(where: { $0.id == selectedRoot && !$0.archived }) {
        Divider()
        PersonalCategoryPicker(parent: root.id, selected: child,
          expanded: panelBinding($detailPanel, .subcategory), allowsNone: true, allowsPinning: true) { group in
          field = nil
          selectCategory(group ?? root)
        }.id(root.id)
      }
      Divider()
      purposeField
      Divider()
      PersonalTagPicker(tags: $tags, expanded: panelBinding($detailPanel, .tags))
    }.padding(.horizontal, 14).padding(.vertical, 8).tint(brandAccent)
      .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
      .onChange(of: field) { _, next in
        if next == .purpose { detailPanel = nil }
      }
  }

  private var purposeField: some View {
    HStack(spacing: 10) {
      Text("Purpose").font(.subheadline.weight(.semibold))
      Spacer(minLength: 4)
      TextField("Payment purpose", text: Binding(get: { purpose }, set: { customPurpose = $0 }))
        .font(.subheadline).multilineTextAlignment(.trailing)
        .focused($field, equals: .purpose).submitLabel(.done)
        .accessibilityIdentifier("personal.quickPay.purpose")
      if customPurpose != nil {
        Button {
          customPurpose = nil
          field = nil
        } label: {
          Image(systemName: "arrow.uturn.backward.circle").font(.body)
            .foregroundStyle(brandAccent).frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("Use category as purpose")
      } else {
        Button { field = .purpose } label: {
          Image(systemName: "pencil").font(.body).foregroundStyle(brandAccent)
            .frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("Edit purpose")
      }
    }.frame(minHeight: 44)
  }

  private var recipientCard: some View {
    let match = RecipientMatch(recipient)
    let active = shortcutID?.uuidString ?? activeRoute
    let actions = HStack(spacing: 12) {
      RecipientContacts(prepare: { field = nil }) { number in
        recipient = number
        error = ""
        field = fare.isEmpty ? .fare : nil
      }
      RecentRecipients(route: active, title: "Recent") { entry in
        recipient = entry.reference
        field = fare.isEmpty ? .fare : nil
      }
    }.font(.subheadline).labelStyle(.titleAndIcon)
    let heading = Text("Recipient").font(.headline)
    return VStack(alignment: .leading, spacing: 8) {
      ViewThatFits(in: .horizontal) {
        HStack {
          heading
          Spacer(minLength: 8)
          actions
        }
        VStack(alignment: .leading, spacing: 2) {
          heading
          actions
        }
      }
      HStack {
        TextField("Code, phone, eKash ID or account", text: $recipient)
          .keyboardType(.phonePad).focused($field, equals: .recipient)
          .onChange(of: recipient) { old, new in
            if selected != bkEKash && (new.isEmpty || RecipientMatch(old) != nil) {
              selected = ""
            }
            error = ""
          }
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
      if match != nil && custom == nil && active.isEmpty {
        Text("Choose the MoMo method for this number.").font(.caption)
      } else if !recipient.isEmpty && match == nil {
        Text("Use a 4–8 digit code, mobile or 12–15 digit account.").font(.caption)
      }
      Divider()
      amountControls
    }
    .tint(brandAccent).padding(14)
    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
  }

  private func sourceButton(_ title: String, route: String = "", id: UUID? = nil) -> some View {
    let active = shortcutID == id && (selected == bkEKash) == (route == bkEKash)
    return Button {
      shortcutID = id
      selected = route
      error = ""
      field = recipient.isEmpty ? .recipient : (fare.isEmpty ? .fare : nil)
    } label: {
      Text(title).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 46)
        .foregroundStyle(active ? Color.white : brandAccent)
        .background(active ? pine : brandAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
  }

  private var paymentOptions: some View {
    let book = store.book
    let route = activeRoute
    let routes = book.payRoutes(recipient).filter { $0 != bkEKash }
    return VStack(alignment: .leading, spacing: 6) {
      if book.showsBK || !book.enabledShortcuts.isEmpty {
        Text("Pay with").font(.caption.bold()).foregroundStyle(.secondary)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112))], spacing: 6) {
          sourceButton("MoMo")
          if book.showsBK, let option = book.defaultTemplate(bkEKash) {
            sourceButton(book.quickTitle(option), route: bkEKash)
          }
          ForEach(book.enabledShortcuts) { item in
            sourceButton(item.name, id: item.id)
          }
        }
      }
      if let custom {
        Text(custom.source?.rawValue ?? "Other").font(.caption).foregroundStyle(.secondary)
        if RecipientMatch(recipient) != nil && custom.payment(recipient, amount: "1") == nil {
          Text("Check the recipient for this shortcut.").font(.footnote)
        }
      } else if selected != bkEKash && RecipientMatch(recipient) != nil && routes.count > 1 {
        Menu {
          ForEach(routes, id: \.self) { option in
            Button(paymentLabel(option)) { selected = option }
          }
        } label: {
          Label(route.isEmpty ? "Choose MoMo method" : paymentLabel(route), systemImage: "chevron.down")
            .font(.subheadline).frame(minHeight: 44)
        }
      }
      if !route.isEmpty && RecipientMatch(recipient) != nil && (choice == nil || choice?.suggestedRoute != nil) {
        NavigationLink(choice == nil ? "Set up " + paymentLabel(route) : "Review template in Settings") {
          PaymentTemplates(route: route)
        }.frame(minHeight: 44)
      }
    }.tint(brandAccent)
  }

  private func balanceNotice(_ warning: BalanceWarning) -> some View {
    let short = warning.shortfall > 0
    return HStack(alignment: .top, spacing: 10) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(paymentAmber)
      VStack(alignment: .leading, spacing: 2) {
        Text(short ? "Likely insufficient balance" : "A fee could exceed your balance")
          .font(.subheadline.bold())
        if hideBalances {
          Text(warning.source.rawValue + " · Check your balance before paying.")
        } else {
          Text(warning.source.rawValue + " · Estimated " + warning.available.formatted() + " RWF")
          if short {
            Text(warning.shortfall.formatted() + " RWF short before fees")
          }
        }
      }.font(.caption)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(paymentAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    .padding(.horizontal, 8).padding(.vertical, 4).background(.regularMaterial)
    .accessibilityElement(children: .combine)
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
                .foregroundStyle(accent)
                .background(fare == String(value) ? accent.opacity(0.12) : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(accent.opacity(fare == String(value) ? 1 : 0.3)))
            }.buttonStyle(.plain)
          }
        }
    }
  }

  @ViewBuilder private var form: some View {
    let book = store.book
    let ride = payment(book)
    let base = paymentMethod(for: method)
    VStack(alignment: .leading, spacing: 8) {
      if let ride, let (code, url) = book.quickDial(ride)
      {
        if ride.isBKQuick, ride.shortcutID == nil, let url {
          if book.pattern(for: ride) == bkShortcut {
            Button("Use BK menu instead (*334#)") { start(ride, url: url) }
              .frame(minHeight: 44)
          } else {
            Text("Pay opens the BK menu. Enter your PIN, eKash ID and amount there.").font(.footnote)
          }
        } else {
          Text(verbatim: code).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
        }
        Text(
          "Check the number before tapping Call. The payment stays pending until you confirm the result."
        ).font(.footnote).foregroundStyle(.secondary)
      } else if custom == nil && !fare.isEmpty && !recipient.isEmpty {
        Text(
          recipientNumber(recipient, method: base) == nil
            ? recipientHint(base) : "Enter a positive whole amount."
        ).foregroundStyle(.secondary)
      }
    }
  }

  private func paymentSummary(_ ride: Entry) -> some View {
    let icon = ride.status == "Pending" ? "clock" :
      (ride.status == "Successful" ? "checkmark.circle" : "xmark.circle")
    return VStack(alignment: .leading, spacing: 12) {
      ViewThatFits(in: .horizontal) {
        HStack {
          statusBadge(ride.status, icon: icon)
          Spacer()
          Text(ride.date, format: .dateTime.day().month().hour().minute())
        }
        VStack(alignment: .leading) {
          statusBadge(ride.status, icon: icon)
          Text(ride.date, format: .dateTime.day().month().hour().minute())
        }
      }.font(.subheadline).foregroundStyle(paymentMint)
      Text(money(ride.amount)).font(.largeTitle.bold()).monospacedDigit()
        .minimumScaleFactor(0.65).accessibilityIdentifier("paymentAmount")
      Divider().overlay(.white.opacity(0.35))
      summaryLine("Method", ride.paymentTitle)
      summaryLine(ride.method == "MoMo Pay" ? "Merchant code" : "Recipient", ride.reference)
      if ride.payee != ride.reference { summaryLine("Name", ride.payee) }
      summaryLine("Category", store.book.name(ride.child ?? ride.category))
      if ride.status == "Successful", let fee = ride.fee {
        Divider().overlay(.white.opacity(0.35))
        summaryLine("Service charge", money(fee))
        summaryLine("Total paid", money(ride.cost))
      }
    }
    .foregroundStyle(.white).padding(18).frame(maxWidth: .infinity, alignment: .leading)
    .background(pine, in: RoundedRectangle(cornerRadius: 20))
  }

  private func statusBadge(_ status: String, icon: String) -> some View {
    Label(status, systemImage: icon).font(.subheadline.bold())
      .foregroundStyle(pine).padding(.horizontal, 12).padding(.vertical, 6)
      .background(paymentMint, in: Capsule())
  }

  @ViewBuilder private func summaryLine(_ title: String, _ value: String) -> some View {
    if !value.isEmpty {
      LabeledContent {
        Text(value).fontWeight(.semibold).foregroundStyle(.white).multilineTextAlignment(.trailing)
      } label: {
        Text(title).foregroundStyle(paymentMint)
      }
    }
  }

  private func manualOutcome(_ status: String, icon: String, color: Color) -> some View {
    Button { finish(status) } label: {
      VStack(spacing: 6) {
        Image(systemName: icon).font(.title2).foregroundStyle(color)
        Text(status).font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.7)
      }
      .frame(maxWidth: .infinity, minHeight: 72)
      .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
      .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel("Mark payment " + status)
  }

  private func pendingActions(_ ride: Entry) -> some View {
    VStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 10) {
        Label("Confirm with SMS", systemImage: "message.fill").font(.headline)
          .foregroundStyle(brandAccent)
        Text("Copy the provider’s SMS, then paste it here to review the recipient, fees and payment status.")
          .font(.subheadline).foregroundStyle(.secondary)
        SMSPaste(title: "Paste SMS") { value in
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
        if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(paymentAmber) }
      }.padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

      VStack(alignment: .leading, spacing: 0) {
        Text("Record the result manually").font(.headline).padding(.vertical, 12)
        HStack(spacing: 8) {
          manualOutcome("Successful", icon: "checkmark.circle.fill", color: brandAccent)
          manualOutcome("Failed", icon: "xmark.circle", color: paymentAmber)
          manualOutcome("Cancelled", icon: "minus.circle", color: .secondary)
        }
      }.padding(.horizontal, 12).padding(.bottom, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

      Button { dismiss() } label: {
        Label("Keep pending", systemImage: "clock").font(.headline)
          .frame(maxWidth: .infinity, minHeight: 44)
      }.tint(brandAccent)
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if let savedID {
          if let ride = store.book.entries.first(where: { $0.id == savedID }) {
            paymentSummary(ride)
            if ride.status == "Pending" {
              pendingActions(ride)
            } else {
              Button { dismiss() } label: {
                Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
              }.buttonStyle(.borderedProminent).tint(pine)
            }
          } else {
            Text("This payment was removed.")
          }
        } else {
          recipientCard
          paymentOptions
          shortcuts
          if custom != nil || (choice != nil && choice?.suggestedRoute == nil) { form }
        }
        if savedID == nil && !error.isEmpty { Text(error).foregroundStyle(paymentAmber) }
      }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
    .id(savedID)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if savedID == nil {
        VStack(spacing: 0) {
          let candidate = payment(store.book)
          if let ride = candidate, let warning = store.book.paymentWarning(source: ride.institution, amount: ride.amount) {
            balanceNotice(warning)
          }
          if let ride = candidate,
             let (_, url) = store.book.quickDial(ride) {
            VStack(spacing: 4) {
              Text(ride.paymentTitle + " · " + ride.reference).font(.subheadline.bold())
              if ride.method == "eKash" {
                Text(ride.direction == "Transfer" ? "Between my accounts" : "Counts as an expense")
                  .font(.caption).foregroundStyle(.secondary)
              }
              Button {
                field = nil
                if let preview = store.book.pinPreview(ride) {
                  confirmation = (ride, preview)
                } else if let url {
                  start(ride, url: url)
                }
              } label: {
                Label("Pay " + money(ride.amount), systemImage: "phone.arrow.up.right")
                  .frame(maxWidth: .infinity, minHeight: 44)
              }.buttonStyle(.borderedProminent).tint(pine)
            }.padding(8).background(.regularMaterial)
          }
        }
      }
    }
    .disabled(confirmation != nil)
    .accessibilityHidden(confirmation != nil)
    .overlay {
      if let request = confirmation {
        GeometryReader { bounds in
          ZStack(alignment: .bottom) {
            Color.black.opacity(0.32).ignoresSafeArea()
              .onTapGesture { confirmation = nil }
              .accessibilityHidden(true)
            PINConfirmation(transfer: request.entry, preview: request.preview, close: { confirmation = nil }) { pin in
              confirmation = nil
              guard let destination = store.book.confirmedURL(request.entry, preview: request.preview, pin: pin) else {
                error = "The shortcut changed. Check it before paying."
                return
              }
              start(request.entry, url: destination)
            }
            .frame(maxWidth: 460, maxHeight: min(400, bounds.size.height * 0.9), alignment: .bottom)
            .padding(.horizontal, 10).padding(.bottom, 6)
          }
        }
      }
    }
    .editorDestination($review) { message in
      RideReview(message: message, target: savedID) {
        review = nil
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Color(uiColor: .systemGroupedBackground))
    .navigationTitle(savedID == nil ? "Quick Pay" : "Payment status")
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
      let roots = store.book.options().filter { !$0.archived }
      if let initial = roots.first(where: { $0.name.lowercased() == "other" }) ?? roots.first {
        selectCategory(initial)
      }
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
          Text("The payment changed. Check Transactions before trying again.").foregroundStyle(paymentAmber)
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

private struct PINConfirmation: View {
  let transfer: Entry
  let preview: String
  let close: () -> Void
  let launch: (String) -> Void
  @Environment(\.scenePhase) private var phase
  @FocusState private var focused: Bool
  @State private var pin = ""

  private func cancel() {
    pin = ""
    focused = false
    close()
  }

  @State private var contentHeight: CGFloat = 410
  private let mint = Color(red: 0.79, green: 0.96, blue: 0.88)
  private var ready: Bool { Entry.validBKPin(pin) && phase == .active }

  private var summary: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image("HeaderLogo").resizable().frame(width: 25, height: 25)
          .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
        Text("PayTrail").font(.headline)
        Spacer()
        Text(transfer.shortcutTitle ?? "BK · eKash").font(.subheadline.bold()).foregroundStyle(mint)
      }
      Text(money(transfer.amount)).font(.title.bold().monospacedDigit())
        .minimumScaleFactor(0.7)
      Divider().overlay(mint.opacity(0.4))
      LabeledContent {
        Text(transfer.reference).font(.headline.monospacedDigit()).foregroundStyle(.white)
          .fixedSize(horizontal: false, vertical: true)
      } label: {
        Text("Recipient").font(.subheadline).foregroundStyle(mint)
      }
    }
    .foregroundStyle(.white).padding(12)
    .background(pine, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
  }

  private var pinField: some View {
    HStack(spacing: 10) {
      Image(systemName: "lock.fill").foregroundStyle(brandAccent).accessibilityHidden(true)
      Text(transfer.shortcutID == nil ? "BK PIN" : "PIN").font(.headline)
      SecureField("4–6 digits", text: $pin)
        .keyboardType(.numberPad).focused($focused)
        .multilineTextAlignment(.trailing).textFieldStyle(.plain)
        .privacySensitive().accessibilityLabel("PIN, 4 to 6 digits")
        .accessibilityIdentifier("bkConfirmationPIN")
    }
    .padding(.horizontal, 16).frame(minHeight: 54)
    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15))
    .overlay(RoundedRectangle(cornerRadius: 15).stroke(brandAccent.opacity(focused ? 0.8 : 0.25), lineWidth: 1.5))
    .contentShape(Rectangle()).onTapGesture { focused = true }
  }

  private var actions: some View {
    HStack(spacing: 10) {
      Button(action: cancel) {
        Text("Cancel").foregroundStyle(brandAccent).padding(.horizontal, 16)
          .frame(minHeight: 52).background(brandAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
      }
      Button {
        guard ready else {
          pin = ""
          return
        }
        let value = pin
        pin = ""
        focused = false
        launch(value)
      } label: {
        Label("Confirm " + money(transfer.amount), systemImage: "phone.arrow.up.right")
          .foregroundStyle(ready ? Color.white : pine)
          .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 52)
          .background(ready ? pine : mint, in: RoundedRectangle(cornerRadius: 16))
      }
      .disabled(!ready)
    }.buttonStyle(.plain).font(.headline)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        summary
        Text(verbatim: preview).font(.footnote.monospaced()).fixedSize(horizontal: false, vertical: true)
        pinField
        if !pin.isEmpty && !ready {
          Text("Enter 4–6 digits.").font(.footnote).foregroundStyle(paymentAmber)
        }
        HStack(alignment: .top, spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(paymentAmber)
          Text("Calling may pay immediately and show your PIN in the call prompt and history. Check the provider code before confirming.")
            .font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
        actions
      }
      .padding(12)
      .background(GeometryReader { proxy in
        Color.clear.onChange(of: proxy.size.height, initial: true) {
          contentHeight = ceil(proxy.size.height)
        }
      })
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: contentHeight)
    .background(Color(uiColor: .systemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
    .clipShape(RoundedRectangle(cornerRadius: 24))
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { cancel() }
    .tint(brandAccent)
    .task {
      try? await Task.sleep(for: .milliseconds(250))
      if !Task.isCancelled && phase == .active { focused = true }
    }
    .onChange(of: phase) {
      if phase != .active { pin = "" }
      if phase == .background { cancel() }
    }
    .onDisappear { pin = "" }
  }
}

private let paymentAmber = Color(uiColor: UIColor { traits in
  traits.userInterfaceStyle == .dark
    ? UIColor(red: 1, green: 0.79, blue: 0.32, alpha: 1)
    : UIColor(red: 0.52, green: 0.34, blue: 0.02, alpha: 1)
})
