import SwiftUI
import UIKit

struct MotoPayment: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var scheme
  @AppStorage("motoMethod") private var preferred = ""
  var quick = false
  var seed: Entry? = nil
  @State private var selected = ""
  @State private var loaded = false
  private var choice: NamedTemplate? {
    let options = store.book.choices
    let key = selected.isEmpty ? (seed?.templateKey ?? seed?.route ?? preferred) : selected
    return options.first { $0.key == key }
      ?? (seed == nil && selected.isEmpty ? options.first : nil)
  }
  @State private var fare = ""
  @State private var recipient = ""
  @State private var savedID: UUID?
  @State private var review: Entry?
  @State private var error = ""
  @FocusState private var field: Field?
  private enum Field { case fare, recipient }

  private var method: String {
    choice?.route ?? ""
  }
  private var fares: [Int] {
    if quick {
      let values = store.book.entries.filter { entry in
        guard entry.shortcutKey != nil else { return false }
        if let seed { return entry.shortcutKey == seed.shortcutKey }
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
    var values = [500, 800, 1000, 1500]
    if let last = store.book.entries.last(where: {
      $0.child != nil && $0.child == store.book.motoCategoryID && $0.status == "Successful"
    }), !values.contains(last.amount) {
      values[3] = last.amount
    }
    return values.sorted()
  }

  private func start(_ ride: Entry, url: URL) {
    guard savedID == nil else { return }
    field = nil
    guard let next = (quick ? store.book.startingQuick(ride) : store.book.startingMoto(ride)) else {
      error =
        quick
        ? "Check your template and active categories."
        : "Check that your transport category and Moto subcategory are active."
      return
    }
    guard store.save(next) else { return }
    savedID = ride.id
    preferred = ride.templateKey ?? ride.route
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
      var entry = book.motoRide(
        fare: fare, recipient: recipient, method: method,
        templateKey: choice.key == method ? nil : choice.key)
    else { return nil }
    if quick {
      entry.quick = true
      entry.purpose = "Quick Pay"
      entry.payee = entry.reference
      if let seed {
        entry.category = seed.category
        entry.child = seed.child
        entry.purpose = seed.actionPurpose.isEmpty ? "Quick Pay" : seed.actionPurpose
      }
    }
    return entry
  }

  @ViewBuilder private var form: some View {
    let book = store.book
    let ride = payment(book)
    let base = method.hasPrefix("eKash · ") ? "eKash" : method
    let accent = scheme == .dark ? Color.mint : pine
    VStack(alignment: .leading, spacing: 14) {
      if let seed {
        Label(
          [book.name(seed.category), book.name(seed.child)].filter { !$0.isEmpty }.joined(
            separator: " · "), systemImage: "tag.fill"
        ).font(.subheadline.bold()).foregroundStyle(accent)
      }
      Picker(
        "Payment template",
        selection: Binding(
          get: { choice?.key ?? "" },
          set: {
            selected = $0
            recipient = ""
            field = .recipient
          })
      ) {
        ForEach(book.choices, id: \.key) { option in
          Text(option.key == option.route ? option.name : option.name + " · " + option.route).tag(
            option.key)
        }
      }.pickerStyle(.menu).tint(accent)
      if quick, let ride { Text(ride.payee).font(.headline) }
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          TextField(quick ? "Amount" : "Fare", text: $fare).keyboardType(.numberPad).focused(
            $field, equals: .fare
          )
          .font(.largeTitle.bold().monospacedDigit()).accessibilityLabel("Amount in RWF")
          Text("RWF").bold().foregroundStyle(.secondary)
        }
        HStack(spacing: 6) {
          ForEach(fares, id: \.self) { value in
            Button {
              fare = String(value)
              field = .recipient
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
        Divider()
        RecentRecipients(route: method) { entry in
          recipient = entry.reference
          field = nil
        }
        Text(recipientHint(base)).font(.caption).foregroundStyle(
          .secondary)
        TextField(base == "MoMo Pay" ? "Enter code" : "Enter number", text: $recipient)
          .keyboardType(.numberPad).focused($field, equals: .recipient)
          .font(.title3.monospacedDigit()).frame(minHeight: 44)
      }.padding(16).background(
        Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
      if let ride, let code = ride.code(book.pattern(for: ride)),
        let url = Ledger.phoneURL(code)
      {
        Text(verbatim: code).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
        Button {
          start(ride, url: url)
        } label: {
          Label("Pay " + money(ride.amount), systemImage: "phone.arrow.up.right")
            .frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(.borderedProminent).tint(pine).font(.headline)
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
            Label(quick ? "Quick Pay" : "Moto ride", systemImage: "road.lanes").bold()
            Text(money(ride.amount)).font(.largeTitle.bold())
            Text(ride.route + " · " + ride.reference)
            if ride.status == "Pending" {
              Text("Did the payment go through?").font(.headline)
              Text("Paste the M-Money confirmation to add the recipient’s name and fee.").font(
                .footnote
              ).foregroundStyle(.secondary)
              PasteButton(payloadType: String.self) { values in
                guard let value = values.first, let message = MoneyMessage.parse(value),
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
        } else if method.isEmpty {
          ContentUnavailableView(
            "Set up payments", systemImage: "phone",
            description: Text(
              "In Settings, save an MTN *182* template with {recipient} and {amount}."
            ))
          NavigationLink("Open Settings") { SettingsPage() }.buttonStyle(.bordered)
        } else {
          form
        }
        if !error.isEmpty { Text(error).foregroundStyle(.red) }
      }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }
    .editorDestination($review) { message in
      RideReview(message: message, target: savedID) {
        review = nil
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Color(uiColor: .systemGroupedBackground))
    .navigationTitle(seed.map { store.book.actionName($0) } ?? (quick ? "Quick Pay" : "Pay Moto"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if field != nil { ToolbarItem(placement: .topBarTrailing) { Button("Done") { field = nil } } }
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      if !method.isEmpty {
        field = .recipient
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
      Section("From M-Money") {
        LabeledContent("SMS status", value: message.status)
        Text(message.payee).font(.title3.bold())
        Text(message.reference)
        Text(message.date, format: .dateTime.day().month().hour().minute().second())
        LabeledContent("Amount", value: money(message.amount))
        LabeledContent("Service charge", value: message.fee.map(money) ?? "Not shown")
        if message.status == "Successful", message.fee != nil {
          LabeledContent("Total paid", value: money(message.cost)).bold()
        }
      }
      Section {
        Text(
          "Check the name, amount and time. Choose the payment to update. This sets its status to \(message.status) without adding another entry."
        )
        ForEach(matches) { ride in
          VStack(alignment: .leading, spacing: 10) {
            Text(ride.route + " · " + ride.reference).font(.headline)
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
        Text(matches.count == 1 ? "Matching payment" : "Choose a matching payment")
      }
      NavigationLink("Record as a different transaction") {
        Editor(initial: message) { _ in finished() }
      }
    }.navigationTitle("Review SMS").navigationBarTitleDisplayMode(.inline)
  }
}
