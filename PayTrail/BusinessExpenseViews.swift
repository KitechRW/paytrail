import PhotosUI
import SwiftUI
import UIKit

enum BusinessNewKind: String, CaseIterable, Hashable {
  case sale = "Sale"
  case expense = "Expense"
}

struct BusinessNewTypeControl: View {
  let kind: BusinessNewKind
  let switchType: () -> Void
  var body: some View {
    Picker("Transaction type", selection: Binding(get: { kind }, set: { selected in
      if selected != kind { switchType() }
    })) {
      ForEach(BusinessNewKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }.pickerStyle(.segmented).accessibilityIdentifier("business.new.kind")
  }
}

enum BusinessRecentRecord: Identifiable {
  case sale(ShopSale)
  case expense(ShopExpense)
  var id: String {
    switch self {
    case .sale(let sale): return "sale-" + sale.id.uuidString
    case .expense(let expense): return "expense-" + expense.id.uuidString
    }
  }
  var date: Date {
    switch self {
    case .sale(let sale): return sale.date
    case .expense(let expense): return expense.date
    }
  }
}

struct BusinessExpenseRow: View {
  let expense: ShopExpense
  @AppStorage("maskNumbers") private var maskNumbers = true
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(privateLabel(expense.details.payee, masked: maskNumbers)).font(.headline)
        Spacer()
        Text("−" + money(expense.amount)).monospacedDigit().fontWeight(.semibold)
          .foregroundStyle(expense.isVoided ? Color.secondary : Color.primary)
      }
      HStack(spacing: 6) {
        Text(expense.isVoided ? "Voided" : expense.details.category.rawValue)
          .font(.subheadline.weight(expense.isVoided ? .medium : .regular))
          .foregroundStyle(.secondary)
        Text("· " + expense.details.payment.rawValue).font(.subheadline).foregroundStyle(.secondary)
        if expense.receipt != nil {
          Image(systemName: "paperclip").font(.caption).foregroundStyle(.secondary)
            .accessibilityLabel("Receipt attached")
        }
      }
      Text(expense.date.formatted(date: .abbreviated, time: .shortened) + " · " + expense.details.recordedBy)
        .font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 3).contentShape(Rectangle())
  }
}

struct BusinessExpenseFilterControls: View {
  @Binding var filters: BusinessExpenseFilters
  var body: some View {
    Section {
      DisclosureGroup("Expense filters" + (filters.hasAdvancedFilters ? " • Active" : "")) {
        Picker("Category", selection: $filters.category) {
          Text("All").tag(ShopExpenseCategory?.none)
          ForEach(ShopExpenseCategory.allCases, id: \.self) { category in
            Text(category.rawValue).tag(Optional(category))
          }
        }
        Picker("Expense status", selection: $filters.status) {
          Text("All").tag("")
          Text("Active").tag("Active")
          Text("Voided").tag("Voided")
        }
        Button("Reset expense filters") {
          let query = filters.query
          filters = BusinessExpenseFilters(query: query)
        }
      }.accessibilityIdentifier("business.expense.filters")
    }
  }
}

struct BusinessExpenseForm: View {
  @ObservedObject var store: BusinessStore
  let original: ShopExpense?
  let close: () -> Void
  let cancel: () -> Void
  let switchToSale: (Bool) -> Void
  let initialDetails: ShopExpenseDetails
  @State private var details: ShopExpenseDetails
  @State private var amountText: String
  @State private var recorder: UUID?
  @State private var editor: UUID
  @State private var receipt: Data?
  @State private var photo: PhotosPickerItem?
  @State private var busy = false
  @State private var loadingPhoto = false
  @State private var visible = false

  init(store: BusinessStore, expenseID: UUID? = nil, close: @escaping () -> Void,
       cancel: @escaping () -> Void, switchToSale: @escaping (Bool) -> Void) {
    self.store = store
    self.close = close
    self.cancel = cancel
    self.switchToSale = switchToSale
    let existing = store.book.expenses?.first { $0.id == expenseID }
    original = existing
    let member = store.book.defaultTeamMember
    let value = existing?.details ?? ShopExpenseDetails(recorderID: member.id, recordedBy: member.name)
    initialDetails = value
    _details = State(initialValue: value)
    _amountText = State(initialValue: existing.map { String($0.amount) } ?? "")
    _recorder = State(initialValue: value.recorderID)
    _editor = State(initialValue: member.id)
    _receipt = State(initialValue: existing?.receipt)
  }

  private var prepared: ShopExpenseDetails? {
    guard let parsed = BusinessSaleMath.parseRWF(amountText), parsed > 0 else { return nil }
    var value = details
    value.amount = parsed
    value.payee = value.payee.clean
    value.note = value.note.clean
    if let member = store.book.teamMembers.first(where: { $0.id == recorder }) {
      // A renamed/removed recorder can stay as the original historical name.
      if original == nil || recorder != initialDetails.recorderID {
        value.recorderID = member.id
        value.recordedBy = member.name
      }
    } else {
      guard original != nil && recorder == initialDetails.recorderID else { return nil }
    }
    guard value.valid, value.date <= Date() else { return nil }
    return value
  }

  private var hasDraft: Bool {
    details != initialDetails || !amountText.isEmpty || receipt != nil || recorder != initialDetails.recorderID
  }

  private var canSave: Bool {
    guard !busy, !loadingPhoto, let value = prepared else { return false }
    if let original {
      return !original.isVoided && (value != original.details || receipt != original.receipt)
        && store.book.teamMembers.contains(where: { $0.id == editor })
    }
    return store.book.teamMembers.contains(where: { $0.id == recorder })
  }

  var body: some View {
    Form {
      if original == nil {
        Section {
          BusinessNewTypeControl(kind: .expense) { switchToSale(hasDraft) }
        }
      }
      Section {
        HStack {
          Text("RWF").font(.headline).foregroundStyle(.secondary)
          Spacer()
          TextField("0", text: $amountText).keyboardType(.numberPad)
            .font(.largeTitle.bold()).monospacedDigit().multilineTextAlignment(.trailing)
            .accessibilityIdentifier("business.expense.amount")
        }
        DatePicker("Date", selection: $details.date, in: ...Date(),
          displayedComponents: [.date, .hourAndMinute])
        Picker("Category", selection: $details.category) {
          ForEach(ShopExpenseCategory.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
      } footer: {
        if details.category.isInventory {
          Text("Record money paid for stock for resale here, then receive quantities separately in Catalog. Inventory purchases are cash outflow, not operating expenses; sold product costs are recognised separately.")
        } else {
          Text("Record an actual paid business expense. For consumables used during services, choose Supplies, not Inventory purchase.")
        }
      }
      Section("Payment") {
        TextField("Paid to / supplier", text: $details.payee)
          .textInputAutocapitalization(.words)
          .accessibilityIdentifier("business.expense.payee")
        Picker("Payment method", selection: $details.payment) {
          ForEach(ShopExpensePayment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Picker("Recorded by", selection: $recorder) {
          if let original, !store.book.teamMembers.contains(where: { $0.id == original.details.recorderID }) {
            Text(original.details.recordedBy + " (original)").tag(original.details.recorderID)
          }
          ForEach(store.book.teamMembers) { Text($0.name).tag(Optional($0.id)) }
        }
        if original != nil {
          Picker("Updated by", selection: $editor) {
            ForEach(store.book.teamMembers) { Text($0.name).tag($0.id) }
          }
        }
      }
      Section("Notes & receipt") {
        TextField("Note · optional", text: $details.note, axis: .vertical).lineLimit(2...5)
        if original?.receipt == nil {
          PhotosPicker(selection: $photo, matching: .images) {
            Label(receipt == nil ? "Choose receipt" : "Change receipt", systemImage: "paperclip")
          }
        }
        if loadingPhoto { ProgressView() }
        if let receipt, let image = UIImage(data: receipt) {
          Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Expense receipt")
          if original?.receipt == nil {
            Button("Remove attachment", role: .destructive) { self.receipt = nil; photo = nil }
          }
        }
        if original?.receipt != nil {
          Text("The original supporting receipt is protected.").font(.caption).foregroundStyle(.secondary)
        }
      }
      if original != nil {
        Section {
          Text("Editing requires device authentication. Previous details and the original receipt remain in activity history.")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
    .disabled(busy)
    .navigationTitle(original == nil ? "New expense" : "Edit expense")
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(true)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: cancel).disabled(busy) }
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
      }
    }
    .safeAreaInset(edge: .bottom) {
      WorkspaceFormButton(title: original == nil ? "Save expense" : "Save changes",
        enabled: canSave, action: save)
    }
    .onAppear { visible = true }
    .onDisappear { visible = false }
    .task(id: photo) {
      guard let photo else { return }
      loadingPhoto = true
      defer { loadingPhoto = false }
      guard let bytes = try? await photo.loadTransferable(type: Data.self),
        bytes.count <= 20_000_000, let image = UIImage(data: bytes),
        let encoded = image.jpegData(compressionQuality: 0.7), encoded.count <= 2_000_000 else {
        store.error = "Use a smaller receipt image (2 MB maximum)."
        return
      }
      if !Task.isCancelled { receipt = encoded }
    }
  }

  private func save() {
    guard canSave, let value = prepared else { return }
    if let original {
      busy = true
      Task { @MainActor in
        defer { busy = false }
        guard await authorize("Edit Business expense") else {
          store.error = "Device authentication required. Expense is unchanged."
          return
        }
        guard visible else { return }
        guard store.book.expenses?.first(where: { $0.id == original.id }) == original,
          let actor = store.book.teamMembers.first(where: { $0.id == editor }) else {
          store.error = "Expense changed. Close and reopen it before editing."
          return
        }
        var next = store.book
        guard next.editExpense(original.id, details: value, receipt: receipt, actor: actor) else {
          store.error = "Could not edit expense. No records changed."
          return
        }
        if store.save(next) { close() }
      }
    } else {
      guard let actor = store.book.teamMembers.first(where: { $0.id == recorder }) else { return }
      var next = store.book
      guard next.addExpense(value, receipt: receipt, actor: actor) else {
        store.error = "Check the expense details. Nothing was saved."
        return
      }
      if store.save(next) { close() }
    }
  }
}

struct BusinessExpenseDetail: View {
  @ObservedObject var store: BusinessStore
  let expenseID: UUID
  let openEdit: () -> Void
  @AppStorage("maskNumbers") private var maskNumbers = true
  @State private var voiding = false
  @State private var reason = ""
  @State private var busy = false
  @State private var actorID: UUID?
  @State private var visible = false
  private var expense: ShopExpense? { store.book.expenses?.first { $0.id == expenseID } }

  var body: some View {
    Group {
      if let expense {
        List {
          Section {
            VStack(alignment: .leading, spacing: 8) {
              Text(privateLabel(expense.details.payee, masked: maskNumbers))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
              Text(money(expense.amount)).font(.largeTitle.bold()).foregroundStyle(.white)
              if expense.isVoided {
                Text("Voided · excluded from totals").font(.caption.weight(.medium)).foregroundStyle(.white)
              } else {
                Text(expense.details.category.rawValue).font(.subheadline).foregroundStyle(.white.opacity(0.85))
              }
            }.padding(.vertical, 8)
          }.listRowBackground(pine)
          Section("Expense details") {
            fields(expense.details)
            if expense.details.category.isInventory {
              Text("Inventory purchase is a cash outflow. It does not change stock quantities or reduce profit twice.")
                .font(.footnote).foregroundStyle(.secondary)
            }
          }
          if let data = expense.receipt, let image = UIImage(data: data) {
            Section("Supporting receipt") {
              Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Expense receipt")
            }
          }
          if !expense.isVoided {
            Section {
              Button("Edit expense", action: openEdit)
              if store.book.teamMembers.count > 1 {
                Picker("Action by", selection: $actorID) {
                  ForEach(store.book.teamMembers) { Text($0.name).tag(Optional($0.id)) }
                }
              }
              Button("Void expense", role: .destructive) { reason = ""; voiding = true }
            } footer: {
              Text("Void only an incorrect expense. The original record, receipt and history are retained; the voided amount is excluded from financial totals. A real payment is not reversed.")
            }
          }
          Section("Activity") {
            if let event = expense.voided {
              VStack(alignment: .leading, spacing: 4) {
                Text("Voided").font(.headline)
                Text(event.reason)
                Text(event.actorName + " · " + event.date.formatted(date: .abbreviated, time: .shortened))
                  .font(.caption).foregroundStyle(.secondary)
              }.padding(.vertical, 3)
            }
            ForEach((expense.revisions ?? []).reversed()) { event in
              DisclosureGroup {
                fields(event.previous)
                if event.receiptAdded { Text("Supporting receipt added").font(.caption).foregroundStyle(.secondary) }
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  Text("Edited").font(.headline)
                  Text(event.actorName + " · " + event.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
                  Text("Previous details").font(.caption).foregroundStyle(.secondary)
                }
              }
            }
            Text("Created " + expense.createdAt.formatted(date: .abbreviated, time: .shortened))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
      } else {
        ContentUnavailableView("Expense not found", systemImage: "doc.text")
      }
    }
    .navigationTitle("Expense").navigationBarTitleDisplayMode(.inline)
    .disabled(busy)
    .onAppear { visible = true; if actorID == nil { actorID = store.book.defaultTeamMemberID } }
    .onDisappear { visible = false }
    .alert("Void this expense?", isPresented: $voiding) {
      TextField("Reason", text: $reason)
      Button("Void expense", role: .destructive, action: voidExpense).disabled(reason.clean.isEmpty)
      Button("Cancel", role: .cancel) {}
    } message: { Text("The record remains in history. Device authentication is required.") }
  }

  @ViewBuilder private func fields(_ value: ShopExpenseDetails) -> some View {
    LabeledContent("Amount", value: money(value.amount))
    LabeledContent("Date", value: value.date.formatted(date: .abbreviated, time: .shortened))
    LabeledContent("Category", value: value.category.rawValue)
    LabeledContent("Paid to", value: privateLabel(value.payee, masked: maskNumbers))
    LabeledContent("Payment", value: value.payment.rawValue)
    LabeledContent("Recorded by", value: value.recordedBy)
    if !value.note.isEmpty { Text(value.note).font(.subheadline) }
  }

  private func voidExpense() {
    guard let expense, !expense.isVoided, !reason.clean.isEmpty else { return }
    let note = reason.clean
    busy = true
    Task { @MainActor in
      defer { busy = false }
      guard await authorize("Void Business expense") else {
        store.error = "Device authentication required. Expense is unchanged."
        return
      }
      guard visible else { return }
      guard store.book.expenses?.first(where: { $0.id == expenseID }) == expense,
        let actor = store.book.teamMembers.first(where: { $0.id == actorID }) else {
        store.error = "Expense changed. Reopen it before voiding."
        return
      }
      var next = store.book
      guard next.voidExpense(expenseID, reason: note, actor: actor) else {
        store.error = "Enter a reason of up to 500 characters. No records changed."
        return
      }
      _ = store.save(next)
    }
  }
}
