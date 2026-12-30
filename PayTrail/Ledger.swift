import Foundation

let methods = ["eKash", "MoMo Pay", "MTN MoMo"]
let legacyMethods = ["MTN MoMo", "Airtel Money", "eKash", "MoMo Pay", "Bank", "Cash", "Other"]
let statuses = ["Pending", "Successful", "Failed", "Cancelled", "Draft"]
let directions = ["Expense", "Income", "Transfer", "Transfer in", "Refund", "Reversal"]

extension String {
  var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum PersonalTag {
  static let maxCount = 12
  // Tags are case insensitive and stored without a leading #.
  static func normalized(_ input: String) -> String? {
    let trimmed = input.clean
    let body = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()).clean : trimmed
    let value = body.split(whereSeparator: \.isWhitespace).joined(separator: "-").lowercased()
    guard !value.isEmpty, value.count <= 32,
      value.contains(where: { $0.isLetter || $0.isNumber }),
      value.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    else { return nil }
    return value
  }

  static func valid(_ tags: [String]) -> Bool {
    tags.count <= maxCount && Set(tags).count == tags.count &&
      tags.allSatisfy { normalized($0) == $0 }
  }
}

struct Grouping: Codable, Identifiable {
  var id = UUID()
  var name: String
  var parent: UUID?
  var archived = false
}

enum BalanceSource: String, Codable, CaseIterable {
  case momo = "MTN MoMo"
  case bk = "Bank of Kigali"
  case equity = "Equity Bank"
}

struct StatementBalance: Codable {
  let source: BalanceSource
  let amount: Int
  var date: Date
  var cents: Int?
  var dayOnly: Bool?
  var exact: Decimal { Decimal(amount) + Decimal(cents ?? 0) / 100 }
  var display: String {
    let whole = amount.formatted(.number.locale(Locale(identifier: "en_US")))
    return whole + ((cents ?? 0) == 0 ? "" : String(format: ".%02d", cents ?? 0)) + " RWF"
  }
}

extension Ledger {
  func latestBalance(_ source: BalanceSource) -> StatementBalance? {
    let values = snapshots(source.rawValue)
    return values.count == 1 ? values.first : nil
  }
}

let bkShortcut = "*334*{pin}*2*4*{eKashID}*1*{amount}#"
let bkMenu = "*334#"
let bkEKash = paymentRoute("eKash", .bk)
let paymentRoutes = ["eKash · MTN MoMo", "MoMo Pay", "MTN MoMo"]

func paymentRoute(_ method: String, _ source: BalanceSource?) -> String {
  if method == "eKash", let source { return method + " · " + source.rawValue }
  return method
}

func paymentMethod(for route: String) -> String {
  route == bkEKash || route == paymentRoute("eKash", .momo) ? "eKash" : route
}

func recipientNumber(_ raw: String, method: String) -> String? {
  let text = raw.clean
  guard text.range(of: #"^\+?[0-9]+(?:[ -][0-9]+)*$"#, options: .regularExpression) != nil else {
    return nil
  }
  let n = text.filter { $0 != " " && $0 != "-" }
  guard n.contains(where: { $0 != "0" && $0 != "+" }) else { return nil }
  if (method == "MoMo Pay" || method == "eKash") && (4...8).contains(n.count) {
    return n.hasPrefix("+") ? nil : n
  }
  if method == "Bank"
    || (method == "eKash" && !n.hasPrefix("+") && (12...15).contains(n.count))
  {
    return !n.hasPrefix("+") && (12...15).contains(n.count) ? n : nil
  }
  guard method == "MTN MoMo" || method == "eKash",
    n.range(of: #"^(?:\+?250|0)?7[0-9]{8}$"#, options: .regularExpression) != nil
  else { return nil }
  return "0" + n.suffix(9)
}

func recipientHint(_ method: String) -> String {
  if method == "MoMo Pay" { return "4–8 digit merchant code" }
  if method == "eKash" { return "4–8 digit code, mobile or 12–15 digit account" }
  if method == "Bank" { return "12–15 digit account" }
  return "Rwandan mobile, 07… or +2507…"
}

struct Entry: Codable, Identifiable {
  var id = UUID()
  var amount = 0 // RWF principal only
  var usdCents: Int?
  var appliedRate: Int?
  var conversionRate: Int { appliedRate ?? Ledger.defaultRate }
  var rwfEstimate: Decimal? {
    guard let usdCents else { return nil }
    return Decimal(usdCents) * Decimal(conversionRate) / 100
  }
  var convertedDisplay: String? {
    guard let dollars = usdDisplay, let estimate = rwfEstimate else { return nil }
    return dollars + " ≈ " + estimate.formatted(.number.locale(Locale(identifier: "en_US"))) + " RWF"
  }
  var usdDisplay: String? {
    usdCents.map { String($0 / 100) + String(format: ".%02d USD", $0 % 100) }
  }
  var validPrincipal: Bool {
    guard let usdCents else { return amount > 0 }
    return usdCents > 0 && amount == 0 && method == "Bank" && direction == "Transfer"
      && importedMessage == true && balance?.source == .bk && confirmationID != nil
  }
  var date = Date()
  var method = "MTN MoMo", status = statuses[0], direction = directions[0]
  var payee = "", reference = "", purpose = "", notes = ""
  var category: UUID?, child: UUID?
  var receipt: Data?
  var confirmationID: String?
  var originalPayment: UUID?
  var popupPayment: Bool?
  var externalID: String?
  var destinationInstitution: String?
  var sourceInstitution: String?
  var unnumberedEKashReceipt: Bool {
    importedMessage == true && method == "eKash" && funding == .momo &&
      destinationInstitution != nil && confirmationID != nil && reference.isEmpty
  }
  var paymentReference: String?
  var merchantCode: String? {
    method == "MoMo Pay" ? recipientNumber(reference, method: method) : nil
  }
  var receiptDetails: [String] {
    [
      destinationInstitution.map { "Destination " + $0 },
      confirmationID.map { "Transaction ID " + $0 }, externalID.map { "ET ID " + $0 },
      paymentReference.map { "Reference " + $0 }, merchantCode.map { "MoMo code " + $0 },
    ].compactMap { $0 }
  }
  var isYegoPayment: Bool {
    institution == .momo
      && ["yego innovision ltd", "yego innovision limited", "yego innovision"].contains(
        payee.clean.lowercased())
  }
  var importedMessage: Bool?
  var quick: Bool?
  var shortcutID: UUID?
  var shortcutTitle: String?
  var templateKey: String?
  var funding: BalanceSource?
  var route: String {
    funding == .equity && method == "Bank" ? "Equity Bank" : paymentRoute(method, funding)
  }
  var balance: StatementBalance?
  var accountSuffix: String?
  var counterpartySuffix: String?
  var smsFee: Int?
  var institution: BalanceSource? {
    if let balance { return balance.source }
    if let funding { return funding }
    if method == "Bank" { return .bk }
    return methods.contains(method) ? .momo : nil
  }
  var accountLabel: String {
    guard let institution else { return method }
    return institution.rawValue + (accountSuffix.map { " •••• " + $0 } ?? "")
  }
  var fee: Int?
  var confirmationDate: Date?
  // Optional for existing ledgers and backups; tags are local record labels.
  var tags: [String]? = nil
  var paidFees: Int { status == "Successful" ? fee ?? 0 : 0 }
  var cost: Int { amount + (fee ?? 0) }
  var spending: Int { status == "Successful" && direction == "Expense" ? cost : expenseFees }
  var expenseFees: Int { direction == "Income" ? 0 : paidFees }
  var isBKQuick: Bool { route == bkEKash && institution == .bk && quick == true }
  static func validBKPin(_ pin: String) -> Bool {
    (4...6).contains(pin.utf8.count) && pin.utf8.allSatisfy { (48...57).contains($0) }
  }

  // Construct only at handoff. Never expose a PIN-bearing string to templates or previews.
  func bkPaymentURL(pin: String) -> URL? {
    guard isBKQuick, status == "Pending", ["Transfer", "Expense"].contains(direction), importedMessage != true,
      amount > 0, Self.validBKPin(pin),
      let id = recipientNumber(reference, method: "eKash"), id == reference
    else { return nil }
    return URL(string: "tel:*334*\(pin)*2*4*\(id)*1*\(amount)%23")
  }

  func launchCode(_ pattern: String) -> String? {
    if isBKQuick {
      guard amount > 0, recipientNumber(reference, method: "eKash") != nil
      else { return nil }
      return "*334#"
    }
    return code(pattern)
  }
  var smsOnly: Bool { method == "Bank" || institution == .bk || institution == .equity }
  func code(_ pattern: String) -> String? {
    guard !smsOnly, paymentRoutes.contains(route), Ledger.momoTemplate(pattern), amount > 0,
      let reference = recipientNumber(self.reference, method: method)
    else { return nil }
    return pattern.replacingOccurrences(of: "{recipient}", with: reference)
      .replacingOccurrences(of: "{amount}", with: String(amount))
  }
}

struct Ledger: Codable {
  static let defaultRate = 1500
  var usdRate: Int?
  var exchangeRate: Int { usdRate ?? Self.defaultRate }
  var version = 1
  static let starterCategoryVersion = 2
  static let starterCatalog: [(String, [String])] = [
    ("Food", ["Groceries", "Restaurants", "Drinks", "Snacks"]),
    ("Transport", ["Moto", "Bus", "Taxi", "Fuel", "Parking", "Maintenance"]),
    ("Home", ["Rent", "Electricity", "Water", "Cooking fuel", "Household supplies", "Furniture", "Maintenance"]),
    ("Health", ["Consultation", "Medication", "Laboratory", "Dental", "Hospital"]),
    ("Insurance", ["Health", "Vehicle", "Property", "Life"]),
    ("Education", ["School fees", "Supplies", "Courses", "Books"]),
    ("Giving", ["Tithes", "Offerings", "Gifts", "Family support", "Charity", "Social funds"]),
    ("Personal", ["Clothing", "Footwear", "Hair & beauty", "Hygiene", "Laundry"]),
    ("Care", ["Childcare", "Baby supplies", "Caregiving"]),
    ("Digital", ["Airtime", "Data", "Internet", "Software", "Hosting & domains", "Subscriptions"]),
    ("Leisure", ["Entertainment", "Sports", "Outings", "Holidays"]),
    ("Work", ["Equipment", "Professional fees", "Office supplies"]),
    ("Finance", ["Bank charges", "MoMo fees", "Loan interest", "Taxes", "Government services"]),
    ("Other", ["Miscellaneous"]),
  ]

  static func makeStarterGroups() -> [Grouping] {
    let roots = starterCatalog.map { Grouping(name: $0.0) }
    let children = zip(roots, starterCatalog).flatMap { root, definition in
      definition.1.map { Grouping(name: $0, parent: root.id) }
    }
    return roots + children
  }

  var groups = Ledger.makeStarterGroups()
  // Missing in old backups. A migration is run once, never on each selection.
  var categoryCatalogVersion: Int? = Ledger.starterCategoryVersion
  var entries = [Entry]()
  var templates = [String: String]()
  var extraTemplates: [NamedTemplate]?
  var paymentShortcuts: [PaymentShortcut]?
  var bkQuickEnabled: Bool?
  var bkQuickName: String?
  var defaultTemplateKeys: [String: String]?
  var pins: Set<String>?
  var categoryPins: Set<UUID>?
  var savedActions: [PaymentPreset]?
  var ownEKashIDs: Set<String>?

  func eKashDirection(_ recipient: String) -> String {
    guard let id = recipientNumber(recipient, method: "eKash"),
      ownEKashIDs?.contains(id) == true else { return "Expense" }
    return "Transfer"
  }

  func classifyEKash(_ entry: inout Entry) {
    guard entry.method == "eKash", !entry.incoming else { return }
    entry.direction = eKashDirection(entry.reference)
  }

  var trackedSuffixes: [String: String]?
  var motoCategoryID: UUID?
  func name(_ id: UUID?) -> String { groups.first { $0.id == id }?.name ?? "" }
  func options(_ parent: UUID? = nil) -> [Grouping] { groups.filter { $0.parent == parent } }

  var availableTags: [String] {
    Set(trackedEntries.flatMap { $0.tags ?? [] }).sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    }
  }

  var recentTags: [String] {
    var seen = Set<String>()
    return trackedEntries.sorted { $0.date > $1.date }.flatMap { $0.tags ?? [] }
      .filter { seen.insert($0).inserted }
  }

  // Contextual category selection never offers archived groups as new choices.
  func categoryMatches(parent: UUID?, query: String) -> [Grouping] {
    let term = query.clean
    return options(parent).filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) }
  }

  func recentCategories(parent: UUID?, limit: Int = 4) -> [Grouping] {
    guard limit > 0 else { return [] }
    if let parent, !options().contains(where: { $0.id == parent && !$0.archived }) { return [] }
    let available = options(parent).filter { !$0.archived }
    let lookup = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
    var seen = Set<UUID>()
    var result = [Grouping]()
    for entry in trackedEntries.sorted(by: { $0.date > $1.date }) {
      guard ["Successful", "Pending"].contains(entry.status),
        parent == nil || entry.category == parent,
        let id = parent == nil ? entry.category : entry.child,
        let group = lookup[id], seen.insert(id).inserted else { continue }
      result.append(group)
      if result.count >= limit { break }
    }
    return result
  }

  @discardableResult mutating func createCategory(_ name: String, parent: UUID?) -> Grouping? {
    let cleaned = name.clean
    guard !cleaned.isEmpty,
      !options(parent).contains(where: { $0.name.localizedCaseInsensitiveCompare(cleaned) == .orderedSame }),
      parent == nil || options().contains(where: { $0.id == parent && !$0.archived }) else { return nil }
    let group = Grouping(name: cleaned, parent: parent)
    groups.append(group)
    return group
  }

  static func phoneURL(_ code: String) -> URL? {
    if code == "*334#" { return URL(string: "tel:*334%23") }
    guard code.hasPrefix("*182*"), code.count <= 182, code == code.clean,
      code.range(of: #"^\*[0-9]+(?:\*[0-9]+)+#$"#, options: .regularExpression) != nil
    else { return nil }
    // The final # is data, never a URL fragment.
    return URL(string: "tel:" + code.dropLast() + "%23")
  }
  static func verifiedTemplate(_ pattern: String, route: String) -> Bool {
    if route == bkEKash { return pattern == bkMenu || pattern == bkShortcut }
    return paymentRoutes.contains(route) && momoTemplate(pattern)
  }

  static func momoTemplate(_ pattern: String) -> Bool {
    valid(pattern) && pattern.hasPrefix("*182*")
      && pattern.components(separatedBy: "{recipient}").count == 2
      && pattern.components(separatedBy: "{amount}").count == 2
  }
  static func valid(_ pattern: String) -> Bool {
    pattern.count <= 100 && pattern.contains("{amount}")
      && pattern.range(
        of: #"^\*[0-9]+(?:\*(?:[0-9]+|\{recipient\}|\{amount\}))+#$"#, options: .regularExpression)
        != nil
      && pattern == pattern.clean
  }
  var valid: Bool {
    let extra = extraTemplates ?? []
    let shortcuts = paymentShortcuts ?? []
    guard shortcuts.allSatisfy({ $0.valid }),
      Set(shortcuts.map { $0.id }).count == shortcuts.count,
      Set(shortcuts.map { $0.name.lowercased() }).count == shortcuts.count,
      exchangeRate > 0,
      (ownEKashIDs ?? []).allSatisfy({ recipientNumber($0, method: "eKash") == $0 }),
      (trackedSuffixes ?? [:]).allSatisfy({
        BalanceSource(rawValue: $0.key) != nil
          && $0.value.range(of: #"^[0-9]{4}$"#, options: .regularExpression) != nil
      }),
      Set(extra.map { $0.id }).count == extra.count,
      Set(extra.map { $0.name.lowercased() }).count == extra.count,
      extra.allSatisfy({
        !$0.name.clean.isEmpty && $0.name.count <= 40 && !(paymentRoutes + [bkEKash]).contains($0.name)
          && Self.verifiedTemplate($0.pattern, route: $0.route)
      }),
      version == 1, Set(groups.map(\.id)).count == groups.count,
      Set(entries.map(\.id)).count == entries.count,
      templates.allSatisfy({
        ($0.key == bkEKash && Self.verifiedTemplate($0.value, route: bkEKash)) ||
        (legacyMethods.contains($0.key) || $0.key == paymentRoute("eKash", .bk)
          || paymentRoutes.contains($0.key)) && Self.valid($0.value)
      })
    else { return false }
    let roots = Set(options().map(\.id))
    var names = Set<String>()
    for g in groups {
      guard !g.name.clean.isEmpty, g.name == g.name.clean,
        g.parent == nil || roots.contains(g.parent!),
        names.insert((g.parent?.uuidString ?? "") + ":" + g.name.lowercased()).inserted
      else { return false }
    }
    var total = 0
    for e in entries {
      guard e.conversionRate > 0, (0...99).contains(e.balance?.cents ?? 0), (e.smsFee ?? 0) >= 0,
        (e.smsFee ?? 0) <= (e.fee ?? 0),
        e.accountSuffix.map({ $0.range(of: #"^[0-9]{4}$"#, options: .regularExpression) != nil })
          ?? true,
        (e.balance?.amount ?? 0) >= 0, e.validPrincipal, e.amount <= Int.max - total,
        (e.fee ?? 0) >= 0,
        (e.fee ?? 0) <= Int.max - total - e.amount, !e.payee.clean.isEmpty,
        !e.purpose.clean.isEmpty,
        legacyMethods.contains(e.method), statuses.contains(e.status),
        directions.contains(e.direction),
        let c = e.category, roots.contains(c),
        e.child == nil || groups.contains(where: { $0.id == e.child && $0.parent == c }),
        PersonalTag.valid(e.tags ?? []),
        (e.receipt?.count ?? 0) <= 2_000_000,
        abs(e.date.timeIntervalSince1970) < 253_402_300_800
      else { return false }
      total += e.cost
    }
    return validReturns()
  }
  mutating func replace(_ group: Grouping, with target: UUID?) {
    for i in entries.indices {
      if entries[i].category == group.id { entries[i].category = target }
      if entries[i].child == group.id { entries[i].child = target }
    }
    for i in groups.indices where groups[i].parent == group.id { groups[i].parent = target }
    groups.removeAll { $0.id == group.id }
  }

}

struct SpendingBreakdown {
  private var amounts: [UUID: Int] = [:]
  let categories: [Grouping]
  let children: [UUID: [Grouping]]

  init(book: Ledger, rows: [Entry]) {
    var sums: [UUID: Int] = [:]
    for row in rows where row.spending > 0 {
      if let id = row.category { sums[id, default: 0] += row.spending }
      if let id = row.child { sums[id, default: 0] += row.spending }
    }
    amounts = sums
    let ranked = book.groups.filter { sums[$0.id] != nil }
      .sorted { sums[$0.id, default: 0] > sums[$1.id, default: 0] }
    categories = ranked.filter { $0.parent == nil }
    var grouped: [UUID: [Grouping]] = [:]
    for group in ranked {
      if let parent = group.parent { grouped[parent, default: []].append(group) }
    }
    children = grouped
  }

  func amount(_ group: Grouping) -> Int { amounts[group.id, default: 0] }
}

struct Filters: Equatable {
  var period = "Today", method = "", status = "", direction = "", query = ""
  var category: UUID?, child: UUID?
  var account = ""
  var tag = ""
  var start = Date(), end = Date()
  func select(_ entries: [Entry], now: Date = Date()) -> [Entry] {
    let cal = Calendar.current
    let interval = window(now)
    let matching = entries.filter { e in
      let within =
        period == "Custom"
        ? (e.date >= cal.startOfDay(for: start) && cal.startOfDay(for: e.date) <= end)
        : (interval.start <= e.date && e.date < interval.end)
      return (account.isEmpty || account == e.institution?.rawValue || account == e.accountLabel)
        && (period == "All time" || within)
        && (method.isEmpty || e.filterMethod == method)
        && (status.isEmpty || status == e.status) && (direction.isEmpty || direction == e.direction)
        && (category == nil || category == e.category) && (child == nil || child == e.child)
        && (tag.isEmpty || (e.tags ?? []).contains(tag))
        && (query.isEmpty
          || ([e.payee, e.purpose, e.notes, e.reference] + e.receiptDetails
            + (e.tags ?? []).flatMap { [$0, "#" + $0] }).joined(separator: " ")
            .localizedCaseInsensitiveContains(query))
    }.sorted { $0.date > $1.date }
    guard account.isEmpty, direction.isEmpty, query.isEmpty else { return matching }
    let sourceIDs = Set(matching.map(\.id))
    return matching.filter { e in
      !(e.direction == "Transfer in" && e.institution == .momo
        && e.sourceInstitution == BalanceSource.bk.rawValue
        && e.originalPayment.map { sourceIDs.contains($0) } == true)
    }
  }
}

// Only the parsed fields survive import. No SMS body or PIN is retained.
enum MoneyMessage {
  static func parse(_ text: String) -> Entry? {
    guard text.count <= 2048 else { return nil }
    let line = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    func groups(_ pattern: String) -> [[String]] {
      guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
        return []
      }
      return re.matches(in: line, range: NSRange(line.startIndex..., in: line)).map { match in
        (1..<match.numberOfRanges).map { index in
          Range(match.range(at: index), in: line).map { String(line[$0]) } ?? ""
        }
      }
    }
    guard
      groups(
        #"\b((?:not|never) (?:successful|sent|paid|transferred|received)|will be|scheduled|processing|initiated|awaiting|revers(?:al|ed)|pending|cancelled|canceled|OTP|PIN|verification code|password|request|not completed)\b"#
      ).isEmpty
    else { return nil }
    // Route Equity alerts before the generic MoMo parser, including malformed variants.
    if !groups(
      #"(?i)(?:has been successfully sent to|to your Equity account|on eKash\b|SMS alert charge)"#
    ).isEmpty {
      return equity(line, groups: groups)
    }
    let failed = !groups(
      #"\b(?:failed|failure|unsuccessful|declined|rejected|denied|insufficient funds|could not|unable to)\b"#
    ).isEmpty
    let outcome = failed ? "Failed" : "Successful"
    let identifiers = groups(
      #"\b(?:ft\s*id|tx\s*id|transaction\s*(?:id|number))\s*[:#-]?\s*([A-Z0-9-]{5,40})\b"#)
    guard identifiers.count <= 1 else { return nil }
    let messageID = identifiers.first?.first?.uppercased()
    let external = groups(#"\bET\s*Id\s*[:#-]?\s*([A-Z0-9][A-Z0-9_-]{2,63})\b"#)
    let refs = groups(
      #"\bRef(?:erence)?(?: (?:number|no))?(?:\. *| *[:#] *| +)([A-Z0-9][A-Z0-9_-]{2,63})\b"#)
    let codes = groups(#"\b(?:MoMo(?: Pay)?|merchant)\s+code\s*[:#-]?\s*([0-9]{4,8})\b"#)
    guard external.count <= 1, refs.count <= 1, codes.count <= 1 else { return nil }
    let merchant = codes.first?.first
    if let merchant, recipientNumber(merchant, method: "MoMo Pay") == nil { return nil }
    func attach(_ entry: inout Entry) {
      entry.confirmationID = messageID
      entry.externalID = external.first?.first
      entry.paymentReference = refs.first?.first
    }
    let fees = groups(
      #"\b(?:transaction\s+)?(?:fees?|charges?)\s*(?::|=|of|is)?\s*(?:(?:RWF|FRW)\s*([0-9][0-9,]*)|([0-9][0-9,]*)\s*(?:RWF|FRW))\b"#
    )
    guard fees.count <= 1 else { return nil }
    var fee: Int?
    if let field = fees.first {
      let digits = field.joined()
      guard
        digits.range(of: #"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$"#, options: .regularExpression)
          != nil,
        let parsed = Int(digits.replacingOccurrences(of: ",", with: ""))
      else { return nil }
      fee = parsed
    }
    let bank = line.uppercased().hasPrefix("TRANSFER - ")
    func rwf(_ field: String) -> Int? {
      guard
        field.range(
          of: #"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.00)?$"#, options: .regularExpression)
          != nil
      else { return nil }
      return Int(
        field.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".00", with: ""))
    }
    let balances = groups(
      #"\bbalance\s*:?\s*(?:(?:RWF|FRW)\s*([0-9,]+(?:\.[0-9]+)?)|([0-9,]+(?:\.[0-9]+)?)\s*(?:RWF|FRW))\b"#
    )
    guard balances.count <= 1 else { return nil }
    func parts(_ text: String) -> (whole: Int, cents: Int)? {
      let fields = text.components(separatedBy: ".")
      guard fields.count <= 2, let whole = rwf(fields[0]) else { return nil }
      if fields.count == 1 { return (whole, 0) }
      guard fields[1].count == 2, let cents = Int(fields[1]) else { return nil }
      return (whole, cents)
    }
    let bankBalance = bank ? balances.first.flatMap { parts($0.joined()) } : nil
    let reported = bankBalance?.whole ?? balances.first.flatMap { rwf($0.joined()) }
    if !balances.isEmpty && reported == nil { return nil }
    func snapshot(_ date: Date) -> StatementBalance? {
      reported.map { StatementBalance(source: bank ? .bk : .momo, amount: $0, date: date, cents: bankBalance?.cents) }
    }
    // The MoMo wallet reports its own balance, regardless of the destination bank.
    if !groups(#"^TransactionId: *[0-9]+ Your payment of .* with token and ET Id:"#).isEmpty {
      let iso = ISO8601DateFormatter()
      iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      guard let fields = groups(
        #"^TransactionId: *([0-9]{5,40}) Your payment of ([0-9,]+) RWF to (.{1,120}?) at (.{1,120}?) with token and ET Id: *(?:([A-Z0-9_-]{3,64}) )?(SUCCESSFUL|FAILED|DECLINED|UNSUCCESSFUL) at ([0-9T:.+Z-]+)\. *Fee: *[0-9,]+ RWF\. *Balance:? *[0-9,]+ RWF\.?$"#
      ).first, let amount = rwf(fields[1]), amount > 0, let fee, amount <= Int.max - fee,
        let date = iso.date(from: fields[6]) ?? ISO8601DateFormatter().date(from: fields[6]),
        let balance = snapshot(date)
      else { return nil }
      var entry = Entry(amount: amount, date: date, method: "eKash",
        status: fields[5].uppercased() == "SUCCESSFUL" ? "Successful" : "Failed",
        direction: "Expense", payee: fields[2], purpose: "eKash transfer")
      entry.funding = .momo
      entry.destinationInstitution = fields[3]
      entry.confirmationID = fields[0]
      entry.externalID = fields[4].isEmpty ? nil : fields[4]
      entry.confirmationDate = date
      entry.importedMessage = true
      entry.fee = fee
      entry.balance = balance
      return entry
    }
    if bank {
      guard
        let b = groups(
          #"^TRANSFER - (EKASH|Bank of Kigali) (?:Beneficiary: (.{1,100}?) )?Credited account: *[0-9]+ Debited account: *[0-9]+ Amount: *(RWF|USD) *([0-9,.]+) Transaction Charge: *RWF *[0-9,]+ Event #: *([A-Z0-9-]+) Status: *(?:COMPLETED|FAILED|DECLINED|UNSUCCESSFUL) Date: *(.{1,32}?) Channel: *(?:MOBILE|USSD) Available Balance: *RWF "#
        ).first,
        let value = parts(b[3]), let fee,
        let date = timestamp(b[5]), reported != nil
      else { return nil }
      let ekash = b[0].uppercased() == "EKASH"
      let usd = b[2].uppercased() == "USD"
      let amount = usd ? 0 : value.whole
      if usd {
        guard !ekash, value.whole <= (Int.max - value.cents) / 100,
          value.whole > 0 || value.cents > 0 else { return nil }
      } else {
        guard value.cents == 0, amount > 0, amount <= Int.max - fee else { return nil }
      }
      var entry = Entry(
        amount: amount, date: date, method: ekash ? "eKash" : "Bank",
        status: outcome, direction: ekash ? "Expense" : "Transfer", payee: b[1].isEmpty ? "Bank of Kigali" : b[1],
        purpose: ekash ? "BK to eKash" : "BK transfer")
      guard let credited = groups(#"\bCredited account: *([0-9]+) "#).first?.first,
        recipientNumber(credited, method: entry.method) != nil
      else { return nil }
      entry.reference = credited
      if let debit = groups(#"Debited account: *([0-9]+)"#).first?.first, debit.count >= 4 {
        entry.accountSuffix = String(debit.suffix(4))
      }
      if ekash { entry.funding = .bk }
      entry.confirmationID = b[4].uppercased()
      if usd { entry.usdCents = value.whole * 100 + value.cents }
      entry.importedMessage = true
      entry.fee = fee
      entry.balance = snapshot(date)
      entry.confirmationDate = date
      return entry
    }
    if let t = groups(
      #"^(?:\*164\*S\*\s*)?Y['’]ello, A transaction of ([0-9,]+) RWF by (.{1,100}?) was completed at ([0-9-]+ [0-9:]+)\."#
    ).first {
      guard let amount = rwf(t[0]), amount > 0, amount <= Int.max - (fee ?? 0),
        let date = timestamp(t[2])
      else { return nil }
      var entry = Entry(
        amount: amount, date: date, status: outcome, direction: "Transfer",
        payee: t[1], purpose: "MoMo transaction")
      entry.importedMessage = true
      attach(&entry)
      // The popup receipt identifies the payment channel even without a merchant code.
      let popup = line.uppercased().hasPrefix("*164*S*")
      if popup || merchant != nil {
        entry.popupPayment = popup
        entry.method = "MoMo Pay"
        entry.reference = merchant ?? ""
        entry.direction = "Expense"
      }
      if entry.isYegoPayment { entry.purpose = "Transport" }
      entry.fee = fee
      entry.balance = snapshot(date)
      entry.confirmationDate = date
      return entry
    }
    // The transfer receipt places its amount before the verb. Match only
    // the transaction portion, ignoring balances and promotional dial codes.
    let transfers = groups(
      #"(?:^|\*S\*)\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s*(?:RWF|FRW)\s+transferred to (.{1,90}?)\s*\(([0-9]{5,15})\) at ([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2})"#
    )
    if let t = transfers.first {
      guard transfers.count == 1, let amount = Int(t[0].replacingOccurrences(of: ",", with: "")),
        amount > 0, amount <= Int.max - (fee ?? 0),
        recipientNumber(t[2], method: "MTN MoMo") != nil, let date = timestamp(t[3])
      else { return nil }
      var entry = Entry(
        amount: amount, date: date, status: outcome, payee: t[1].clean, reference: t[2],
        purpose: "M-Money")
      entry.importedMessage = true
      entry.fee = fee
      attach(&entry)
      entry.balance = snapshot(date)
      entry.confirmationDate = date
      return entry
    }
    let value = #"(?:RWF|FRW)?\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.00)?\s*(?:RWF|FRW)?"#
    let action = #"(payment of|paid|sent|transferred|received)"#
    let matches = groups(
      #"\b"# + action + #"\s+"# + value
        + #"\s+(to|from)\s+(.{1,100}?)(?=\s+(?:on|at|has|failed|declined|unsuccessful|was|via|merchant code|momo code|momo pay code|ref|reference|fee|balance|new balance|transaction ID|txid|with|your)\b|[.,;](?: |$)|$)"#
    )
    guard matches.count == 1, let m = matches.first,
      let amount = Int(m[1].replacingOccurrences(of: ",", with: "")), amount > 0,
      amount <= Int.max - (fee ?? 0),
      !groups(#"(?:\b(?:RWF|FRW)\s*[0-9]|[0-9]\s*(?:RWF|FRW)\b)"#).isEmpty
    else { return nil }
    let received = m[0].lowercased() == "received"
    guard received == (m[2].lowercased() == "from") else { return nil }
    if m[0].lowercased() == "payment of", !failed,
      groups(#"\b(?:completed|successful|successfully paid|processed successfully)\b"#).isEmpty
    {
      return nil
    }
    var entry = Entry(amount: amount)
    entry.importedMessage = true
    entry.direction = received ? "Income" : "Expense"
    entry.status = outcome
    entry.payee = m[3].clean.replacingOccurrences(
      of: #" \(\*+[0-9]+\)$"#, with: "", options: .regularExpression)
    entry.purpose = "M-Money"
    if received,
      groups(#"\bFSP:\s*Bank of Kigali\b"#).count == 1,
      let suffix = groups(#"\bAcctId:\s*[X*]+([0-9]{3,4})\b"#).first?.first
    {
      entry.sourceInstitution = BalanceSource.bk.rawValue
      entry.counterpartySuffix = suffix
    }
    if let parts = groups(#"\b(?:to|from)\s+(.+?)\s+\(?([0-9]{4,15})\)?(?=\s|[.,;]|$)"#).first,
      entry.payee.hasSuffix(parts[1]) || entry.payee.hasSuffix(parts[1] + ")")
    {
      entry.payee = parts[0].clean
      entry.reference = parts[1]
    }
    if m[0].lowercased().hasPrefix("pa") { entry.method = "MoMo Pay" }
    if !entry.reference.isEmpty && recipientNumber(entry.reference, method: entry.method) == nil {
      entry.reference = ""
    }
    if let merchant, !received {
      guard entry.reference.isEmpty || entry.reference == merchant else { return nil }
      entry.method = "MoMo Pay"
      entry.reference = merchant
    }
    attach(&entry)
    entry.fee = fee
    if let stamp = groups(#"\b([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}(?::[0-9]{2})?)\b"#)
      .first?.first
    {
      guard let date = timestamp(stamp) else { return nil }
      entry.date = date
      entry.balance = snapshot(date)
      entry.confirmationDate = date
    }
    return entry
  }

  private static func timestamp(_ stamp: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Africa/Kigali")
    if stamp.contains("/") {
      formatter.dateFormat = "M/d/yy, h:mm a"
    } else if stamp.contains(".") {
      formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    } else {
      formatter.dateFormat = stamp.count == 16 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd HH:mm:ss"
    }
    return formatter.date(from: stamp)
  }
}

extension Entry {
  func repeatsConfirmation(in book: Ledger) -> Bool {
    guard importedMessage == true else { return false }
    return book.entries.contains { other in
      guard other.id != id else { return false }
      if let confirmationID, let otherID = other.confirmationID {
        return otherID == confirmationID && institution == other.institution
      }
      guard other.importedMessage == true else { return false }
      if let externalID, externalID == other.externalID && institution == other.institution {
        return true
      }
      return !reference.isEmpty && other.matchReference == matchReference && other.amount == amount
        && other.incoming == incoming
        && abs((other.confirmationDate ?? other.date).timeIntervalSince(confirmationDate ?? date))
          < 1
    }
  }
}

extension Ledger {
  var motoMethods: [String] {
    paymentRoutes.filter { method in
      guard let pattern = templates[method] else { return false }
      return Self.momoTemplate(pattern)
    }
  }

  func motoRide(fare: String, recipient: String, method: String, templateKey: String? = nil)
    -> Entry?
  {
    let base = paymentMethod(for: method)
    guard choices.contains(where: { $0.route == method && $0.key == (templateKey ?? method) }),
      let amount = Int(fare), amount > 0,
      fare.allSatisfy({ $0.isNumber }), let number = recipientNumber(recipient, method: base)
    else { return nil }
    var ride = Entry(
      amount: amount, method: base, payee: "Moto", reference: number, purpose: "Moto ride")
    ride.templateKey = templateKey
    if base == "eKash" { ride.funding = .momo; classifyEKash(&ride) }
    return ride
  }

  func recentRecipients(_ route: String) -> [Entry] {
    var seen = Set<String>()
    return Array(
      entries.filter {
        let matches = $0.shortcutID?.uuidString == route || $0.route == route
        return matches && $0.popupPayment != true && $0.status == "Successful" && !$0.incoming
      }
        .sorted { $0.date > $1.date }.filter {
          guard let number = recipientNumber($0.reference, method: $0.shortcutID == nil ? $0.method : "eKash") else { return false }
          return seen.insert(number).inserted
        }.prefix(8))
  }

  // Resolve both levels in a copy so a cancelled ride never changes the ledger.
  func startingMoto(_ ride: Entry) -> Ledger? {
    guard !entries.contains(where: { $0.id == ride.id }), ride.status == "Pending",
      let code = ride.code(pattern(for: ride)), Self.phoneURL(code) != nil
    else { return nil }
    guard var next = preparingMoto(), let child = next.groups.first(where: { $0.id == next.motoCategoryID })
    else { return nil }
    var record = ride
    record.category = child.parent
    record.child = child.id
    next.entries.append(record)
    return next
  }

  func preparingMoto() -> Ledger? {
    var next = self
    let existing = groups.first { $0.id == motoCategoryID && $0.parent != nil }
    let parent =
      options().first {
        if let existing { return $0.id == existing.parent }
        return $0.name.lowercased() == "transport"
      } ?? Grouping(name: "Transport")
    let child =
      existing ?? options(parent.id).first { $0.name.lowercased() == "moto" }
      ?? Grouping(name: "Moto", parent: parent.id)
    guard !parent.archived, !child.archived else { return nil }
    for group in [parent, child] where !groups.contains(where: { $0.id == group.id }) {
      next.groups.append(group)
    }
    next.motoCategoryID = child.id
    return next
  }
}

extension Entry {
  var matchReference: String {
    let digits = reference.filter { !" +()-".contains($0) }
    guard method != "MoMo Pay", digits.allSatisfy({ $0.isNumber }) else { return digits }
    if digits.count == 12 && digits.hasPrefix("2507") { return "0" + digits.dropFirst(3) }
    if digits.count == 9 && digits.hasPrefix("7") { return "0" + digits }
    return digits
  }

  func matchesRide(_ ride: Entry, categoryID: UUID?) -> Bool {
    guard popupPayment != true else { return false }
    if unnumberedEKashReceipt {
      // The wider review window is narrowed for automatic linking in SMSBatch.
      guard let timestamp = confirmationDate, ride.quick == true, ride.status == "Pending",
        ride.importedMessage != true, ride.direction != "Income", ride.route == route,
        ride.amount == amount, recipientNumber(ride.reference, method: "eKash") != nil
      else { return false }
      return (-120...1800).contains(timestamp.timeIntervalSince(ride.date))
    }
    if ride.shortcutID != nil && ride.method == "Bank" {
      guard institution == ride.institution, method == "Bank", direction == "Transfer",
        !incoming, importedMessage == true, ride.status == "Pending", ride.quick == true,
        ["Successful", "Failed"].contains(status), usdCents == nil, amount == ride.amount,
        !reference.isEmpty, reference == ride.reference, let timestamp = confirmationDate else { return false }
      return (-120...1800).contains(timestamp.timeIntervalSince(ride.date))
    }
    if smsOnly || ride.smsOnly {
      guard ride.isBKQuick, institution == .bk, route == bkEKash else { return false }
    }
    guard recipientNumber(reference, method: method) != nil, let timestamp = confirmationDate,
      importedMessage == true,
      direction == "Expense" || (method == "eKash" && direction == "Transfer"),
      ride.importedMessage != true, ride.direction == "Expense" || (ride.isBKQuick && ride.direction == "Transfer"),
      ride.quick == true || ride.purpose == "Moto ride"
        || (categoryID != nil && ride.child == categoryID),
      (status == "Successful" && ["Pending", "Successful"].contains(ride.status))
        || (status == "Failed" && ride.status == "Pending"),
      route == ride.route, amount == ride.amount, !matchReference.isEmpty,
      matchReference == ride.matchReference
    else { return false }
    return (-120...1800).contains(timestamp.timeIntervalSince(ride.date))
  }
}

extension Ledger {
  func linkingRide(_ id: UUID, to sms: Entry) -> Ledger? {
    guard !sms.repeatsConfirmation(in: self), let i = entries.firstIndex(where: { $0.id == id }),
      sms.matchesRide(entries[i], categoryID: motoCategoryID)
    else { return nil }
    var result = self
    result.entries[i].destinationInstitution = sms.destinationInstitution
    result.entries[i].payee = sms.payee
    result.entries[i].balance = sms.balance
    if sms.accountSuffix != nil { result.entries[i].accountSuffix = sms.accountSuffix }
    result.entries[i].fee = sms.fee ?? entries[i].fee
    result.entries[i].confirmationDate = sms.confirmationDate
    result.entries[i].confirmationID = sms.confirmationID
    result.entries[i].popupPayment = sms.popupPayment
    result.entries[i].externalID = sms.externalID
    result.entries[i].paymentReference = sms.paymentReference ?? entries[i].paymentReference
    result.entries[i].importedMessage = true
    result.entries[i].status = sms.status
    return result.valid ? result : nil
  }
}

struct NamedTemplate: Codable, Identifiable {
  var id = UUID()
  var name = ""
  var route = "MTN MoMo"
  var pattern = ""
}

extension Entry {
  var actionPurpose: String {
    let value = purpose.clean
    if value.lowercased() == "moto ride" { return "Moto" }
    if ["quick pay", "m-money", "momo transaction"].contains(value.lowercased())
      || value.caseInsensitiveCompare(payee.clean) == .orderedSame || value == reference
    {
      return ""
    }
    return value
  }
  var shortcutKey: String? {
    guard popupPayment != true else { return nil }
    guard status == "Successful",
      (isBKQuick && direction != "Income") ||
        (!smsOnly && direction == "Expense" && paymentRoutes.contains(route)),
      let category
    else { return nil }
    return "action|" + (templateKey ?? route) + "|" + category.uuidString + "|"
      + (child?.uuidString ?? "") + "|"
      + actionPurpose.lowercased()
  }
}

extension Ledger {
  func actionName(_ entry: Entry) -> String {
    name(entry.child ?? entry.category)
  }
  func actionKey(_ entry: Entry) -> String? {
    guard let key = entry.shortcutKey, Ledger.verifiedTemplate(pattern(for: entry), route: entry.route),
      groups.contains(where: { $0.id == entry.category && !$0.archived }),
      entry.child == nil
        || groups.contains(where: {
          $0.id == entry.child && $0.parent == entry.category && !$0.archived
        }),
      !(entry.actionPurpose.isEmpty && entry.child == nil
        && name(entry.category).lowercased() == "other")
    else { return nil }
    return key
  }
  func correctingEKashTemplate(_ id: UUID) -> Ledger? {
    guard let index = extraTemplates?.firstIndex(where: { $0.id == id && $0.route == "MTN MoMo" })
    else { return nil }
    var updated = self
    guard var option = extraTemplates?[index] else { return nil }
    option.route = paymentRoute("eKash", .momo)
    updated.updateTemplate(option)
    return updated.valid ? updated : nil
  }

  var bkPattern: String { templates[bkEKash] == bkShortcut ? bkShortcut : bkMenu }

  var quickChoices: [NamedTemplate] {
    choices + [NamedTemplate(name: bkEKash, route: bkEKash, pattern: bkPattern)]
      + (extraTemplates ?? []).filter { $0.route == bkEKash }
  }

  func templatesForPayment(_ route: String) -> [NamedTemplate] {
    quickChoices.filter { $0.route == route }
  }

  func bkTransfer(amount: String, recipient: String) -> Entry? {
    guard let value = Int(amount), value > 0, amount.allSatisfy({ $0.isNumber }),
      let number = recipientNumber(recipient, method: "eKash") else { return nil }
    var entry = Entry(amount: value, method: "eKash", direction: "Transfer",
                      payee: number, reference: number, purpose: "BK to eKash")
    entry.funding = .bk
    classifyEKash(&entry)
    entry.quick = true
    return entry
  }

  var choices: [NamedTemplate] {
    motoMethods.map { NamedTemplate(name: $0, route: $0, pattern: templates[$0]!) }
      + (extraTemplates ?? []).filter { $0.route != bkEKash }
  }
  func pattern(for entry: Entry) -> String {
    if let key = entry.templateKey {
      return extraTemplates?.first { $0.id.uuidString == key && $0.route == entry.route }?.pattern
        ?? ""
    }
    if entry.isBKQuick { return bkPattern }
    return templates[entry.route] ?? ""
  }
  func templateName(_ entry: Entry) -> String {
    extraTemplates?.first { $0.id.uuidString == entry.templateKey }?.name ?? entry.route
  }

  mutating func toggleAction(_ entry: Entry) {
    guard let key = actionKey(entry) else { return }
    var keys = pins ?? []
    var presets = savedActions ?? []
    presets.removeAll { $0.entry.shortcutKey == key }
    if keys.contains(key) {
      keys.remove(key)
    } else {
      keys.insert(key)
      presets.insert(PaymentPreset(entry), at: 0)
    }
    pins = keys
    savedActions = presets
  }

  var favorites: [Entry] {
    var counts = [String: Int]()
    var latest = [String: Entry]()
    for e in trackedEntries {
      guard let key = actionKey(e) else { continue }
      counts[key, default: 0] += 1
      if latest[key] == nil || latest[key]!.date < e.date { latest[key] = e }
    }
    for preset in savedActions ?? [] {
      let e = preset.entry
      guard let key = actionKey(e), pins?.contains(key) == true else { continue }
      if latest[key] == nil {
        latest[key] = e
        counts[key] = 0
      }
    }
    return latest.keys.sorted { a, b in
      let pa = pins?.contains(a) == true
      let pb = pins?.contains(b) == true
      if pa != pb { return pa }
      if counts[a] != counts[b] { return counts[a]! > counts[b]! }
      return latest[a]!.date > latest[b]!.date
    }.compactMap { latest[$0] }
  }
  func startingQuick(_ entry: Entry) -> Ledger? {
    guard entry.quick == true, entry.status == "Pending",
      quickDial(entry) != nil,
      !entries.contains(where: { $0.id == entry.id })
    else { return nil }
    var next = self
    var record = entry
    if let motoCategoryID, record.child == motoCategoryID { record.direction = "Expense" }
    classifyEKash(&record)
    if !options().contains(where: { $0.id == entry.category && !$0.archived }) {
      let fallback =
        options().first { !$0.archived && $0.name.lowercased() == "other" }
        ?? options().first { !$0.archived }
      guard let fallback else { return nil }
      record.category = fallback.id
      record.child = nil
    }
    next.entries.append(record)
    return next.valid ? next : nil
  }
}

extension NamedTemplate {
  var pickerTitle: String {
    guard key != route else { return route }
    let method = route == "MTN MoMo" ? "MTN phone transfer" : route
    return name + " — " + method
  }

  func canCorrectToEKash(_ recipient: String) -> Bool {
    route == "MTN MoMo" && key != route &&
      recipientNumber(recipient, method: route) == nil &&
      recipientNumber(recipient, method: "Bank") != nil
  }

  var key: String { name == route ? route : id.uuidString }
}

extension Filters {
  func window(_ now: Date) -> DateInterval {
    var cal = Calendar.current
    cal.firstWeekday = 2
    let unit: Calendar.Component
    switch period {
    case "Today", "Yesterday": unit = .day
    case "This week", "Last week": unit = .weekOfYear
    case "This year": unit = .year
    default: unit = .month
    }
    let previous = ["Yesterday", "Last week", "Last month"].contains(period)
    return cal.dateInterval(
      of: unit, for: cal.date(byAdding: unit, value: previous ? -1 : 0, to: now)!)!
  }
}

struct SpendPoint: Identifiable {
  let id: Date
  let amount: Int
}

extension Filters {
  func trend(_ rows: [Entry], now: Date = Date()) -> (Calendar.Component, [SpendPoint]) {
    let cal = Calendar.current
    let interval = window(now)
    var lower = interval.start
    var upper = interval.end
    if period == "Custom" {
      lower = cal.startOfDay(for: start)
      upper = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: end))!
    }
    if period == "All time" {
      guard let first = rows.map(\.date).min(), let last = rows.map(\.date).max() else {
        return (.month, [])
      }
      lower = cal.startOfDay(for: first)
      upper = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: last))!
    }
    let days = cal.dateComponents([.day], from: lower, to: upper).day ?? 0
    let unit: Calendar.Component =
      days <= 1 ? .hour : days <= 62 ? .day : days <= 1461 ? .month : .year
    var totals = [Date: Int]()
    for row in rows where row.date >= lower && row.date < upper {
      if let bucket = cal.dateInterval(of: unit, for: row.date)?.start {
        totals[bucket, default: 0] += row.spending
      }
    }
    var cursor = cal.dateInterval(of: unit, for: lower)!.start
    var points = [SpendPoint]()
    while cursor < upper && points.count < 100 {
      points.append(SpendPoint(id: cursor, amount: totals[cursor] ?? 0))
      cursor = cal.date(byAdding: unit, value: 1, to: cursor)!
    }
    if cursor < upper {
      points = totals.keys.sorted().map { SpendPoint(id: $0, amount: totals[$0]!) }
    }
    return (unit, points)
  }
}

// Pins intentionally have no recipient, amount, SMS, receipt or payment state.
struct PaymentPreset: Codable {
  let id: UUID
  let funding: BalanceSource?
  let method: String
  let templateKey: String?
  let purpose: String
  var category: UUID?
  var child: UUID?
  let date: Date
  init(_ source: Entry) {
    id = UUID()
    funding = source.funding
    method = source.method
    templateKey = source.templateKey
    purpose = source.actionPurpose
    category = source.category
    child = source.child
    date = Date()
  }
  var entry: Entry {
    var e = Entry(
      id: id, date: date, method: method, status: "Successful", purpose: purpose,
      category: category, child: child)
    e.templateKey = templateKey
    if method == "eKash" {
      e.funding = funding ?? .momo
      if e.funding == .bk {
        e.quick = true
        e.direction = "Transfer"
      }
    }
    return e
  }
}

extension MoneyMessage {
  private static func equity(_ line: String, groups: (String) -> [[String]]) -> Entry? {
    let amount = #"([0-9]+)(?:\.00)?"#
    let mask = #"[0-9]+\*+([0-9]{4})"#
    let ref = #"([A-Z0-9-]{4,40})"#
    let balance = #"([0-9]+)(?:\.([0-9]{2}))?"#
    let sent =
      "^" + amount + " RWF has been successfully sent to (.{1,100}?) " + mask
      + #" *\. Ref\. *"# + ref
      + #" on ([0-9]{2}/[0-9]{2}/[0-9]{4} at [0-9]{2}:[0-9]{2}) CAT\. Balance: *RWF "# + balance
      + " Charges RWF " + amount + ", SMS alert charge RWF " + amount
      + #"(?: Customer care: *[+0-9 /]+)?$"#
    let received =
      "^You have received " + amount + " RWF from (.{1,100}?) " + mask
      + " to your Equity account " + mask + #"\. Ref\. *"# + ref
      + #" on ([0-9]{2} [A-Za-z]{3} [0-9]{4} at [0-9]{2}:[0-9]{2}) CAT\.?$"#
    let incoming =
      "^You have just received RWF " + amount + " [0-9]{8,20}, REF " + ref
      + #" ([0-9]{2} [A-Za-z]{3} [0-9]{4}) on eKash\. Your new balance is RWF "# + balance
      + #"\.?$"#
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Africa/Kigali")
    var entry = Entry(
      method: "Bank", status: "Successful", direction: "Income", purpose: "Equity transfer")
    entry.funding = .equity
    entry.importedMessage = true
    if let m = groups(sent).first {
      formatter.dateFormat = "dd/MM/yyyy 'at' HH:mm"
      guard let date = formatter.date(from: m[4]), let principal = Int(m[0]), let whole = Int(m[5]),
        let fee = Int(m[7]), let sms = Int(m[8]), sms <= Int.max - fee,
        principal <= Int.max - fee - sms
      else { return nil }
      entry.amount = principal
      entry.direction = "Expense"
      entry.payee = m[1]
      entry.counterpartySuffix = m[2]
      entry.confirmationID = m[3].uppercased()
      entry.date = date
      entry.fee = fee + sms
      entry.smsFee = sms
      entry.balance = StatementBalance(source: .equity, amount: whole, date: date, cents: Int(m[6]))
    } else if let m = groups(received).first {
      formatter.dateFormat = "dd MMM yyyy 'at' HH:mm"
      guard let date = formatter.date(from: m[5]), let principal = Int(m[0]) else { return nil }
      entry.amount = principal
      entry.date = date
      entry.payee = m[1]
      entry.counterpartySuffix = m[2]
      entry.accountSuffix = m[3]
      entry.confirmationID = m[4].uppercased()
    } else if let m = groups(incoming).first {
      formatter.dateFormat = "dd MMM yyyy"
      guard let date = formatter.date(from: m[2]), let principal = Int(m[0]), let whole = Int(m[3])
      else { return nil }
      entry.amount = principal
      entry.date = date
      entry.method = "eKash"
      entry.payee = "eKash deposit"
      entry.confirmationID = m[1].uppercased()
      entry.balance = StatementBalance(
        source: .equity, amount: whole, date: date, cents: Int(m[4]), dayOnly: true)
    } else {
      return nil
    }
    guard entry.amount > 0 else { return nil }
    entry.confirmationDate = entry.date
    return entry
  }
}

extension Ledger {
  // Pair two independent statements for one movement of money. Each account keeps its own
  // reported balance and transaction ID; only the BK charge contributes to spending.
  @discardableResult mutating func reconcileBKToMomoTransfers() -> Bool {
    var changed = false
    let outgoing = entries.indices.filter { index in
      let row = entries[index]
      return row.institution == .bk && row.method == "eKash" && row.importedMessage == true
        && row.status == "Successful" && ["Expense", "Transfer"].contains(row.direction)
        && row.amount > 0 && row.confirmationID != nil && row.accountSuffix != nil
        && !row.reference.isEmpty
    }
    let incoming = entries.indices.filter { index in
      let row = entries[index]
      return row.institution == .momo && row.importedMessage == true
        && row.status == "Successful" && row.direction == "Income"
        && row.confirmationID != nil && row.balance?.source == .momo
    }
    func candidates(for debit: Entry) -> [Int] {
      incoming.filter { index in
        let credit = entries[index]
        guard let sourceSuffix = debit.accountSuffix,
          debit.amount == credit.amount,
          debit.payee.clean.caseInsensitiveCompare(credit.payee.clean) == .orderedSame
        else { return false }
        let gap = abs(debit.date.timeIntervalSince(credit.date))
        if credit.sourceInstitution == BalanceSource.bk.rawValue,
          let hint = credit.counterpartySuffix {
          return sourceSuffix.hasSuffix(hint) && gap <= 5
        }
        // Older ledgers saved neither FSP nor AcctId. Use only a uniquely matching
        // bank statement and wallet credit less than a second apart.
        return credit.sourceInstitution == nil && credit.counterpartySuffix == nil
          && credit.method == "MTN MoMo" && credit.reference.isEmpty
          && trackedSuffix(.bk) == sourceSuffix && gap <= 1
      }
    }
    for debitIndex in outgoing {
      let matches = candidates(for: entries[debitIndex])
      guard matches.count == 1 else { continue }
      let creditIndex = matches[0]
      guard outgoing.filter({ candidates(for: entries[$0]).contains(creditIndex) }).count == 1
      else { continue }
      changed = true
      entries[debitIndex].direction = "Transfer"
      entries[debitIndex].destinationInstitution = BalanceSource.momo.rawValue
      entries[creditIndex].direction = "Transfer in"
      entries[creditIndex].sourceInstitution = BalanceSource.bk.rawValue
      entries[creditIndex].originalPayment = entries[debitIndex].id
      entries[creditIndex].category = entries[debitIndex].category
      entries[creditIndex].child = entries[debitIndex].child
    }
    return changed
  }

  // An Equity sent receipt can identify the other leg of a transfer to our tracked BK account.
  // Keep the source bank's reported balance; the receiving leg has no BK balance statement.
  mutating func creditOwnEquityTransfers() {
    let target = trackedSuffix(.bk)
    guard let target else { return }
    for index in entries.indices {
      let sent = entries[index]
      guard sent.institution == .equity, sent.importedMessage == true,
        sent.status == "Successful", ["Expense", "Transfer"].contains(sent.direction),
        sent.counterpartySuffix == target, sent.amount > 0,
        sent.confirmationID != nil else { continue }
      if entries[index].direction == "Expense" { entries[index].direction = "Transfer" }
      guard !entries.contains(where: {
        $0.originalPayment == sent.id && $0.direction == "Transfer in"
      }) else { continue }
      var incoming = Entry(amount: sent.amount, date: sent.date, method: "Bank",
        status: "Successful", direction: "Transfer in", payee: sent.payee,
        purpose: "From Equity Bank")
      incoming.funding = .bk
      incoming.category = sent.category
      incoming.accountSuffix = target
      incoming.originalPayment = sent.id
      incoming.confirmationDate = sent.confirmationDate
      incoming.confirmationID = sent.confirmationID
      entries.append(incoming)
    }
  }

  func suffixes(_ source: BalanceSource) -> [String] {
    Set(entries.filter { $0.institution == source }.compactMap(\.accountSuffix)).sorted()
  }
  func trackedSuffix(_ source: BalanceSource) -> String? {
    if let selected = trackedSuffixes?[source.rawValue] { return selected }
    let known = suffixes(source)
    return known.count == 1 ? known.first : nil
  }
  func needsSelection(_ source: BalanceSource) -> Bool {
    trackedSuffixes?[source.rawValue] == nil && suffixes(source).count > 1
  }
  func accepts(_ entry: Entry) -> Bool {
    guard let source = entry.institution else { return true }
    if needsSelection(source) { return false }
    guard let incoming = entry.accountSuffix, let selected = trackedSuffix(source) else {
      return true
    }
    return incoming == selected
  }
  var trackedEntries: [Entry] {
    let selections = Dictionary(
      uniqueKeysWithValues: BalanceSource.allCases.map { ($0, trackedSuffix($0)) })
    return entries.filter { entry in
      guard let source = entry.institution, let suffix = entry.accountSuffix else { return true }
      return (selections[source] ?? nil) == suffix
    }
  }
  var accountLabels: [String] {
    Set(entries.compactMap { $0.institution?.rawValue }).sorted()
  }
  var balanceLabels: [String] { BalanceSource.allCases.map(\.rawValue) }
  func snapshots(_ label: String) -> [StatementBalance] {
    guard let source = BalanceSource(rawValue: label), !needsSelection(source) else { return [] }
    let selected = trackedSuffix(source)
    let values = entries.compactMap { entry -> StatementBalance? in
      guard entry.institution == source,
        entry.accountSuffix == nil || entry.accountSuffix == selected,
        entry.status == "Successful", entry.importedMessage == true
      else { return nil }
      return entry.balance
    }
    guard let newest = values.max(by: { $0.date < $1.date }) else { return [] }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Africa/Kigali")!
    return values.filter {
      $0.date == newest.date
        || ($0.dayOnly == true && cal.isDate($0.date, inSameDayAs: newest.date))
    }
  }
}

extension Ledger {
  var reportedTotal: Decimal? {
    var total = Decimal.zero
    var count = 0
    for source in BalanceSource.allCases {
      guard !needsSelection(source) else { return nil }
      if !entries.contains(where: {
        $0.institution == source && $0.status == "Successful" && $0.importedMessage == true
      }) {
        continue
      }
      guard let balance = latestBalance(source) else { return nil }
      total += balance.exact
      count += 1
    }
    return count > 1 ? total : nil
  }
}

extension Ledger {
  // Offer a review of missing fields only for a unique, exact receipt match.
  func enrichedReceipt(_ sms: Entry) -> Entry? {
    guard sms.importedMessage == true, let id = sms.confirmationID else { return nil }
    let found = entries.filter {
      $0.importedMessage == true && $0.confirmationID == id && $0.institution == sms.institution
        && $0.amount == sms.amount && $0.confirmationDate == sms.confirmationDate
        && $0.payee.caseInsensitiveCompare(sms.payee) == .orderedSame
    }
    guard found.count == 1, var entry = found.first else { return nil }
    var changed = false
    if sms.popupPayment == true, entry.popupPayment == nil, entry.method == "MTN MoMo",
      entry.direction == "Transfer", entry.reference.isEmpty, entry.status == "Successful",
      entry.purpose == "MoMo transaction"
    {
      entry.popupPayment = true
      entry.method = "MoMo Pay"
      entry.direction = "Expense"
      changed = true
    }
    if entry.externalID == nil, let et = sms.externalID {
      entry.externalID = et
      changed = true
    }
    if entry.paymentReference == nil, let ref = sms.paymentReference {
      entry.paymentReference = ref
      changed = true
    }
    if entry.reference.isEmpty, entry.method == "MoMo Pay", let code = sms.merchantCode {
      entry.reference = code
      changed = true
    }
    return changed ? entry : nil
  }
}

// Keep persisted route keys stable across template, preset and backup versions.
let popupMethod = "MoMo Pay (Popup)"
func paymentLabel(_ key: String) -> String {
  switch key {
  case "MoMo Pay": return "MoMo Code"
  case "MTN MoMo": return "MoMo Transfer"
  case "Bank": return "Bank Transfer"
  default: return key
  }
}

extension Entry {
  var filterMethod: String { popupPayment == true ? popupMethod : method }
  var paymentTitle: String {
    if let shortcutTitle { return shortcutTitle }
    if method == "eKash" && institution == .bk
      && destinationInstitution == BalanceSource.momo.rawValue {
      return "Bank of Kigali → MTN MoMo"
    }
    if method == "Bank" { return "Bank Transfer · " + (institution?.rawValue ?? route) }
    return popupPayment == true ? popupMethod : paymentLabel(route)
  }
}

extension Filters {
  var availableMethods: [String] {
    switch BalanceSource(rawValue: account) {
    case .bk: return ["eKash", "Bank"]
    case .equity: return ["Bank"]
    case .momo: return ["MoMo Pay", "MTN MoMo", "eKash", popupMethod]
    case nil: return ["MoMo Pay", "MTN MoMo", "eKash", popupMethod, "Bank"]
    }
  }
  mutating func selectAccount(_ value: String) {
    account = value
    if !availableMethods.contains(method) { method = "" }
  }
}

struct RecipientMatch {
  let label: String
  let number: String
  let routes: [String]

  init?(_ raw: String) {
    let ekash = [paymentRoute("eKash", .momo), bkEKash]
    if let phone = recipientNumber(raw, method: "MTN MoMo") {
      label = "Phone / eKash ID"
      number = phone
      routes = ["MTN MoMo"] + ekash
    } else if let code = recipientNumber(raw, method: "MoMo Pay") {
      label = "MoMo Code / eKash ID"
      number = code
      routes = ["MoMo Pay"] + ekash
    } else if let account = recipientNumber(raw, method: "eKash") {
      label = "Account / eKash ID"
      number = account
      routes = ekash
    } else {
      return nil
    }
  }
}

extension Ledger {
  // Keep a single visible shortcut per category. All variants remain in Customize.
  var quickTiles: [Entry] {
    var seen = Set<String>()
    let unique = favorites.filter { seen.insert(actionName($0).lowercased()).inserted }
    return Array(unique.prefix(3))
  }
}

extension Ledger {
  static let templateRoutes = ["MoMo Pay", "MTN MoMo", paymentRoute("eKash", .momo), bkEKash]

  static func prefix(for route: String) -> String {
    switch route {
    case "MoMo Pay": return "*182*8*1"
    case "MTN MoMo": return "*182*1*1"
    case bkEKash: return "*334"
    default: return "*182*1*2"
    }
  }

  func defaultTemplate(_ route: String) -> NamedTemplate? {
    let options = templatesForPayment(route)
    return options.first { $0.key == defaultTemplateKeys?[route] } ?? options.first
  }

  mutating func prefer(_ option: NamedTemplate) {
    guard templatesForPayment(option.route).contains(where: { $0.key == option.key }) else { return }
    var keys = defaultTemplateKeys ?? [:]
    keys[option.route] = option.key
    defaultTemplateKeys = keys
  }

  var showsBK: Bool {
    bkQuickEnabled ?? (templates[bkEKash] != nil ||
      extraTemplates?.contains { $0.route == bkEKash } == true || defaultTemplateKeys?[bkEKash] != nil)
  }

  func payRoutes(_ recipient: String) -> [String] {
    Self.visibleRoutes(recipient).filter { $0 != bkEKash || showsBK }
  }

  func payRoute(_ recipient: String, selected: String, preferred: String) -> String {
    let routes = payRoutes(recipient)
    if routes.contains(selected) { return selected }
    let ekash = paymentRoute("eKash", .momo)
    if let match = RecipientMatch(recipient) {
      if match.routes.contains("MoMo Pay") { return "MoMo Pay" }
      if !match.routes.contains("MTN MoMo") { return ekash }
      // Prefix allocation is a hint. The user can override it before dialing.
      switch match.number.prefix(3) {
      case "072", "073", "077": return ekash
      case "078", "079": return "MTN MoMo"
      default: return ""
      }
    }
    if routes.contains(preferred), preferred != bkEKash { return preferred }
    return routes.first { $0 != bkEKash && defaultTemplate($0) != nil } ?? ""
  }

  func quickTitle(_ option: NamedTemplate) -> String {
    if option.key == bkEKash, let name = bkQuickName?.clean, !name.isEmpty { return name }
    return option.title
  }

  func quickChoice(selected: String, preferred: String) -> NamedTemplate? {
    let options = quickChoices
    if selected.isEmpty {
      let lastRoute = options.first { $0.key == preferred }?.route ?? preferred
      return defaultTemplate(lastRoute) ?? options.first.flatMap { defaultTemplate($0.route) }
    }
    if Self.templateRoutes.contains(selected) { return defaultTemplate(selected) }
    return options.first { "exact:" + $0.key == selected || $0.key == selected }
  }
}

extension NamedTemplate {
  var title: String {
    if key != route { return name }
    if route == bkEKash { return pattern == bkMenu ? "BK menu" : "BK shortcut" }
    return paymentLabel(route)
  }
  var suggestedRoute: String? {
    Ledger.templateRoutes.first { $0 != route && pattern.hasPrefix(Ledger.prefix(for: $0) + "*") }
  }
}

extension Ledger {
  mutating func updateTemplate(_ value: NamedTemplate) {
    var list = extraTemplates ?? []
    defer { extraTemplates = list }
    guard let index = list.firstIndex(where: { $0.id == value.id }) else {
      list.append(value)
      return
    }
    let old = list[index]
    list[index] = value
    guard old.route != value.route else { return }
    if defaultTemplateKeys?[old.route] == old.key { defaultTemplateKeys?[old.route] = nil }
    savedActions = savedActions?.map { preset in
      guard preset.templateKey == old.key else { return preset }
      var entry = preset.entry
      entry.method = paymentMethod(for: value.route)
      entry.funding = entry.method == "eKash" ? (value.route == bkEKash ? .bk : .momo) : nil
      return PaymentPreset(entry)
    }
  }
}

extension Ledger {
  var pinnedCategories: Set<UUID> {
    if let categoryPins { return categoryPins }
    // Older backups keyed pins by template, category, child and purpose.
    return Set((pins ?? []).compactMap { key -> UUID? in
      let fields = key.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false)
      guard fields.count == 5, fields[0] == "action" else { return nil }
      return UUID(uuidString: String(fields[3].isEmpty ? fields[2] : fields[3]))
    })
  }

  mutating func toggleCategoryPin(_ id: UUID) {
    var ids = pinnedCategories
    if !ids.insert(id).inserted { ids.remove(id) }
    categoryPins = ids
  }

  var categoryShortcuts: [Grouping] {
    let pinned = pinnedCategories
    let active = Set(groups.filter { !$0.archived && $0.parent == nil }.map(\.id))
    var counts = [UUID: Int]()
    for entry in trackedEntries where entry.status == "Successful" && !entry.incoming {
      if let id = entry.child ?? entry.category { counts[id, default: 0] += 1 }
    }
    return groups.filter { group in
      !group.archived && active.contains(group.parent ?? group.id)
        && (pinned.contains(group.id) || counts[group.id] != nil)
    }.sorted { a, b in
      let left = counts[a.id, default: 0], right = counts[b.id, default: 0]
      return left == right ? a.name.localizedStandardCompare(b.name) == .orderedAscending : left > right
    }
  }

  static func visibleRoutes(_ recipient: String) -> [String] {
    recipient.clean.isEmpty ? templateRoutes : RecipientMatch(recipient)?.routes ?? []
  }
}

extension Entry {
  var isReturn: Bool { direction == "Refund" || direction == "Reversal" }
  var incoming: Bool { isReturn || direction == "Income" || direction == "Transfer in" }
  var moneyBack: Int { isReturn && status == "Successful" ? amount : 0 }
  var netSpending: Int { spending - moneyBack }
}

extension Ledger {
  // Each incoming/outgoing leg belongs to the institution on its own receipt.
  // Only apply entries strictly newer than the last unambiguous balance.
  func estimate(_ source: BalanceSource) -> Decimal? {
    guard let anchor = latestBalance(source), anchor.dayOnly != true else { return nil }
    var result = anchor.exact
    for row in trackedEntries where row.institution == source && row.status == "Successful" {
      guard row.balance == nil, (row.confirmationDate ?? row.date) > anchor.date else { continue }
      result += row.incoming ? Decimal(row.amount) - Decimal(row.paidFees) : -Decimal(row.cost)
    }
    return result
  }

  func validReturns() -> Bool {
    var credited = [UUID: Int]()
    var reversed = Set<UUID>()
    for row in entries where row.isReturn {
      guard let id = row.originalPayment else {
        if row.direction == "Reversal" { return false }
        continue
      }
      guard let original = entries.first(where: { $0.id == id }),
        original.status == "Successful", original.direction == "Expense",
        original.date <= row.date else { return false }
      if row.status != "Successful" { continue }
      if row.direction == "Reversal" {
        guard row.institution == original.institution, reversed.insert(id).inserted else { return false }
      }
      guard row.amount <= original.cost - credited[id, default: 0] else { return false }
      credited[id, default: 0] += row.amount
    }
    return true
  }
}

struct SMSBatch {
  var ledger: Ledger
  var added = [Entry]()
  var linked = [Entry]()
  var review = [Entry]()
  var duplicates = 0

  init(_ book: Ledger, _ messages: [Entry]) {
    ledger = book
    ledger.creditOwnEquityTransfers()
    ledger.reconcileBKToMomoTransfers()
    for var sms in messages {
      ledger.classifyEKash(&sms)
      if sms.usdCents != nil && sms.appliedRate == nil { sms.appliedRate = book.exchangeRate }
      if ledger.entries.contains(where: { $0.id == sms.id }) { duplicates += 1; continue }
      guard sms.importedMessage == true, sms.validPrincipal, ledger.accepts(sms),
            sms.confirmationDate != nil, sms.confirmationID != nil || !sms.reference.isEmpty,
            ledger.enrichedReceipt(sms) == nil else { review.append(sms); continue }
      if sms.repeatsConfirmation(in: ledger) {
        duplicates += 1
        continue
      }
      let candidates = ledger.entries.filter {
        sms.matchesRide($0, categoryID: ledger.motoCategoryID)
      }
      let possible = ledger.entries.filter {
        $0.importedMessage != true && $0.institution == sms.institution
          && $0.amount == sms.amount && $0.incoming == sms.incoming
          && ["Pending", "Successful"].contains($0.status)
          && abs($0.date.timeIntervalSince(sms.date)) <= 1800
      }
      if !candidates.isEmpty || !possible.isEmpty {
        if candidates.count == 1, possible.count == 1, let target = candidates.first,
           target.id == possible.first?.id, target.status == "Pending", target.quick == true,
           !sms.reference.isEmpty || (sms.unnumberedEKashReceipt &&
             (0...300).contains(sms.date.timeIntervalSince(target.date)) &&
             (target.destinationInstitution == nil || target.destinationInstitution == sms.destinationInstitution)),
           let next = ledger.linkingRide(target.id, to: sms) {
          ledger = next
          ledger.creditOwnEquityTransfers()
          ledger.reconcileBKToMomoTransfers()
          linked.append(sms)
        } else { review.append(sms) }
        continue
      }
      guard let root = ledger.options().first(where: { !$0.archived && $0.name.lowercased() == "other" })
        ?? ledger.options().first(where: { !$0.archived }) else { review.append(sms); continue }
      let past = ledger.trackedEntries.filter {
        $0.status == "Successful" && $0.institution == sms.institution && $0.filterMethod == sms.filterMethod
          && $0.incoming == sms.incoming && $0.payee.caseInsensitiveCompare(sms.payee) == .orderedSame
          && $0.reference == sms.reference && !$0.payee.isEmpty
      }.max { $0.date < $1.date }
      sms.category = root.id
      if let past, let id = past.category, ledger.options().contains(where: { $0.id == id && !$0.archived }) {
        sms.category = id
        if ledger.options(id).contains(where: { $0.id == past.child && !$0.archived }) {
          sms.child = past.child
        }
      } else if sms.isYegoPayment, let transport = ledger.options().first(where: {
        !$0.archived && $0.name.lowercased() == "transport"
      }) { sms.category = transport.id }
      ledger.entries.append(sms)
      ledger.creditOwnEquityTransfers()
      ledger.reconcileBKToMomoTransfers()
      added.append(sms)
    }
  }
}

struct SMSFile {
  let messages: [Entry]
  let skipped: Int
  init(_ data: Data) throws {
    guard data.count <= 2_000_000, let text = String(data: data, encoding: .utf8) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let lines: [String]
    if text.clean.hasPrefix("[") {
      lines = try JSONDecoder().decode([String].self, from: data)
    } else {
      guard !text.clean.hasPrefix("{") else { throw CocoaError(.fileReadCorruptFile) }
      lines = text.split(whereSeparator: { $0.isNewline }).map { String($0).clean }.filter { !$0.isEmpty }
    }
    guard (1...500).contains(lines.count) else { throw CocoaError(.fileReadCorruptFile) }
    messages = lines.compactMap { MoneyMessage.parse($0) }
    skipped = lines.count - messages.count
  }
}

struct BalanceWarning {
  let source: BalanceSource
  let available: Decimal
  let shortfall: Decimal
}

extension Ledger {
  func paymentWarning(route: String, amount: Int) -> BalanceWarning? {
    guard amount > 0, route == bkEKash || paymentRoutes.contains(route) else { return nil }
    let source: BalanceSource = route == bkEKash ? .bk : .momo
    return paymentWarning(source: source, amount: amount)
  }

  func paymentWarning(source: BalanceSource?, amount: Int) -> BalanceWarning? {
    guard let source, amount > 0, let available = estimate(source), available <= Decimal(amount) else { return nil }
    return BalanceWarning(source: source, available: available, shortfall: Decimal(amount) - available)
  }
}

// A contact number must be a mobile, even when eKash also accepts numeric codes.
func contactMobile(_ value: String) -> String? {
  let phone = value.filter { !"() .-\u{00A0}\u{202F}\u{2011}".contains($0) }
  let normalized = phone.hasPrefix("00250") ? String(phone.dropFirst(2)) : phone
  return recipientNumber(normalized, method: "MTN MoMo")
}

struct PaymentShortcut: Codable, Identifiable {
  var id = UUID()
  var name = ""
  var pattern = ""
  var source: BalanceSource?
  var enabled = false

  var normalizedPattern: String {
    pattern.replacingOccurrences(of: "{eKashID}", with: "{recipient}")
  }

  var valid: Bool {
    let code = normalizedPattern
    return !name.clean.isEmpty && name == name.clean && name.count <= 40 &&
      name.lowercased() != "momo" && code.count <= 100 && code == code.clean &&
      code.components(separatedBy: "{recipient}").count == 2 &&
      code.components(separatedBy: "{amount}").count == 2 &&
      code.components(separatedBy: "{pin}").count <= 2 &&
      code.range(of: #"^\*[0-9]{3,6}(?:\*(?:[0-9]{1,3}|\{recipient\}|\{amount\}|\{pin\}))+#$"#,
                 options: .regularExpression) != nil &&
      (!code.hasPrefix("*334*") || source == .bk) &&
      (!code.hasPrefix("*182*") || source == .momo)
  }

  func payment(_ recipient: String, amount: String) -> Entry? {
    guard enabled, valid, let number = recipientNumber(recipient, method: "eKash"),
      let value = Int(amount), value > 0, amount.allSatisfy({ $0.isNumber }) else { return nil }
    var method = "Other"
    if source == .equity || source == .bk { method = "Bank" }
    if normalizedPattern == bkShortcut.replacingOccurrences(of: "{eKashID}", with: "{recipient}") { method = "eKash" }
    if source == .momo {
      method = paymentRoutes.first(where: { pattern.hasPrefix(Ledger.prefix(for: $0) + "*") })
        .map { paymentMethod(for: $0) } ?? "Other"
      if method != "Other" && recipientNumber(recipient, method: method) == nil { return nil }
    }
    var entry = Entry(amount: value, method: method, direction: "Expense",
                      payee: number, reference: number, purpose: name)
    entry.funding = source
    entry.shortcutID = id
    entry.shortcutTitle = name
    entry.quick = true
    return entry
  }
}

extension Ledger {
  var enabledShortcuts: [PaymentShortcut] { (paymentShortcuts ?? []).filter { $0.enabled } }

  func quickDial(_ entry: Entry) -> (code: String, url: URL?)? {
    guard let id = entry.shortcutID else {
      let pattern = pattern(for: entry)
      guard Self.verifiedTemplate(pattern, route: entry.route),
            let code = entry.launchCode(pattern), let url = Self.phoneURL(code) else { return nil }
      return (code, url)
    }
    guard let item = enabledShortcuts.first(where: { $0.id == id }),
          let expected = item.payment(entry.reference, amount: String(entry.amount)),
          expected.reference == entry.reference, expected.method == entry.method,
          expected.funding == entry.funding, entry.quick == true, entry.status == "Pending" else { return nil }
    let code = item.normalizedPattern.replacingOccurrences(of: "{recipient}", with: entry.reference)
      .replacingOccurrences(of: "{amount}", with: String(entry.amount))
    if code.contains("{pin}") { return (code, nil) }
    guard let url = Self.shortcutURL(code) else { return nil }
    return (code, url)
  }

  private static func shortcutURL(_ code: String) -> URL? {
    guard code.range(of: #"^\*[0-9]+(?:\*[0-9]+)+#$"#, options: .regularExpression) != nil else { return nil }
    return URL(string: "tel:" + code.dropLast() + "%23")
  }

  func pinPreview(_ entry: Entry) -> String? {
    guard entry.status == "Pending", entry.importedMessage != true,
          ["Expense", "Transfer"].contains(entry.direction), let dial = quickDial(entry) else { return nil }
    if entry.shortcutID != nil { return dial.url == nil ? dial.code : nil }
    guard entry.isBKQuick, showsBK, pattern(for: entry) == bkShortcut else { return nil }
    return bkShortcut.replacingOccurrences(of: "{eKashID}", with: entry.reference)
      .replacingOccurrences(of: "{amount}", with: String(entry.amount))
  }

  func confirmedURL(_ entry: Entry, preview: String, pin: String) -> URL? {
    guard Entry.validBKPin(pin), pinPreview(entry) == preview else { return nil }
    if entry.shortcutID == nil { return entry.bkPaymentURL(pin: pin) }
    return Self.shortcutURL(preview.replacingOccurrences(of: "{pin}", with: pin))
  }
}


// Migrate only clearly equivalent legacy categories. Never infer an expense's
// purpose from a broad legacy label or remove user-created categories.
extension Ledger {
  func migratingStarterCategories() -> Ledger? {
    guard valid else { return nil }
    guard (categoryCatalogVersion ?? 0) < Self.starterCategoryVersion else { return self }
    var next = self
    let originalPins = pinnedCategories

    func find(_ name: String, parent: UUID?) -> Grouping? {
      next.groups.first { $0.parent == parent && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }
    @discardableResult func ensure(_ name: String, parent: UUID?) -> Grouping {
      if let group = find(name, parent: parent) { return group }
      let group = Grouping(name: name, parent: parent)
      next.groups.append(group)
      return group
    }
    for (name, children) in Self.starterCatalog {
      let root = ensure(name, parent: nil)
      if !root.archived {
        for child in children { ensure(child, parent: root.id) }
      }
    }

    typealias Destination = (root: UUID, child: UUID?)
    var mapping = [UUID: Destination]()
    func destination(_ rootName: String, _ childName: String? = nil) -> Destination? {
      guard let root = find(rootName, parent: nil), !root.archived else { return nil }
      if let childName {
        guard let child = find(childName, parent: root.id), !child.archived else { return nil }
        return (root.id, child.id)
      }
      return (root.id, nil)
    }
    func mapRoot(_ group: Grouping, to root: String, child: String? = nil) {
      if let target = destination(root, child) { mapping[group.id] = target }
    }
    func mapChildren(_ group: Grouping, equivalents: [String: (String, String)]) {
      for child in options(group.id) where !child.archived {
        if let (rootName, childName) = equivalents[child.name.lowercased()],
           let target = destination(rootName, childName) {
          mapping[child.id] = target
        }
      }
    }

    let oldRoots = options().filter { !$0.archived }
    for root in oldRoots {
      switch root.name.lowercased() {
      case "hosting & domains":
        mapRoot(root, to: "Digital", child: "Hosting & domains")
      case "software":
        mapRoot(root, to: "Digital", child: "Software")
      case "fees":
        mapRoot(root, to: "Finance")
        mapChildren(root, equivalents: [
          "bank fees": ("Finance", "Bank charges"), "bank charges": ("Finance", "Bank charges"),
          "momo fees": ("Finance", "MoMo fees"), "mobile money fees": ("Finance", "MoMo fees"),
          "loan interest": ("Finance", "Loan interest"), "taxes": ("Finance", "Taxes"),
          "government services": ("Finance", "Government services")
        ])
      case "family":
        mapChildren(root, equivalents: [
          "family support": ("Giving", "Family support"), "gifts": ("Giving", "Gifts"),
          "tithes": ("Giving", "Tithes"), "offerings": ("Giving", "Offerings"),
          "charity": ("Giving", "Charity"), "social funds": ("Giving", "Social funds")
        ])
      case "bills":
        mapChildren(root, equivalents: [
          "electricity": ("Home", "Electricity"), "water": ("Home", "Water"),
          "rent": ("Home", "Rent"), "cooking fuel": ("Home", "Cooking fuel"),
          "internet": ("Digital", "Internet"), "airtime": ("Digital", "Airtime"),
          "data": ("Digital", "Data"), "subscriptions": ("Digital", "Subscriptions")
        ])
      default: break
      }
    }

    // A root-only record maps only the root. Records linked to custom children
    // do not accidentally lose their child even if the parent's name maps.
    for index in next.entries.indices {
      let entry = next.entries[index]
      if let id = entry.child ?? entry.category, let target = mapping[id] {
        next.entries[index].category = target.root
        next.entries[index].child = target.child
      }
    }

    func mappedPin(_ id: UUID) -> UUID {
      guard let target = mapping[id] else { return id }
      return target.child ?? target.root
    }
    next.categoryPins = Set(originalPins.map(mappedPin))
    if let moto = next.motoCategoryID, let target = mapping[moto], let child = target.child {
      next.motoCategoryID = child
    }

    // Old payment presets and pins may still exist in older backups.
    next.savedActions = next.savedActions?.map { preset in
      var value = preset
      if let id = value.child ?? value.category, let target = mapping[id] {
        value.category = target.root
        value.child = target.child
      }
      return value
    }
    next.pins = next.pins.map { keys in
      Set(keys.map { key in
        var fields = key.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 5, fields[0] == "action",
          let id = UUID(uuidString: fields[3].isEmpty ? fields[2] : fields[3]),
          let target = mapping[id] else { return key }
        fields[2] = target.root.uuidString
        fields[3] = target.child?.uuidString ?? ""
        return fields.joined(separator: "|")
      })
    }

    func hasReferences(_ id: UUID) -> Bool {
      next.entries.contains { $0.category == id || $0.child == id } ||
        next.pinnedCategories.contains(id) || next.motoCategoryID == id ||
        (next.savedActions ?? []).contains { $0.category == id || $0.child == id }
    }
    // Archive (never delete) the superseded unused legacy nodes. Ambiguous
    // categories with records or custom children remain available for review.
    for index in next.groups.indices {
      let group = next.groups[index]
      if group.parent != nil && mapping[group.id] != nil && !hasReferences(group.id) {
        next.groups[index].archived = true
      }
    }
    let legacyNames: Set<String> = ["family", "bills", "hosting & domains", "software", "business travel", "fees"]
    for index in next.groups.indices {
      let group = next.groups[index]
      if group.parent == nil && legacyNames.contains(group.name.lowercased()) &&
          !hasReferences(group.id) &&
          !next.groups.contains(where: { $0.parent == group.id && !$0.archived }) {
        next.groups[index].archived = true
      }
    }
    next.categoryCatalogVersion = Self.starterCategoryVersion
    return next.valid ? next : nil
  }
}
