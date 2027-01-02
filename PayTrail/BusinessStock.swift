import SwiftUI
import UIKit

enum BusinessRoute: Hashable {
  case sale(UUID)
  case product(UUID)
  case form(BusinessModal)
  case insights
  case editSale(UUID)
  case team
  case teamMember(UUID?)
  case expense(UUID)
  case expenseForm(UUID?)
}
enum BusinessModal: Hashable {
  case sale
  case newProduct(String, Bool)
  case editProduct(UUID)
  case stock(UUID, BusinessStockMode)
  case bulk
}

struct BusinessProductSearch: View {
  @Binding var query: String
  let canAdd: Bool
  var productsOnly = false
  var prompt: String? = nil
  var addType: String? = nil
  let add: () -> Void
  var body: some View {
    SearchAddField(query: $query, canAdd: canAdd,
      addLabel: "Add " + (addType.map { $0 + " " } ?? "") + query.clean,
      addID: "business.product.inlineAdd", add: add) {
      TextField(prompt ?? (productsOnly ? "Search products" : "Search products or services"), text: $query)
        .textInputAutocapitalization(.words).autocorrectionDisabled()
        .accessibilityIdentifier("business.product.search")
    }
  }
}

// Keep the status icon close to the label, in the app's existing green.
struct BusinessLowStockLabel: View {
  let text: String
  var body: some View {
    HStack(spacing: 2) {
      Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
      Text(text)
    }.accessibilityElement(children: .combine)
  }
}

struct BusinessProductRow: View {
  let product: ShopProduct
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline) {
        Text(product.name).font(.headline)
        Spacer()
        Text(!product.tracksStock ? money(product.price) : product.stockNeedsCount == true ? "Needs count" :
          "\(product.quantity.formatted()) \(product.unit)")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(product.tracksStock && product.stockNeedsCount == true ? Color.orange : Color.primary)
      }
      if product.tracksStock {
        Text("Cost \(money(product.cost)) · Sell \(money(product.price))")
          .font(.subheadline).foregroundStyle(.secondary)
      } else {
        Label(product.durationMinutes.map { "\($0) min" } ?? "Service", systemImage: "sparkles")
          .font(.caption).foregroundStyle(.secondary)
      }
      if product.tracksStock && product.quantity <= product.lowStock && product.stockNeedsCount != true {
        BusinessLowStockLabel(text: "Low stock")
          .font(.caption).foregroundStyle(brandAccent)
      }
      if let latest = product.latestStockActivity {
        Text("Updated \(latest.date.formatted(date: .abbreviated, time: .shortened)) · \(latest.actorName)")
          .font(.caption2).foregroundStyle(.secondary)
      }
    }.padding(.vertical, 4)
  }
}

struct BusinessProductCard: View {
  let product: ShopProduct

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 8) {
        Text(product.name).font(.headline).foregroundStyle(.primary)
          .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
          .foregroundStyle(pine)
          .frame(width: 28, height: 28)
          .background(pine.opacity(0.10), in: Circle())
      }
      Text(product.tracksStock ?
        (product.stockNeedsCount == true ? "Needs stock count" :
          "\(product.quantity.formatted()) \(product.unit) on hand") :
        (product.durationMinutes.map { "\($0) min service" } ?? "Service"))
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(product.stockNeedsCount == true ? Color.orange : pine)
        .lineLimit(1)
      Text("Sell \(money(product.price))" +
        (product.tracksStock ? " · Cost \(money(product.cost))" : ""))
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        .minimumScaleFactor(0.8)
      Spacer(minLength: 0)
      if product.tracksStock && product.quantity <= product.lowStock && product.stockNeedsCount != true {
        BusinessLowStockLabel(text: "Low stock")
          .font(.caption2).foregroundStyle(brandAccent)
      } else if let latest = product.latestStockActivity {
        Text("Updated by \(latest.actorName)")
          .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
    .background(Color(uiColor: .secondarySystemGroupedBackground),
      in: RoundedRectangle(cornerRadius: 17))
    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(pine.opacity(0.12)))
    .contentShape(RoundedRectangle(cornerRadius: 17))
  }
}

struct BusinessSaleProductCard: View {
  let product: ShopProduct

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        Text(product.name).font(.headline).foregroundStyle(.primary)
          .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(pine)
      }
      Spacer(minLength: 0)
      Text(money(product.price)).font(.title3.weight(.semibold))
        .foregroundStyle(pine).monospacedDigit()
      Text(product.tracksStock ?
        (product.stockNeedsCount == true ? "Stock needs count" :
          "\(product.quantity.formatted()) \(product.unit) on hand") :
        (product.durationMinutes.map { "\($0) min service" } ?? "Service"))
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
    .padding(15)
    .frame(width: 220)
    .frame(minHeight: 126, alignment: .topLeading)
    .background(Color(uiColor: .secondarySystemGroupedBackground),
      in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(pine.opacity(0.12)))
    .contentShape(RoundedRectangle(cornerRadius: 16))
  }
}

struct BusinessProductDetail: View {
  @Environment(\.dismiss) private var dismiss
  @State private var confirmRemoval = false
  @State private var selectedProductID: UUID?
  @ObservedObject var store: BusinessStore
  let productID: UUID
  let open: (BusinessModal) -> Void
  private var currentID: UUID { selectedProductID ?? productID }

  private func neighboringProducts(_ product: ShopProduct) -> [ShopProduct] {
    guard !product.isArchived else { return [product] }
    return store.book.enabledCatalogItems.filter { $0.tracksStock == product.tracksStock }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  private func move(_ offset: Int, from product: ShopProduct) {
    let siblings = neighboringProducts(product)
    guard let index = siblings.firstIndex(where: { $0.id == product.id }),
      siblings.indices.contains(index + offset) else { return }
    confirmRemoval = false
    selectedProductID = siblings[index + offset].id
  }

  var body: some View {
    if let product = store.book.products.first(where: { $0.id == currentID }) {
      List {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            Text(product.name).font(.headline).foregroundStyle(.white.opacity(0.88))
            Text(!product.tracksStock ? money(product.price) :
              product.stockNeedsCount == true ? "Needs count" :
              "\(product.quantity.formatted()) \(product.unit)")
              .font(.largeTitle.bold()).foregroundStyle(.white)
              .minimumScaleFactor(0.6)
            if !product.tracksStock {
              Label(product.durationMinutes.map { "\($0) min" } ?? "Service", systemImage: "sparkles")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
            } else if let latest = product.latestStockActivity {
              Text("Last stock update: \(latest.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
              Label(latest.actorName, systemImage: "person.crop.circle")
                .font(.caption.weight(.medium)).foregroundStyle(.white)
            } else {
              Text("No recorded stock activity yet.").font(.caption).foregroundStyle(.white.opacity(0.85))
            }
            let siblings = neighboringProducts(product)
            if siblings.count > 1, let index = siblings.firstIndex(where: { $0.id == product.id }) {
              HStack(spacing: 7) {
                Image(systemName: "hand.draw")
                Text("Swipe to browse")
                Spacer()
                Text("\(index + 1) / \(siblings.count)").monospacedDigit()
              }.font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).padding(.top, 6)
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 9)
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
              let horizontal = value.translation.width
              if abs(horizontal) > abs(value.translation.height) * 1.3 {
                move(horizontal < 0 ? 1 : -1, from: product)
              }
            })
            .accessibilityAction(named: Text("Next product")) { move(1, from: product) }
            .accessibilityAction(named: Text("Previous product")) { move(-1, from: product) }
        }.listRowBackground(pine)
        if product.tracksStock && store.book.productsEnabled && !product.isArchived {
          Section {
            HStack(spacing: 10) {
              detailAction("Receive", icon: "arrow.down.to.line", enabled: product.stockNeedsCount != true) {
                open(.stock(product.id, .receive))
              }
              detailAction("Adjust stock", icon: "checkmark.circle", enabled: true) {
                open(.stock(product.id, .count))
              }
            }
            if product.stockNeedsCount == true {
              Text("Count actual stock before receiving more.").font(.caption).foregroundStyle(.orange)
            }
          }
        }
        Section(product.tracksStock ? "Product details" : "Service details") {
          if product.tracksStock {
            LabeledContent("Unit", value: product.unit)
            LabeledContent("Purchase cost", value: money(product.cost))
            LabeledContent("Low stock alert", value: product.lowStock.formatted())
          } else if let duration = product.durationMinutes {
            LabeledContent("Duration", value: "\(duration) min")
          }
          LabeledContent("Selling price", value: money(product.price))
          Button { open(.editProduct(product.id)) } label: {
            HStack(spacing: 10) {
              Image(systemName: "pencil").foregroundStyle(pine)
                .frame(width: 34, height: 34)
                .background(pine.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
              Text(product.tracksStock ? "Edit product" : "Edit service").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
              Spacer()
              Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(product.isArchived)
          if product.isArchived {
            Text("Archived · historical records retained").font(.caption).foregroundStyle(.secondary)
            Button {
              var next = store.book
              guard next.restoreCatalogItem(product.id, actor: next.defaultTeamMember) else {
                store.error = "This item cannot be restored. Check the active catalog."
                return
              }
              _ = store.save(next)
            } label: { Label("Restore to catalog", systemImage: "arrow.uturn.backward.circle") }
              .accessibilityIdentifier("business.catalog.restore")
          }
        }
        if !product.tracksStock {
          serviceSales(product)
        }
        Section("Activity") {
          if (product.activity ?? []).isEmpty {
            Text(product.tracksStock ? "New product and stock changes will appear here. Earlier changes were not recorded." : "New service sales and edits will appear here.")
              .font(.subheadline).foregroundStyle(.secondary)
          }
          ForEach((product.activity ?? []).reversed()) { event in
            HStack(alignment: .top, spacing: 12) {
              Image(systemName: event.kind.icon).foregroundStyle(event.needsCount ? Color.orange : pine)
                .frame(width: 30, height: 32)
                .background(pine.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
              VStack(alignment: .leading, spacing: 4) {
                Text(!product.tracksStock && event.kind == .created ? "Service created" :
                  !product.tracksStock && event.kind == .edited ? "Service edited" : event.kind.label)
                  .font(.subheadline.weight(.semibold))
                if event.kind.affectsStock {
                  Text(event.needsCount ? "Recorded stock remains unverified" :
                    "\(event.before.formatted()) → \(event.after.formatted())")
                    .font(.subheadline)
                }
                if !event.detail.isEmpty { Text(event.detail).font(.caption).foregroundStyle(.secondary) }
                Text("\(event.actorName) · \(event.date.formatted(date: .abbreviated, time: .shortened))")
                  .font(.caption2).foregroundStyle(.secondary)
              }
              Spacer(minLength: 0)
              if let id = event.saleID, store.book.sales.contains(where: { $0.id == id }) {
                NavigationLink(value: BusinessRoute.sale(id)) {
                  Image(systemName: "arrow.up.right").font(.caption)
                }.accessibilityLabel("View sale")
              }
            }.padding(.vertical, 4)
          }
        }
        Section("Browse products") {
          ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
              ForEach(neighboringProducts(product)) { item in
                Button { selectedProductID = item.id } label: {
                  VStack(alignment: .leading, spacing: 5) {
                    Text(item.name).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(item.tracksStock ? "\(item.quantity.formatted()) \(item.unit)" : money(item.price))
                      .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    if item.tracksStock { Text(money(item.price)).font(.caption2.bold()).foregroundStyle(pine) }
                  }.padding(10).frame(width: 132, height: 76, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(pine.opacity(item.id == product.id ? 0.65 : 0.12), lineWidth: item.id == product.id ? 1.5 : 1))
                }.buttonStyle(.plain)
              }
            }.padding(.vertical, 3)
          }.scrollIndicators(.hidden)
        }
        if !product.isArchived {
          Section {
            Button(role: .destructive) { confirmRemoval = true } label: {
              Label("Delete " + product.typeLabel.lowercased(), systemImage: "trash")
            }
            .disabled(store.book.productRemovalBlock(product) != nil)
            .accessibilityIdentifier("business.catalog.delete")
          } footer: {
            Text(store.book.productRemovalBlock(product) ??
              (store.book.removalPreservesHistory(product) ?
                "This item will be archived, preserving all sales and stock activity." :
                "This unused item can be permanently deleted."))
          }
        }
      }.id(currentID).navigationTitle(product.typeLabel).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this " + product.typeLabel.lowercased() + "?",
          isPresented: $confirmRemoval, titleVisibility: .visible) {
          Button(store.book.removalPreservesHistory(product) ? "Archive item" : "Delete item",
            role: .destructive) {
            var next = store.book
            guard next.removeCatalogItem(product.id, actor: next.defaultTeamMember) else {
              store.error = "This item can no longer be safely removed."
              return
            }
            if store.save(next) { dismiss() }
          }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text(store.book.removalPreservesHistory(product) ?
            "The item will no longer be available for new sales. Historical activity remains." :
            "This unused item will be permanently deleted.")
        }
    } else {
      ContentUnavailableView("Product not found", systemImage: "shippingbox")
    }
  }

  private func serviceSales(_ product: ShopProduct) -> some View {
    let sales = store.book.sales(for: product.id)
    return Section("Service sales") {
      LabeledContent("Recorded revenue", value: money(store.book.revenue(for: product.id)))
      if sales.isEmpty {
        Text("No sales recorded yet.").font(.subheadline).foregroundStyle(.secondary)
      }
      ForEach(sales) { sale in
        NavigationLink(value: BusinessRoute.sale(sale.id)) {
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text(sale.customer).font(.headline)
              Spacer()
              Text(money(store.book.revenue(for: product.id, in: sale))).font(.subheadline.bold())
            }
            let names = Array(Set((sale.items ?? []).filter { $0.productID == product.id }
              .compactMap(\.performerName))).sorted()
            Text(sale.date.formatted(date: .abbreviated, time: .shortened)
              + (names.isEmpty ? "" : " · " + names.joined(separator: ", ")))
              .font(.caption).foregroundStyle(.secondary)
          }.padding(.vertical, 3)
        }
      }
    }
  }

  private func detailAction(_ text: String, icon: String, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        Image(systemName: icon).font(.title3.weight(.semibold))
        Text(text).font(.caption.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
      }.frame(maxWidth: .infinity, minHeight: 60)
        .foregroundStyle(enabled ? pine : Color.secondary)
        .background(pine.opacity(enabled ? 0.12 : 0.04),
          in: RoundedRectangle(cornerRadius: 14))
    }.buttonStyle(.plain).disabled(!enabled)
  }
}

struct BusinessSaleDetail: View {
  @ObservedObject var store: BusinessStore
  @AppStorage("maskNumbers") private var mask = true
  @State private var confirmCancellation = false
  @State private var cancellationReason = ""
  let saleID: UUID
  var openEdit: () -> Void = {}
  var body: some View {
    if let sale = store.book.sales.first(where: { $0.id == saleID }) {
      List {
        Section {
          VStack(alignment: .leading, spacing: 8) {
            Text(sale.customer).font(.headline).foregroundStyle(.white.opacity(0.9))
            Text(money(sale.total)).font(.largeTitle.bold()).foregroundStyle(.white)
            if sale.isCancelled {
              Label("Cancelled", systemImage: "xmark.circle")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            } else {
              HStack {
                Text("Paid \(money(sale.paid))")
                Spacer()
                Text("Due \(money(sale.balanceDue))").bold()
              }.font(.subheadline).foregroundStyle(.white)
            }
          }.padding(.vertical, 8)
        }.listRowBackground(pine)
        Section("Sale details") {
          LabeledContent("Date", value: sale.date.formatted(date: .abbreviated, time: .shortened))
          LabeledContent("Recorded by", value: sale.seller.isEmpty ? "Not recorded" : sale.seller)
          LabeledContent("Payment") {
            if sale.payment == "Credit" { BusinessCreditBadge() }
            else { Text(sale.payment).foregroundStyle(.secondary) }
          }
          if let phone = sale.customerPhone, !phone.isEmpty { LabeledContent("Phone", value: privateLabel(phone, masked: mask)) }
          if sale.payment == "Credit" && !sale.isCancelled {
            NavigationLink("Credit and repayments") {
              if let customer = (store.book.customers ?? []).first(where: { $0.id == sale.customerID }) {
                CustomerCreditHistory(store: store, customer: customer)
              } else {
                CustomerCreditHistory(store: store, legacySaleID: sale.id)
              }
            }
          }
        }
        Section("Items sold") {
          if (sale.items ?? []).isEmpty { Text("Item details were not recorded.").foregroundStyle(.secondary) }
          ForEach(sale.items ?? []) { item in
            VStack(alignment: .leading, spacing: 4) {
              HStack {
                Text(item.productName).font(.headline)
                Spacer()
                if let price = item.unitPrice, let amount = BusinessSaleMath.amount(quantity: item.quantity, price: price) {
                  Text(money(amount)).bold()
                }
              }
              if item.isService == true {
                let sessions = item.quantity == 1 ? "Service" : "\(item.quantity.formatted()) sessions"
                Text(sessions + (item.performerName.map { " · Served by " + $0 } ?? ""))
                  .font(.caption).foregroundStyle(.secondary)
              } else {
                Text("\(item.quantity.formatted()) × \(item.unitPrice.map(money) ?? "Price not recorded")")
                  .font(.caption).foregroundStyle(.secondary)
                if item.stockPending == true && !sale.isCancelled { Text("Stock needs count").font(.caption).foregroundStyle(.orange) }
              }
            }
          }
        }
        Section("Payment history") {
          if let payments = BusinessReceiptData.payments(for: sale) {
            if payments.isEmpty {
              Text("No payment recorded.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(payments) { payment in
              NavigationLink {
                BusinessPaymentDetail(store: store, saleID: sale.id, paymentID: payment.id)
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  HStack { Text(payment.method); Spacer(); Text(money(payment.amount)).bold() }
                  Text(payment.date.formatted(date: .abbreviated, time: .shortened)
                    + (payment.isInitial ? " · Initial payment" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                  if let reference = payment.reference {
                    Text(privateLabel(reference, masked: mask)).font(.caption).foregroundStyle(.secondary)
                  }
                  if let transaction = payment.transactionID {
                    Text(privateLabel(transaction, masked: mask)).font(.caption).foregroundStyle(.secondary)
                  }
                }
              }.accessibilityIdentifier("business.sale.paymentDetail")
            }
          } else {
            Text("Payment history is inconsistent. A receipt cannot be issued.").font(.subheadline)
              .foregroundStyle(.secondary)
          }
        }
        Section {
          BusinessReceiptActions(store: store, saleID: sale.id)
        } footer: {
          Text("Export or share a local PDF. The receipt records only money received and includes payment references. Unpaid or cancelled sales produce a sale record, not a receipt.")
        }
        if let cancelled = sale.cancellation {
          Section("Cancellation") {
            LabeledContent("Cancelled by", value: cancelled.actorName)
            LabeledContent("Date", value: cancelled.date.formatted(date: .abbreviated, time: .shortened))
            Text(cancelled.reason).font(.subheadline)
            Text("Excluded from sales, collections and outstanding credit.").font(.caption).foregroundStyle(.secondary)
          }
        } else {
          Section {
            Button(action: openEdit) {
              Label("Edit sale", systemImage: "pencil").foregroundStyle(sale.canEdit ? brandAccent : Color.secondary)
            }.disabled(!sale.canEdit).accessibilityIdentifier("business.sale.edit")
            if sale.canEdit, store.book.cancellationBlock(sale) == nil {
              TextField("Reason for cancellation", text: $cancellationReason)
              Button(role: .destructive) { confirmCancellation = true } label: {
                Label("Cancel sale", systemImage: "xmark.circle")
              }.disabled(cancellationReason.clean.isEmpty).accessibilityIdentifier("business.sale.cancel")
            } else {
              Button(role: .destructive) {} label: {
                Label("Cancel sale", systemImage: "xmark.circle")
              }.disabled(true).accessibilityIdentifier("business.sale.cancel")
            }
          } footer: {
            Text(store.book.cancellationBlock(sale) ??
              "Cancel an unpaid sale only before payment or a later stock count. Items actually deducted will return to stock.")
          }
        }
        if let edits = sale.edits, !edits.isEmpty {
          Section("Edit history") {
            ForEach(edits.reversed()) { edit in
              VStack(alignment: .leading, spacing: 4) {
                Text(edit.detail).font(.subheadline)
                Text(edit.actorName + " · " + edit.date.formatted(date: .abbreviated, time: .shortened))
                  .font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }
      }.navigationTitle("Sale").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Cancel this unpaid sale?", isPresented: $confirmCancellation,
          titleVisibility: .visible) {
          Button("Confirm cancellation", role: .destructive) {
            var next = store.book
            guard next.cancelSale(sale.id, reason: cancellationReason, actor: next.defaultTeamMember) else {
              store.error = "The sale has changed or its stock can no longer be reversed safely."
              return
            }
            if store.save(next) { cancellationReason = "" }
          }
          Button("Keep sale", role: .cancel) {}
        } message: {
          Text("The original sale and reason remain in history, but it will no longer contribute to sales or outstanding credit.")
        }
    } else {
      ContentUnavailableView("Sale not found", systemImage: "cart")
    }
  }
}

// Dedicated edit screen; financial amounts, inventory, payment and item snapshots are read-only.
struct BusinessSaleEdit: View {
  @ObservedObject var store: BusinessStore
  let saleID: UUID
  let close: () -> Void
  let cancel: () -> Void
  @State private var saleDate: Date
  @State private var customer: String
  @State private var phone: String
  @State private var memberID: UUID?
  @State private var originalRecorder: String
  init(store: BusinessStore, saleID: UUID, close: @escaping () -> Void,
       cancel: @escaping () -> Void) {
    self.store = store; self.saleID = saleID; self.close = close; self.cancel = cancel
    let sale = store.book.sales.first { $0.id == saleID } ?? ShopSale()
    _saleDate = State(initialValue: sale.date)
    _customer = State(initialValue: sale.customer)
    _phone = State(initialValue: sale.customerPhone ?? "")
    _memberID = State(initialValue: nil)
    _originalRecorder = State(initialValue: sale.seller)
  }
  private var sale: ShopSale? { store.book.sales.first { $0.id == saleID } }
  private var valid: Bool {
    sale?.canEdit == true && !customer.clean.isEmpty &&
      (sale?.payment != "Credit" || customer.clean.localizedCaseInsensitiveCompare("Walk-in") != .orderedSame)
  }
  var body: some View {
    Form {
      Section("Sale details") {
        DatePicker("Date", selection: $saleDate, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
        TextField("Customer", text: $customer).textInputAutocapitalization(.words)
        TextField("Phone · optional", text: $phone).keyboardType(.phonePad)
        Picker("Recorded by", selection: $memberID) {
          Text(originalRecorder.isEmpty ? "Keep existing" : originalRecorder).tag(UUID?.none)
          ForEach(store.book.teamMembers) { member in Text(member.name).tag(Optional(member.id)) }
        }
      }
      if let sale {
        Section {
          LabeledContent("Total", value: money(sale.total))
          LabeledContent("Payment", value: sale.payment)
          ForEach(sale.items ?? []) { item in
            LabeledContent(item.productName, value: item.quantity.formatted())
          }
        } header: { Text("Protected records") } footer: {
          Text("Payment type, amounts and sold items are locked to preserve the original inventory and ledger. Cancel an unpaid sale and record a replacement if those details are wrong.")
        }
      }
      if sale?.canEdit != true {
        Text("This sale can no longer be edited.").foregroundStyle(.secondary)
      }
    }
    .navigationTitle("Edit sale").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden(true)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: cancel) }
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
      }
    }
    .safeAreaInset(edge: .bottom) { BusinessFormButton("Save changes", enabled: valid, action: save) }
  }
  private func save() {
    guard valid else { return }
    var next = store.book
    let recorder = next.teamMembers.first(where: { $0.id == memberID })?.name ?? originalRecorder
    guard next.editUnpaidSale(saleID, saleDate: saleDate, customer: customer, phone: phone,
      recordedBy: recorder, actor: next.defaultTeamMember) else {
      store.error = "The sale can no longer be safely edited."
      return
    }
    if store.save(next) { close() }
  }
}

// Shared product field model keeps create and edit validation consistent.
struct BusinessProductDraft {
  var product: ShopProduct
  var price: String
  var cost: String
  var low: String
  var duration: String
  init(product: ShopProduct, new: Bool) {
    self.product = product
    price = new ? "" : String(product.price)
    cost = new ? "" : String(product.cost)
    low = new ? "0" : String(product.lowStock)
    duration = product.durationMinutes.map(String.init) ?? ""
  }
  func validated(against products: [ShopProduct]) -> ShopProduct? {
    var value = product
    value.name = product.name.clean; value.unit = product.unit.clean
    let parsedCost = product.tracksStock ? BusinessSaleMath.parseRWF(cost) : product.cost
    if !product.tracksStock {
      if !duration.clean.isEmpty {
        guard let minutes = Int(duration.clean), (1...1440).contains(minutes) else { return nil }
        value.durationMinutes = minutes
      } else { value.durationMinutes = nil }
      if value.unit.isEmpty { value.unit = "service" }
    } else { value.durationMinutes = nil }
    let parsedLow = product.tracksStock ? Double(low.replacingOccurrences(of: ",", with: ".")) : 0
    guard !value.name.isEmpty, !value.unit.isEmpty, let p = BusinessSaleMath.parseRWF(price), p > 0,
          let c = parsedCost,
          let l = parsedLow, l.isFinite, l >= 0,
          !products.contains(where: { $0.id != value.id &&
            $0.name.localizedCaseInsensitiveCompare(value.name) == .orderedSame })
    else { return nil }
    value.price = p; value.cost = c; value.lowStock = l
    return value
  }
}

struct BusinessProductFields: View {
  @Binding var draft: BusinessProductDraft
  var allowsTypeSelection = false
  var protectsUnit = false
  var body: some View {
    if allowsTypeSelection {
      Picker("Item type", selection: Binding(
        get: { !draft.product.tracksStock },
        set: { service in
          draft.product.isService = service ? true : nil
          if service && draft.product.unit == "piece" { draft.product.unit = "service" }
          if !service && draft.product.unit == "service" { draft.product.unit = "piece" }
        })) {
        Text("Product").tag(false)
        Text("Service").tag(true)
      }.pickerStyle(.segmented).accessibilityIdentifier("business.product.type")
    }
    TextField(draft.product.tracksStock ? "Product name" : "Service name", text: $draft.product.name).textInputAutocapitalization(.words)
      .accessibilityIdentifier("business.product.name")
    if draft.product.tracksStock {
      LabeledContent("Unit") {
        TextField("piece, bag or kg", text: $draft.product.unit).multilineTextAlignment(.trailing).disabled(protectsUnit)
      }
    }
    LabeledContent("Selling price · RWF") {
      TextField("Amount", text: $draft.price).keyboardType(.numberPad)
        .multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit()
        .accessibilityIdentifier("business.product.price")
    }
    if draft.product.tracksStock {
      LabeledContent("Purchase cost · RWF") {
        TextField("Amount", text: $draft.cost).keyboardType(.numberPad)
          .multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit()
          .accessibilityIdentifier("business.product.cost")
      }
      LabeledContent("Low stock alert") {
        TextField("0", text: $draft.low).keyboardType(.decimalPad)
          .multilineTextAlignment(.trailing)
      }
    } else {
      LabeledContent("Duration · optional") {
        TextField("Minutes", text: $draft.duration).keyboardType(.numberPad)
          .multilineTextAlignment(.trailing)
          .accessibilityIdentifier("business.service.duration")
      }
    }
  }
}

struct ProductForm: View {
  @ObservedObject var store: BusinessStore
  let close: () -> Void
  let cancel: () -> Void
  let editing: Bool
  let onSaved: ((UUID) -> Void)?
  @State private var draft: BusinessProductDraft
  @State private var actorID: UUID
  init(store: BusinessStore, name: String = "", productID: UUID? = nil, service: Bool = false,
       close: @escaping () -> Void, cancel: (() -> Void)? = nil, onSaved: ((UUID) -> Void)? = nil) {
    self.store = store; self.close = close; self.cancel = cancel ?? close; self.onSaved = onSaved
    let isEditing = productID != nil
    editing = isEditing
    let product = store.book.products.first(where: { $0.id == productID }) ?? ShopProduct(name: name,
      unit: service ? "service" : "piece", isService: service ? true : nil)
    _draft = State(initialValue: BusinessProductDraft(product: product, new: !isEditing))
    _actorID = State(initialValue: store.book.defaultTeamMemberID)
  }
  var body: some View {
    Form {
        Section(editing ? draft.product.typeLabel : "Item") {
          BusinessProductFields(draft: $draft, allowsTypeSelection: false,
            protectsUnit: editing && (draft.product.quantity != 0 || store.book.removalPreservesHistory(draft.product)))
          if editing { Text("Item type and historical stock units are protected.").font(.caption).foregroundStyle(.secondary) }
        }
        Section("Activity") { actorPicker }
        if !editing {
          Section { Text(draft.product.tracksStock ? "New products start with zero on hand. Receive or adjust stock on the product page." : "Services can be sold immediately without stock.")
            .font(.caption).foregroundStyle(.secondary) }
        }
      }
      .navigationTitle(editing ? "Edit \(draft.product.typeLabel.lowercased())" : "New \(draft.product.typeLabel.lowercased())").navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden(true)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: cancel) }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer(); Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton(editing ? "Save changes" : "Create \(draft.product.typeLabel.lowercased())", enabled: draft.validated(against: store.book.products) != nil) { save() }
      }
  }
  private var actorPicker: some View {
    Picker("Updated by", selection: $actorID) {
      ForEach(store.book.teamMembers) { Text($0.name).tag($0.id) }
    }
  }
  private func save() {
    guard let value = draft.validated(against: store.book.products),
      let actor = store.book.teamMembers.first(where: { $0.id == actorID }) else { return }
    var next = store.book
    guard next.saveProduct(value, actor: actor, editing: editing) else { return }
    if store.save(next) {
      close()
      onSaved?(value.id)
    }
  }
}

private struct BusinessStockDraftLine: Identifiable {
  var id: UUID { productID }
  let productID: UUID
  var quantity: String = ""
}

struct BusinessStockForm: View {
  @ObservedObject var store: BusinessStore
  let productID: UUID?
  let close: () -> Void
  let cancel: () -> Void
  private let mode: BusinessStockMode
  @State private var reason: BusinessAdjustmentReason? = nil
  @State private var note = ""
  @State private var lines: [BusinessStockDraftLine]
  @State private var actorID: UUID
  @State private var query = ""
  @State private var staged = [ShopProduct]()
  @State private var adding = false
  @State private var draft = BusinessProductDraft(product: ShopProduct(), new: true)

  init(store: BusinessStore, productID: UUID? = nil, initialMode: BusinessStockMode = .receive,
       close: @escaping () -> Void, cancel: (() -> Void)? = nil) {
    self.store = store; self.productID = productID; self.close = close; self.cancel = cancel ?? close
    self.mode = productID == nil ? .receive : initialMode
    _lines = State(initialValue: productID.map { [BusinessStockDraftLine(productID: $0)] } ?? [])
    _actorID = State(initialValue: store.book.defaultTeamMemberID)
  }
  private var products: [ShopProduct] { store.book.products + staged }
  private var matches: [ShopProduct] {
    products.filter { !$0.isArchived && $0.tracksStock && (query.clean.isEmpty || $0.name.localizedCaseInsensitiveContains(query.clean)) }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
  private var serviceMatches: Bool {
    !query.clean.isEmpty && products.contains { !$0.isArchived && !$0.tracksStock && $0.name.localizedCaseInsensitiveContains(query.clean) }
  }
  private var archivedNameConflict: Bool {
    !query.clean.isEmpty && products.contains { $0.isArchived && $0.name.localizedCaseInsensitiveCompare(query.clean) == .orderedSame }
  }
  private func product(_ id: UUID) -> ShopProduct? { products.first(where: { $0.id == id && $0.tracksStock && !$0.isArchived }) }
  private func amount(_ line: BusinessStockDraftLine) -> Double? {
    guard let amount = Double(line.quantity.replacingOccurrences(of: ",", with: ".")),
      amount.isFinite, amount >= 0, let selected = product(line.productID) else { return nil }
    if mode == .receive && (amount <= 0 || selected.stockNeedsCount == true || !(selected.quantity + amount).isFinite) { return nil }
    return amount
  }
  private var valid: Bool {
    !lines.isEmpty && lines.allSatisfy { amount($0) != nil }
      && store.book.teamMembers.contains(where: { $0.id == actorID })
      && !adding
      && (mode == .receive || reason?.detail(note: note) != nil)
  }
  var body: some View {
    Form {
        if productID == nil {
          bulkSelectionSection
          if adding { creationSection }
        }
        quantitiesSection
        if mode == .count { adjustmentReasonSection }
        actorSection
      }
      .navigationTitle(productID == nil ? "Bulk stock receive" : mode.title)
      .navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden(true)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Cancel", action: cancel) }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        BusinessFormButton(productID == nil ? "Receive stock" : (mode == .receive ? mode.title : "Save adjustment"),
          enabled: valid, action: save)
      }
  }

  private var bulkSelectionSection: some View {
    Section {
      BusinessProductSearch(query: $query,
        canAdd: !query.clean.isEmpty && matches.isEmpty && !serviceMatches && !archivedNameConflict && !adding, productsOnly: true) {
        draft = BusinessProductDraft(product: ShopProduct(name: query.clean), new: true)
        adding = true
      }
      ForEach(Array(matches.prefix(8))) { item in
        matchRow(item)
      }
      if !query.clean.isEmpty && matches.isEmpty && !adding {
        Text(archivedNameConflict ? "Restore the archived item from Catalog to receive stock." : serviceMatches ? "Services do not have stock." : "No matching product. Tap + to add it.")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private func matchRow(_ item: ShopProduct) -> some View {
    let selected = lines.contains(where: { $0.productID == item.id })
    return Button { select(item) } label: {
      HStack {
        Text(item.name).foregroundStyle(.primary)
        Spacer()
        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle.fill")
          .foregroundStyle(pine)
      }
    }.buttonStyle(.plain).disabled(selected)
  }

  private var creationSection: some View {
    Section("New product") {
      BusinessProductFields(draft: $draft)
      HStack {
        Button("Cancel") { adding = false }.buttonStyle(.borderless)
        Spacer()
        Button("Add to batch") {
          if let value = draft.validated(against: products) {
            staged.append(value)
            select(value)
            adding = false
          }
        }.buttonStyle(.borderless).fontWeight(.semibold)
          .disabled(draft.validated(against: products) == nil)
      }
    }
  }

  private var quantitiesSection: some View {
    Section {
      if lines.isEmpty {
        Text("Search for products to add to the batch.").foregroundStyle(.secondary)
      }
      ForEach($lines) { $line in
        if let selected = product(line.productID) {
          quantityRow(line: $line, selected: selected)
        }
      }
    } header: {
      Text(mode == .receive ? "Quantities received" : "Actual quantity on hand")
    } footer: {
      Text(mode == .receive ? "Add received quantities to recorded stock." :
        "Enter the actual remaining quantity, not the difference. Earlier pending sales will not be deducted again.")
    }
  }

  private func quantityRow(line: Binding<BusinessStockDraftLine>, selected: ShopProduct) -> some View {
    let current = line.wrappedValue
    let needsCount = selected.stockNeedsCount == true
    let status = needsCount ? "Needs physical count" :
      "On hand: \(selected.quantity.formatted()) \(selected.unit)"
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(selected.name).font(.headline)
        Spacer()
        if productID == nil {
          Button(role: .destructive) { remove(current.productID) } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain).accessibilityLabel("Remove \(selected.name)")
        }
      }
      Text(status).font(.caption).foregroundStyle(needsCount ? Color.orange : Color.secondary)
      LabeledContent(mode == .receive ? "Receive" : "On hand now") {
        TextField("0", text: line.quantity).keyboardType(.decimalPad)
          .multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit()
          .accessibilityIdentifier("business.stock.quantity")
      }
      if let value = amount(current) {
        let result = mode == .receive ? selected.quantity + value : value
        Text("After update: \(result.formatted()) \(selected.unit)")
          .font(.caption.weight(.medium)).foregroundStyle(pine)
      } else if mode == .receive && needsCount {
        Text("Count this product before receiving stock.").font(.caption).foregroundStyle(.orange)
      }
    }.padding(.vertical, 4)
  }

  private var adjustmentReasonSection: some View {
    Section {
      Picker("Reason", selection: $reason) {
        Text("Select reason").tag(Optional<BusinessAdjustmentReason>.none)
        ForEach(BusinessAdjustmentReason.allCases, id: \.self) { item in
          Text(item.rawValue).tag(Optional(item))
        }
      }.accessibilityIdentifier("business.stock.adjustmentReason")
      TextField(reason == .other ? "Details (required)" : "Details (optional)", text: $note)
        .accessibilityIdentifier("business.stock.adjustmentNote")
    } header: {
      Text("Adjustment reason")
    } footer: {
      Text("This reason will appear in the product's activity history.")
    }
  }

  private var actorSection: some View {
    Section("Activity") {
      Picker("Updated by", selection: $actorID) {
        ForEach(store.book.teamMembers) { Text($0.name).tag($0.id) }
      }
    }
  }
  private func select(_ item: ShopProduct) {
    guard item.tracksStock, !lines.contains(where: { $0.productID == item.id }) else { return }
    lines.append(BusinessStockDraftLine(productID: item.id)); query = ""
  }
  private func remove(_ id: UUID) {
    lines.removeAll { $0.productID == id }; staged.removeAll { $0.id == id }
  }
  private func save() {
    guard valid, let actor = store.book.teamMembers.first(where: { $0.id == actorID }) else { return }
    let inputs = lines.compactMap { line in amount(line).map { BusinessStockInput(productID: line.productID, quantity: $0) } }
    var next = store.book
    guard inputs.count == lines.count, next.applyStockBatch(inputs, mode: mode,
      stagedProducts: staged, actor: actor, reason: reason, note: note) else { return }
    if store.save(next) { close() }
  }
}
