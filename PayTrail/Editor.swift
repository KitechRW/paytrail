import PhotosUI
import SwiftUI
import UIKit

struct RecentRecipients: View {
  @AppStorage("maskNumbers") private var mask = true
  @EnvironmentObject var store: Store
  let route: String
  var title = "Recent recipients"
  let select: (Entry) -> Void
  var body: some View {
    let recent = store.book.recentRecipients(route)
    if !recent.isEmpty {
      Menu {
        ForEach(recent) { entry in
          Button(privateLabel(entry.payee, masked: mask) + " · " + privateLabel(entry.reference, masked: mask)) { select(entry) }
        }
      } label: {
        Label(title, systemImage: "clock")
          .accessibilityLabel("Recent recipients")
          .frame(minHeight: 44)
      }
    }
  }
}

// Selecting a saved entry first opens a read-only summary. Editing is an
// explicit navigation action, separate from receipt reconciliation and Quick Pay.
struct PersonalTransactionDetail: View {
  @EnvironmentObject private var store: Store
  @AppStorage("maskNumbers") private var mask = true
  @State private var entryID: UUID
  @State private var editing = false
  let onDeleted: () -> Void

  init(entryID: UUID, onDeleted: @escaping () -> Void) {
    _entryID = State(initialValue: entryID)
    self.onDeleted = onDeleted
  }

  var body: some View {
    Group {
      if let entry = store.book.entries.first(where: { $0.id == entryID }) {
        detail(entry)
          .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
              Button("Edit") { editing = true }
                .accessibilityIdentifier("personal.transaction.edit")
            }
          }
          .navigationDestination(isPresented: $editing) {
            Editor(initial: entry, onCancel: { editing = false }, onDeleted: {
              editing = false
              onDeleted()
            }) { saved in
              entryID = saved.id
              editing = false
            }.id(entry.id)
          }
      } else {
        ContentUnavailableView("Transaction not found", systemImage: "doc.text")
      }
    }
    .navigationTitle("Transaction")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func detail(_ entry: Entry) -> some View {
    List {
      Section {
        VStack(alignment: .leading, spacing: 8) {
          Text(entry.payee.isEmpty ? "Transaction" : privateLabel(entry.payee, masked: mask))
            .font(.headline).foregroundStyle(.white.opacity(0.9))
          Text(entry.convertedDisplay ?? money(entry.direction == "Expense" ? entry.cost : entry.amount))
            .font(.largeTitle.bold()).minimumScaleFactor(0.6).foregroundStyle(.white)
          HStack {
            Text(entry.direction)
            Spacer()
            Text(entry.status).bold()
          }.font(.subheadline).foregroundStyle(.white)
        }.padding(.vertical, 8)
      }.listRowBackground(pine)
      Section("Transaction details") {
        LabeledContent("Date", value: entry.date.formatted(date: .abbreviated,
          time: entry.balance?.dayOnly == true ? .omitted : .shortened))
        if entry.balance?.dayOnly == true {
          Text("Receipt time was not recorded. Edit to add it if known.").font(.caption).foregroundStyle(.secondary)
        }
        LabeledContent("Method", value: entry.paymentTitle)
        LabeledContent("Account", value: entry.accountLabel)
        if let fee = entry.fee {
          LabeledContent("Principal", value: entry.convertedDisplay ?? money(entry.amount))
          LabeledContent("Charges", value: money(fee))
        }
        if !entry.reference.isEmpty {
          LabeledContent("Reference", value: privateLabel(entry.reference, masked: mask))
        }
        if let reference = entry.paymentReference, !reference.isEmpty {
          LabeledContent("Payment reference", value: privateLabel(reference, masked: mask))
        }
        if !entry.purpose.isEmpty { LabeledContent("Purpose", value: entry.purpose) }
      }
      Section("Category and tags") {
        let category = store.book.name(entry.category)
        let child = store.book.name(entry.child)
        LabeledContent("Category", value: category.isEmpty ? "Uncategorized" : category)
        if !child.isEmpty { LabeledContent("Subcategory", value: child) }
        if let tags = entry.tags, !tags.isEmpty {
          Text(tags.map { "#" + $0 }.joined(separator: "  "))
            .font(.subheadline.weight(.medium)).foregroundStyle(brandAccent)
        }
      }
      if let linked = store.book.entries.first(where: {
        $0.originalPayment == entry.id && $0.direction == "Transfer in"
          && $0.institution == .momo
      }) {
        Section("Linked MoMo receipt") {
          LabeledContent("Received in", value: linked.accountLabel)
          if let id = linked.confirmationID {
            LabeledContent("Transaction ID", value: privateLabel(id, masked: mask))
              .textSelection(.enabled)
          }
          if let balance = linked.balance {
            LabeledContent("Reported balance", value: balance.display)
          }
        }
      }
      Section("Record PDF") {
        TransactionRecordActions(entryID: entry.id)
      }
      Section("Receipt and notes") {
        LabeledContent("Source", value: entry.importedMessage == true ? "SMS" : "Manual")
        if let destination = entry.destinationInstitution { LabeledContent("Destination", value: destination) }
        if let id = entry.confirmationID {
          LabeledContent("Transaction ID", value: privateLabel(id, masked: mask))
            .textSelection(.enabled)
        }
        if let id = entry.externalID {
          LabeledContent("ET ID", value: privateLabel(id, masked: mask))
            .textSelection(.enabled)
        }
        if let balance = entry.balance, entry.status == "Successful" {
          LabeledContent(balance.source.rawValue + " balance", value: balance.display)
        }
        if !entry.notes.isEmpty { Text(entry.notes).font(.subheadline) }
        if let data = entry.receipt, let image = UIImage(data: data) {
          Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Receipt")
        }
      }
    }
  }
}

struct Editor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State private var classified = false
  @State private var timeKnown = false
  @State private var detailPanel: PersonalDetailPanel?
  @State var item: Entry
  @State var amount: String
  @State var photo: PhotosPickerItem?
  @State var problem = ""
  private enum Confirmation: Equatable { case discard, delete }
  @State private var confirmation: Confirmation?
  @State private var initial: Entry
  private let onCancel: (() -> Void)?
  private let onDeleted: (() -> Void)?
  private enum Field: Int { case amount, recipient, reference, purpose, notes }
  @FocusState private var field: Field?
  let done: (Entry) -> Void

  init(initial: Entry, onCancel: (() -> Void)? = nil, onDeleted: (() -> Void)? = nil,
       done: @escaping (Entry) -> Void) {
    _initial = State(initialValue: initial)
    self.onCancel = onCancel
    self.onDeleted = onDeleted
    _item = State(initialValue: initial)
    _amount = State(initialValue: initial.amount == 0 ? "" : String(initial.amount))
    self.done = done
  }

  // Tab navigation retains the editor and its draft (including keyboard
  // state). Explicitly closing a dedicated editor asks before discarding.
  private var hasChanges: Bool {
    if amount != (initial.amount == 0 ? "" : String(initial.amount)) || timeKnown { return true }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    guard let before = try? encoder.encode(initial), let after = try? encoder.encode(item) else { return true }
    return before != after
  }

  private func cancelEditor() {
    if let onCancel { onCancel() } else { dismiss() }
  }

  private func requestCancel() {
    field = nil
    if hasChanges { confirmation = .discard }
    else { cancelEditor() }
  }

  private var manualEKash: Bool {
    item.method == "eKash" && item.importedMessage != true && item.quick != true
      && item.institution != .equity
  }

  private var defaultDirection: String {
    guard item.method == "eKash", !item.incoming else { return item.direction }
    return store.book.eKashDirection(item.reference)
  }
  var original: Entry? { store.book.entries.first { $0.id == item.id } }

  private func convertedEntry(_ rate: Int) -> String {
    var preview = item
    preview.appliedRate = rate
    return preview.convertedDisplay ?? ""
  }

  func save() {
    field = nil
    if item.usdCents != nil && original == nil { item.appliedRate = store.book.exchangeRate }
    item.amount = Int(amount) ?? 0
    if !item.isReturn && item.direction != "Transfer in" { item.originalPayment = nil }
    if item.direction == "Reversal" && item.originalPayment == nil {
      problem = "Select the original payment to reverse."
      return
    }
    item.payee = item.payee.clean
    item.reference = item.reference.clean
    item.purpose = item.purpose.clean
    if item.importedMessage == true && !item.reference.isEmpty
      && recipientNumber(item.reference, method: item.method) == nil
    {
      problem = recipientHint(item.method)
      return
    }
    if (!item.smsOnly || manualEKash) && methods.contains(item.method) && !item.incoming
      && (item.importedMessage != true || item.method == "eKash") && !item.unnumberedEKashReceipt
    {
      if item.method == "eKash" && item.funding == nil {
        problem = "Choose where to pay from."
        return
      }
      guard let number = recipientNumber(item.reference, method: item.method) else {
        problem = recipientHint(item.method)
        field = .reference
        return
      }
      item.reference = number
    }
    if let suffix = item.accountSuffix,
      suffix.range(of: #"^[0-9]{4}$"#, options: .regularExpression) == nil
    {
      problem = "Enter only the last four digits of your account or leave it blank."
      return
    }
    if item.balance?.dayOnly == true && timeKnown {
      let chosenTime = item.date
      item.balance?.date = chosenTime
      item.balance?.dayOnly = false
      item.confirmationDate = item.date
    }
    guard store.book.accepts(item) else {
      problem = "Check the account in Settings. This receipt has not been saved."
      return
    }
    var b = store.book
    if item.repeatsConfirmation(in: b) {
      problem = "This confirmation is already recorded."
      return
    }
    b.entries.removeAll { $0.id == item.id }
    b.entries.append(item)
    guard b.validReturns() else {
      problem = "Check the original payment, date, account and amount already refunded. A payment can only be reversed once."
      return
    }
    if store.save(b) {
      done(item)
    } else {
      problem = store.error ?? "Save failed"
      store.error = nil
    }
  }

  var body: some View {
    Form {
      if item.importedMessage == true {
        Section("SMS • Review before saving") {
          LabeledContent("Status", value: item.status)
          if let provider = item.institution {
            LabeledContent("Institution", value: provider.rawValue)
            if let suffix = item.accountSuffix {
              LabeledContent("Account on receipt", value: "•••• " + suffix)
            }
            if !store.book.accepts(item) {
              Text("This receipt does not match the tracked account. Check Settings before saving.")
                .foregroundStyle(.red)
            }
          }
          if let destination = item.destinationInstitution {
            LabeledContent("Destination", value: destination)
          }
          if let suffix = item.counterpartySuffix {
            LabeledContent(
              item.incoming ? "Sender account" : "Recipient account",
              value: "•••• " + suffix)
          }
          if item.balance?.dayOnly == true {
            Toggle("I know the transaction time", isOn: $timeKnown)
            if timeKnown {
              DatePicker("Time", selection: $item.date, displayedComponents: .hourAndMinute)
            } else {
              Text("This SMS has no time. Same-day balances may need review.").font(.caption)
            }
          }
          if item.status == "Successful", let balance = item.balance {
            LabeledContent(balance.source.rawValue + " balance", value: balance.display)
            Text("For your own transfers, use Transfer on the debit and Transfer in on the credit. Only fees count toward spending.")
              .font(.footnote)
          }
          if let fee = item.fee {
            LabeledContent("Service charge", value: money(fee - (item.smsFee ?? 0)))
            if let sms = item.smsFee { LabeledContent("SMS alert charge", value: money(sms)) }
            if item.status == "Successful", item.direction == "Expense" || item.destinationInstitution != nil, let value = Int(amount),
              value > 0,
              value <= Int.max - fee
            {
              LabeledContent("Total paid", value: money(value + fee))
            }
          }
          if let id = item.confirmationID {
            LabeledContent(
              item.externalID == nil ? "Transaction ID" : "Transaction ID / FT ID", value: id
            ).textSelection(.enabled)
          }
          if let et = item.externalID { LabeledContent("ET ID", value: et).textSelection(.enabled) }
          Text(
            "Check for an existing entry, verify the amount, name and date, then choose a category and save. Missing dates default to now."
          ).font(.footnote)
        }
      }
      Section {
        if item.usdCents != nil {
          let rate = original?.conversionRate ?? store.book.exchangeRate
          let display = convertedEntry(rate)
          Text(display).font(.title3.bold().monospacedDigit())
          Text("Estimated at \(money(rate)) per USD. Only the RWF fee counts toward spending.").font(.footnote)
        } else {
          HStack {
            TextField("Amount", text: $amount).keyboardType(.numberPad)
              .font(.title.bold().monospacedDigit()).accessibilityIdentifier("amount").focused(
                $field, equals: .amount)
            Text("RWF").font(.headline).foregroundStyle(.secondary)
          }.padding(.vertical, 6)
          Picker("Direction", selection: $item.direction) {
            ForEach(directions, id: \.self) { Text($0) }
          }
        }
        if item.balance?.dayOnly == true {
          Text(item.date, style: .date)
        } else {
          DatePicker("Date", selection: $item.date)
        }
        if item.incoming && item.importedMessage != true && item.quick != true {
          Picker("Received in", selection: Binding(
            get: { item.institution ?? .momo },
            set: { source in
              item.method = source == .momo ? "MTN MoMo" : "Bank"
              item.funding = source
              item.templateKey = nil
            }
          )) {
            ForEach(BalanceSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
        } else if item.popupPayment == true || item.destinationInstitution != nil || (item.smsOnly && !manualEKash) {
          LabeledContent("Method", value: item.paymentTitle)
        } else if methods.contains(item.method) {
          Picker("Method", selection: $item.method) { ForEach(methods, id: \.self) { Text(paymentLabel($0)).tag($0) } }
            .onChange(of: item.method) {
              item.templateKey = nil
              item.funding = item.method == "eKash" ? .momo : nil
              if item.importedMessage != true {
                item.reference = ""
                item.payee = ""
              }
            }
          if item.method == "eKash" {
            if manualEKash {
              Picker("Account", selection: $item.funding) {
                Text("MTN MoMo").tag(Optional(BalanceSource.momo))
                Text("Bank of Kigali").tag(Optional(BalanceSource.bk))
              }
              .onAppear { if item.funding == nil { item.funding = .momo } }
            } else {
              LabeledContent("Account", value: item.institution?.rawValue ?? "Unknown")
            }
          }
        } else {
          LabeledContent("Method", value: item.method)
        }
      }
      if item.isReturn {
        Section("Credit received") {
          Picker("Original payment", selection: $item.originalPayment) {
            Text(item.direction == "Refund" ? "Optional" : "Choose").tag(UUID?.none)
            ForEach(store.book.trackedEntries.filter {
              $0.direction == "Expense" && $0.status == "Successful" && $0.id != item.id
            }.sorted { $0.date > $1.date }) { entry in
              Text(entry.payee + " · " + money(entry.amount) + " · " + entry.date.formatted(date: .numeric, time: .omitted))
                .tag(Optional(entry.id))
            }
          }
          Text("Enter the amount actually returned, including any refunded fees. A reversal requires the original account.").font(.footnote)
        }
      }
      if original == nil && item.importedMessage != true {
        Section("MoMo, BK or Equity SMS") {
          SMSPaste()
          NavigationLink("SMS imports") { SMSImports() }
          Text(
            "Copy one payment or receipt SMS in Messages, then paste it here to review the transaction."
          ).font(.footnote)
        }
      }
      Section("Payment details") {
        TextField(
          "Payment reference (optional)",
          text: Binding(
            get: { item.paymentReference ?? "" },
            set: { item.paymentReference = $0.isEmpty ? nil : $0 })
        )
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        VStack(alignment: .leading, spacing: 4) {
          if (!item.smsOnly || manualEKash) && item.importedMessage != true && !item.incoming {
            if item.method == "MTN MoMo" || item.method == "eKash" {
              RecipientContacts(prepare: { field = nil }) { number in
                item.reference = number
                item.payee = number
                field = nil
              }
            }
            RecentRecipients(route: item.route) { entry in
              item.reference = entry.reference
              item.payee = entry.payee
              field = nil
            }
          }
          Text(item.incoming ? "Sender" : "Recipient").font(.caption).foregroundStyle(
            .secondary)
          TextField("Person or business", text: $item.payee)
            .accessibilityIdentifier("recipient").focused($field, equals: .recipient).submitLabel(
              .next
            )
            .onSubmit { field = .reference }
        }
        if item.institution != .equity {
          VStack(alignment: .leading, spacing: 4) {
            Text(item.method == "MoMo Pay" ? "MoMo merchant code" : item.method == "eKash" ? "eKash ID" : "Phone or account number").font(
              .caption
            ).foregroundStyle(.secondary)
            TextField(recipientHint(item.method), text: $item.reference).keyboardType(.phonePad)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .focused($field, equals: .reference).submitLabel(.next)
              .onSubmit { field = .purpose }
            if !item.reference.isEmpty
              && recipientNumber(item.reference, method: item.method) == nil
            {
              Text(recipientHint(item.method)).font(.caption).foregroundStyle(.red)
            } else if item.importedMessage == true && item.reference.isEmpty {
              Text("No complete number in this message.").font(.caption)
            }
          }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text("Purpose").font(.caption).foregroundStyle(.secondary)
          TextField("What is this for?", text: $item.purpose)
            .focused($field, equals: .purpose).submitLabel(.done)
            .onSubmit { field = nil }
        }
      }
      Section {
        PersonalCategoryPicker(parent: nil, selected: item.category,
          expanded: panelBinding($detailPanel, .category), allowsArchivedSelection: original != nil) { group in
          field = nil
          if item.category != group?.id { item.child = nil }
          item.category = group?.id
        }
        if let c = item.category {
          PersonalCategoryPicker(parent: c, selected: item.child,
            expanded: panelBinding($detailPanel, .subcategory), allowsNone: true,
            allowsArchivedSelection: original != nil) { group in
              field = nil
              item.child = group?.id
            }.id(c)
        }
        PersonalTagPicker(tags: Binding(get: { item.tags ?? [] }, set: { item.tags = $0.isEmpty ? nil : $0 }),
          expanded: panelBinding($detailPanel, .tags))
      } header: {
        Text("Categorize transaction")
      }
      Section("User-entered outcome") {
        Picker("Status", selection: $item.status) { ForEach(statuses, id: \.self) { Text($0) } }
        TextField("Notes", text: $item.notes, axis: .vertical).focused($field, equals: .notes)
        PhotosPicker(selection: $photo, matching: .images) {
          Label("Choose receipt", systemImage: "paperclip")
        }
        if let data = item.receipt, let image = UIImage(data: data) {
          Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Receipt")
          Button("Remove receipt", role: .destructive) {
            item.receipt = nil
            photo = nil
          }
        }
      }
      if original != nil {
        Section("Record actions") {
          if !item.smsOnly && item.popupPayment != true {
            Button("Duplicate as pending") {
              item.id = UUID()
              item.date = Date()
              item.receipt = nil
              item.confirmationID = nil
              item.originalPayment = nil
              item.popupPayment = nil
              item.externalID = nil
              item.destinationInstitution = nil
              item.paymentReference = nil
              item.confirmationDate = nil
              item.accountSuffix = nil
              item.balance = nil
              item.fee = nil
              item.importedMessage = nil
              item.status = "Pending"
            }
          }
          Button("Delete transaction", role: .destructive) { confirmation = .delete }
        }
      }
    }
    .navigationTitle(original == nil ? (item.importedMessage == true ? "Review transaction" : "New transaction") : "Edit transaction")
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(true)
    .safeAreaInset(edge: .bottom) {
      WorkspaceFormButton(title: "Save transaction", enabled: item.usdCents != nil || (Int(amount) ?? 0) > 0, action: save)
        .accessibilityIdentifier("personal.transaction.save")
    }
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel", action: requestCancel).accessibilityIdentifier("personal.transaction.cancel")
      }
      ToolbarItemGroup(placement: .keyboard) {
        Button {
          field = Field(rawValue: (field?.rawValue ?? 0) - 1)
        } label: {
          Image(systemName: "chevron.up")
        }.disabled(field == .amount).accessibilityLabel("Previous field")
        Button {
          field = Field(rawValue: (field?.rawValue ?? 0) + 1)
        } label: {
          Image(systemName: "chevron.down")
        }.disabled(field == .notes).accessibilityLabel("Next field")
        Spacer()
        Button("Done") {
          field = nil
          UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }.bold().accessibilityIdentifier("editorDone")
      }
    }
    .onAppear {
      if !classified && original == nil {
        classified = true
        item.direction = defaultDirection
      }
      if original == nil && item.isYegoPayment && item.category == nil {
        item.category =
          store.book.options().first { !$0.archived && $0.name.lowercased() == "transport" }?.id
      }
    }
    .onChange(of: item.reference) { if original == nil { item.direction = defaultDirection } }
    .onChange(of: item.method) { if original == nil { item.direction = defaultDirection } }
    .task(id: photo) {
      guard let photo else { return }
      guard let bytes = try? await photo.loadTransferable(type: Data.self),
        let image = UIImage(data: bytes), let data = image.jpegData(compressionQuality: 0.7),
        data.count <= 2_000_000
      else {
        problem = "Use a smaller receipt image (2 MB maximum)."
        return
      }
      if !Task.isCancelled { item.receipt = data }
    }
    .alert(
      "Check transaction",
      isPresented: Binding(get: { !problem.isEmpty }, set: { _ in problem = "" })
    ) {
      Button("OK") {}
    } message: {
      Text(problem)
    }
    .confirmationDialog(
      confirmation == .delete ? "Delete this transaction?" : "Discard unsaved changes?",
      isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
      titleVisibility: .visible, presenting: confirmation
    ) { action in
      switch action {
      case .discard:
        Button("Discard changes", role: .destructive, action: cancelEditor)
        Button("Keep editing", role: .cancel) {}
      case .delete:
        Button("Delete", role: .destructive) {
          var b = store.book
          b.entries.removeAll { $0.id == item.id }
          if store.save(b) {
            if let onDeleted { onDeleted() } else { dismiss() }
          }
        }
        Button("Cancel", role: .cancel) {}
      }
    } message: { action in
      Text(action == .delete ? "This removes the saved transaction." : "The saved ledger will not be changed.")
    }
  }
}

struct GroupForm: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var group: Grouping
  @State private var target: UUID?
  @State private var confirm = false
  @State private var issue = ""
  var selected: (Grouping) -> Void
  init(group: Grouping, selected: @escaping (Grouping) -> Void) {
    _group = State(initialValue: group)
    self.selected = selected
  }
  func apply(_ b: Ledger, selecting: Bool = false) {
    if store.save(b) {
      if selecting { selected(group) }
      dismiss()
    } else {
      issue = "Check for blank or duplicate names, including moved subcategories."
      store.error = nil
    }
  }
  var body: some View {
    let b = store.book
    let exists = b.groups.contains { $0.id == group.id }
    let used =
      b.entries.contains { $0.category == group.id || $0.child == group.id }
      || !b.options(group.id).isEmpty
    Group {
      Form {
        TextField("Name", text: $group.name).submitLabel(.done)
        if exists { Toggle("Archived", isOn: $group.archived) }
        Button("Save") {
          var next = b
          group.name = group.name.clean
          if let i = next.groups.firstIndex(where: { $0.id == group.id }) {
            next.groups[i] = group
          } else {
            next.groups.append(group)
          }
          apply(next, selecting: true)
        }
        if exists {
          Section {
            if used {
              Picker("Move records and children to", selection: $target) {
                Text("Choose").tag(UUID?.none)
                ForEach(b.options(group.parent).filter { $0.id != group.id && !$0.archived }) { g in
                  Text(g.name).tag(Optional(g.id))
                }
              }
            }
            Button("Delete", role: .destructive) { confirm = true }.disabled(used && target == nil)
          }
        }
        if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
      }.navigationTitle(group.parent == nil ? "Category" : "Subcategory")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
          "Delete and move any linked records?", isPresented: $confirm, titleVisibility: .visible
        ) {
          Button("Delete", role: .destructive) {
            var next = b
            next.replace(group, with: target)
            apply(next)
          }
        }
    }
  }
}
