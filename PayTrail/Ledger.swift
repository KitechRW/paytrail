import Foundation

let methods = ["eKash", "MoMo Pay", "MTN MoMo"]
let legacyMethods = ["MTN MoMo", "Airtel Money", "eKash", "MoMo Pay", "Bank", "Cash", "Other"]
let statuses = ["Pending", "Successful", "Failed", "Cancelled", "Draft"]
let directions = ["Expense", "Income", "Transfer"]

extension String {
  var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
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
}

struct StatementBalance: Codable {
  let source: BalanceSource
  let amount: Int
  let date: Date
}

extension Ledger {
  func latestBalance(_ source: BalanceSource) -> StatementBalance? {
    entries.compactMap { entry -> StatementBalance? in
      guard entry.status == "Successful", entry.importedMessage == true,
        entry.balance?.source == source
      else { return nil }
      return entry.balance
    }.max { $0.date < $1.date }
  }
}

let paymentRoutes = ["eKash · MTN MoMo", "MoMo Pay", "MTN MoMo"]

func paymentRoute(_ method: String, _ source: BalanceSource?) -> String {
  if method == "eKash", let source { return method + " · " + source.rawValue }
  return method
}

func recipientNumber(_ raw: String, method: String) -> String? {
  let text = raw.clean
  guard text.range(of: #"^\+?[0-9]+(?:[ -][0-9]+)*$"#, options: .regularExpression) != nil else {
    return nil
  }
  let n = text.filter { $0 != " " && $0 != "-" }
  guard n.contains(where: { $0 != "0" && $0 != "+" }) else { return nil }
  if method == "MoMo Pay" { return !n.hasPrefix("+") && n.count == 6 ? n : nil }
  if method == "Bank"
    || (method == "eKash" && (n.count == 15 || (n.count == 12 && !n.hasPrefix("2507"))))
  {
    return !n.hasPrefix("+") && [12, 15].contains(n.count) ? n : nil
  }
  guard method == "MTN MoMo" || method == "eKash",
    n.range(of: #"^(?:\+?250|0)?7[0-9]{8}$"#, options: .regularExpression) != nil
  else { return nil }
  return "0" + n.suffix(9)
}

func recipientHint(_ method: String) -> String {
  if method == "MoMo Pay" { return "6-digit merchant code" }
  if method == "eKash" { return "Rwandan mobile or 12/15-digit account" }
  if method == "Bank" { return "12 or 15-digit account" }
  return "Rwandan mobile, 07… or +2507…"
}

struct Entry: Codable, Identifiable {
  var id = UUID()
  var amount = 0
  var date = Date()
  var method = "MTN MoMo", status = statuses[0], direction = directions[0]
  var payee = "", reference = "", purpose = "", notes = ""
  var category: UUID?, child: UUID?
  var receipt: Data?
  var confirmationID: String?
  var importedMessage: Bool?
  var quick: Bool?
  var templateKey: String?
  var funding: BalanceSource?
  var route: String { paymentRoute(method, funding) }
  var balance: StatementBalance?
  var fee: Int?
  var confirmationDate: Date?
  var paidFees: Int { status == "Successful" ? fee ?? 0 : 0 }
  var cost: Int { amount + (fee ?? 0) }
  var spending: Int { status == "Successful" && direction == "Expense" ? cost : 0 }
  var expenseFees: Int { direction == "Expense" ? paidFees : 0 }
  var isBK: Bool { method == "Bank" || funding == .bk || balance?.source == .bk }
  func code(_ pattern: String) -> String? {
    guard !isBK, paymentRoutes.contains(route), Ledger.momoTemplate(pattern), amount > 0,
      let reference = recipientNumber(self.reference, method: method)
    else { return nil }
    return pattern.replacingOccurrences(of: "{recipient}", with: reference)
      .replacingOccurrences(of: "{amount}", with: String(amount))
  }
}

struct Ledger: Codable {
  var version = 1
  var groups = [
    "Food", "Transport", "Home", "Family", "Health", "Bills", "Hosting & domains", "Software",
    "Business travel", "Fees", "Other",
  ].map { Grouping(name: $0) }
  var entries = [Entry]()
  var templates = [String: String]()
  var extraTemplates: [NamedTemplate]?
  var pins: Set<String>?
  var savedActions: [PaymentPreset]?
  var motoCategoryID: UUID?
  func name(_ id: UUID?) -> String { groups.first { $0.id == id }?.name ?? "" }
  func options(_ parent: UUID? = nil) -> [Grouping] { groups.filter { $0.parent == parent } }
  static func phoneURL(_ code: String) -> URL? {
    guard code.hasPrefix("*182*"), code.count <= 182, code == code.clean,
      code.range(of: #"^\*[0-9]+(?:\*[0-9]+)+#$"#, options: .regularExpression) != nil
    else { return nil }
    // The final # is data, never a URL fragment.
    return URL(string: "tel:" + code.dropLast() + "%23")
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
    guard Set(extra.map { $0.id }).count == extra.count,
      Set(extra.map { $0.name.lowercased() }).count == extra.count,
      extra.allSatisfy({
        !$0.name.clean.isEmpty && $0.name.count <= 40 && !paymentRoutes.contains($0.name)
          && paymentRoutes.contains($0.route) && Self.momoTemplate($0.pattern)
      }),
      version == 1, Set(groups.map(\.id)).count == groups.count,
      Set(entries.map(\.id)).count == entries.count,
      templates.allSatisfy({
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
      guard (e.balance?.amount ?? 0) >= 0, e.amount > 0, e.amount <= Int.max - total,
        (e.fee ?? 0) >= 0,
        (e.fee ?? 0) <= Int.max - total - e.amount, !e.payee.clean.isEmpty,
        !e.purpose.clean.isEmpty,
        legacyMethods.contains(e.method), statuses.contains(e.status),
        directions.contains(e.direction),
        let c = e.category, roots.contains(c),
        e.child == nil || groups.contains(where: { $0.id == e.child && $0.parent == c }),
        (e.receipt?.count ?? 0) <= 2_000_000,
        abs(e.date.timeIntervalSince1970) < 253_402_300_800
      else { return false }
      total += e.cost
    }
    return true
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

struct Filters {
  var period = "This month", method = "", status = "", direction = "", query = ""
  var category: UUID?, child: UUID?
  var start = Date(), end = Date()
  func select(_ entries: [Entry], now: Date = Date()) -> [Entry] {
    let cal = Calendar.current
    let interval = window(now)
    return entries.filter { e in
      let within =
        period == "Custom"
        ? (e.date >= cal.startOfDay(for: start) && cal.startOfDay(for: e.date) <= end)
        : (interval.start <= e.date && e.date < interval.end)
      return (period == "All time" || within) && (method.isEmpty || e.method == method)
        && (status.isEmpty || status == e.status) && (direction.isEmpty || direction == e.direction)
        && (category == nil || category == e.category) && (child == nil || child == e.child)
        && (query.isEmpty
          || [e.payee, e.purpose, e.notes, e.reference].joined(separator: " ")
            .localizedCaseInsensitiveContains(query))
    }.sorted { $0.date > $1.date }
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
    let failed = !groups(
      #"\b(?:failed|failure|unsuccessful|declined|rejected|denied|insufficient funds|could not|unable to)\b"#
    ).isEmpty
    let outcome = failed ? "Failed" : "Successful"
    let identifiers = groups(
      #"\b(?:ft\s*id|tx\s*id|transaction\s*(?:id|number))\s*[:#-]?\s*([A-Z0-9-]{5,40})\b"#)
    guard identifiers.count <= 1 else { return nil }
    let messageID = identifiers.first?.first?.uppercased()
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
    let reported = balances.first.flatMap { rwf($0.joined()) }
    if !balances.isEmpty && reported == nil { return nil }
    func snapshot(_ date: Date) -> StatementBalance? {
      reported.map { StatementBalance(source: bank ? .bk : .momo, amount: $0, date: date) }
    }
    if bank {
      guard
        let b = groups(
          #"^TRANSFER - (EKASH|Bank of Kigali) (?:Beneficiary: (.{1,100}?) )?Credited account: *[0-9]+ Debited account: *[0-9]+ Amount: *RWF *([0-9,.]+) Transaction Charge: *RWF *[0-9,]+ Event #: *([A-Z0-9-]+) Status: *(?:COMPLETED|FAILED|DECLINED|UNSUCCESSFUL) Date: *(.{1,32}?) Channel: *MOBILE Available Balance: *RWF "#
        ).first,
        let amount = rwf(b[2]), amount > 0, let fee, amount <= Int.max - fee,
        let date = timestamp(b[4]), reported != nil
      else { return nil }
      let ekash = b[0].uppercased() == "EKASH"
      var entry = Entry(
        amount: amount, date: date, method: ekash ? "eKash" : "Bank",
        status: outcome, direction: "Transfer", payee: b[1].isEmpty ? "Bank of Kigali" : b[1],
        purpose: ekash ? "BK to eKash" : "BK transfer")
      guard let credited = groups(#"\bCredited account: *([0-9]+) "#).first?.first,
        recipientNumber(credited, method: entry.method) != nil
      else { return nil }
      entry.reference = credited
      if ekash { entry.funding = .bk }
      entry.confirmationID = b[3].uppercased()
      entry.importedMessage = true
      entry.fee = fee
      entry.balance = snapshot(date)
      entry.confirmationDate = date
      return entry
    }
    if let t = groups(
      #"^(?:\*164\*S\*)?Y['’]ello, A transaction of ([0-9,]+) RWF by (.{1,100}?) was completed at ([0-9-]+ [0-9:]+)\."#
    ).first {
      guard let amount = rwf(t[0]), amount > 0, amount <= Int.max - (fee ?? 0),
        let date = timestamp(t[2])
      else { return nil }
      var entry = Entry(
        amount: amount, date: date, status: outcome, direction: "Transfer",
        payee: t[1], purpose: "MoMo transaction")
      entry.importedMessage = true
      entry.confirmationID = messageID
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
      entry.confirmationID = messageID
      entry.balance = snapshot(date)
      entry.confirmationDate = date
      return entry
    }
    let value = #"(?:RWF|FRW)?\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.00)?\s*(?:RWF|FRW)?"#
    let action = #"(payment of|paid|sent|transferred|received)"#
    let matches = groups(
      #"\b"# + action + #"\s+"# + value
        + #"\s+(to|from)\s+(.{1,100}?)(?=\s+(?:on|at|has|failed|declined|unsuccessful|was|via|fee|balance|new balance|transaction ID|txid|with|your)\b|[.,;](?: |$)|$)"#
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
    if let parts = groups(#"\b(?:to|from)\s+(.+?)\s+\(?([0-9]{5,15})\)?(?=\s|[.,;]|$)"#).first,
      entry.payee.hasSuffix(parts[1]) || entry.payee.hasSuffix(parts[1] + ")")
    {
      entry.payee = parts[0].clean
      entry.reference = parts[1]
    }
    if m[0].lowercased().hasPrefix("pa") { entry.method = "MoMo Pay" }
    if !entry.reference.isEmpty && recipientNumber(entry.reference, method: entry.method) == nil {
      entry.reference = ""
    }
    entry.confirmationID = messageID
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
      if let confirmationID, let otherID = other.confirmationID { return otherID == confirmationID }
      guard other.importedMessage == true else { return false }
      return !reference.isEmpty && other.matchReference == matchReference && other.amount == amount
        && other.direction == direction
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
    let base = method.hasPrefix("eKash · ") ? "eKash" : method
    guard choices.contains(where: { $0.route == method && $0.key == (templateKey ?? method) }),
      let amount = Int(fare), amount > 0,
      fare.allSatisfy({ $0.isNumber }), let number = recipientNumber(recipient, method: base)
    else { return nil }
    var ride = Entry(
      amount: amount, method: base, payee: "Moto", reference: number, purpose: "Moto ride")
    ride.templateKey = templateKey
    if base == "eKash" { ride.funding = .momo }
    return ride
  }

  func recentRecipients(_ route: String) -> [Entry] {
    var seen = Set<String>()
    return Array(
      entries.filter { $0.route == route && $0.status == "Successful" && $0.direction != "Income" }
        .sorted { $0.date > $1.date }.filter {
          guard let number = recipientNumber($0.reference, method: $0.method) else { return false }
          return seen.insert(number).inserted
        }.prefix(8))
  }

  // Resolve both levels in a copy so a cancelled ride never changes the ledger.
  func startingMoto(_ ride: Entry) -> Ledger? {
    guard !entries.contains(where: { $0.id == ride.id }), ride.status == "Pending",
      let code = ride.code(pattern(for: ride)), Self.phoneURL(code) != nil
    else { return nil }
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
    var record = ride
    record.category = parent.id
    record.child = child.id
    next.entries.append(record)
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
    guard !isBK && !ride.isBK else { return false }
    guard recipientNumber(reference, method: method) != nil, let timestamp = confirmationDate,
      importedMessage == true,
      direction == "Expense" || (method == "eKash" && direction == "Transfer"),
      ride.importedMessage != true, ride.direction == "Expense",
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
    result.entries[i].payee = sms.payee
    result.entries[i].balance = sms.balance
    result.entries[i].fee = sms.fee ?? entries[i].fee
    result.entries[i].confirmationDate = sms.confirmationDate
    result.entries[i].confirmationID = sms.confirmationID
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
    guard !isBK, status == "Successful", direction == "Expense", paymentRoutes.contains(route),
      let category
    else { return nil }
    return "action|" + (templateKey ?? route) + "|" + category.uuidString + "|"
      + (child?.uuidString ?? "") + "|"
      + actionPurpose.lowercased()
  }
}

extension Ledger {
  func actionName(_ entry: Entry) -> String {
    let title =
      entry.actionPurpose.isEmpty ? name(entry.child ?? entry.category) : entry.actionPurpose
    return title.lowercased().hasPrefix("pay ") ? title : "Pay " + title
  }
  func actionKey(_ entry: Entry) -> String? {
    guard let key = entry.shortcutKey, Ledger.momoTemplate(pattern(for: entry)),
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
  var choices: [NamedTemplate] {
    motoMethods.map { NamedTemplate(name: $0, route: $0, pattern: templates[$0]!) }
      + (extraTemplates ?? [])
  }
  func pattern(for entry: Entry) -> String {
    if let key = entry.templateKey {
      return extraTemplates?.first { $0.id.uuidString == key && $0.route == entry.route }?.pattern
        ?? ""
    }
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
    for e in entries {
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
      !entries.contains(where: { $0.id == entry.id }),
      let code = entry.code(pattern(for: entry)), Self.phoneURL(code) != nil
    else { return nil }
    var next = self
    var record = entry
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
  let method: String
  let templateKey: String?
  let purpose: String
  let category: UUID?
  let child: UUID?
  let date: Date
  init(_ source: Entry) {
    id = UUID()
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
    if method == "eKash" { e.funding = .momo }
    return e
  }
}
