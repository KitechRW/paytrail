import Foundation

let methods = ["MTN MoMo", "Airtel Money", "eKash", "MoMo Pay", "Bank", "Cash", "Other"]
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

struct Entry: Codable, Identifiable {
  var id = UUID()
  var amount = 0
  var date = Date()
  var method = methods[0], status = statuses[0], direction = directions[0]
  var payee = "", reference = "", purpose = "", notes = ""
  var category: UUID?, child: UUID?
  var receipt: Data?
  var confirmationID: String?
  var importedMessage: Bool?
  var spending: Int { direction == "Expense" && status == "Successful" ? amount : 0 }
  func code(_ pattern: String) -> String? {
    guard Ledger.valid(pattern), amount > 0,
      !pattern.contains("{recipient}")
        || reference.range(of: #"^[0-9]{1,24}$"#, options: .regularExpression) != nil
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
  var motoCategoryID: UUID?
  func name(_ id: UUID?) -> String { groups.first { $0.id == id }?.name ?? "" }
  func options(_ parent: UUID? = nil) -> [Grouping] { groups.filter { $0.parent == parent } }
  static func phoneURL(_ code: String) -> URL? {
    guard code.count <= 182, code == code.clean,
      code.range(of: #"^\*[0-9]+(?:\*[0-9]+)+#$"#, options: .regularExpression) != nil
    else { return nil }
    // The final # is data, never a URL fragment.
    return URL(string: "tel:" + code.dropLast() + "%23")
  }
  static func valid(_ pattern: String) -> Bool {
    pattern.count <= 100 && pattern.contains("{amount}")
      && pattern.range(
        of: #"^\*[0-9]+(?:\*(?:[0-9]+|\{recipient\}|\{amount\}))+#$"#, options: .regularExpression)
        != nil
      && pattern == pattern.clean
  }
  var valid: Bool {
    guard version == 1, Set(groups.map(\.id)).count == groups.count,
      Set(entries.map(\.id)).count == entries.count,
      templates.allSatisfy({ methods.contains($0.key) && Self.valid($0.value) })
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
      guard e.amount > 0, e.amount <= Int.max - total, !e.payee.clean.isEmpty,
        !e.purpose.clean.isEmpty,
        methods.contains(e.method), statuses.contains(e.status), directions.contains(e.direction),
        let c = e.category, roots.contains(c),
        e.child == nil || groups.contains(where: { $0.id == e.child && $0.parent == c }),
        (e.receipt?.count ?? 0) <= 2_000_000,
        abs(e.date.timeIntervalSince1970) < 253_402_300_800
      else { return false }
      total += e.amount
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
    let anchor = period == "Last month" ? cal.date(byAdding: .month, value: -1, to: now)! : now
    let interval = cal.dateInterval(of: period == "This year" ? .year : .month, for: anchor)!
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

// Only the parsed fields survive import. No SMS body, balance or PIN is retained.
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
        #"\b(failed|unsuccessful|revers(?:al|ed)|declined|pending|cancelled|canceled|OTP|PIN|verification code|password|request|not completed)\b"#
      ).isEmpty
    else { return nil }
    // The transfer receipt places its amount before the verb. Match only
    // the transaction portion, ignoring balances and promotional dial codes.
    let transfers = groups(
      #"(?:^|\*S\*)\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s*(?:RWF|FRW)\s+transferred to (.{1,90}?)\s*\(([0-9]{5,15})\) at ([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2})"#
    )
    if let t = transfers.first {
      guard transfers.count == 1, let amount = Int(t[0].replacingOccurrences(of: ",", with: "")),
        amount > 0,
        let date = timestamp(t[3])
      else { return nil }
      var entry = Entry(
        amount: amount, date: date, status: "Draft", payee: t[1].clean, reference: t[2],
        purpose: "M-Money")
      entry.importedMessage = true
      if let fee = groups(#"\bFee:\s*([0-9,]+)\s*(?:RWF|FRW)\b"#).first?.first {
        entry.notes = "Fee: " + fee + " RWF (excluded from amount)"
      }
      return entry
    }
    let value = #"(?:RWF|FRW)?\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.00)?\s*(?:RWF|FRW)?"#
    let action = #"(payment of|paid|sent|transferred|received)"#
    let matches = groups(
      #"\b"# + action + #"\s+"# + value
        + #"\s+(to|from)\s+(.{1,100}?)(?=\s+(?:on|at|has been|was|via|fee|balance|new balance|transaction ID|txid|with|your)\b|[.,;](?: |$)|$)"#
    )
    guard matches.count == 1, let m = matches.first,
      let amount = Int(m[1].replacingOccurrences(of: ",", with: "")), amount > 0,
      !groups(#"(?:\b(?:RWF|FRW)\s*[0-9]|[0-9]\s*(?:RWF|FRW)\b)"#).isEmpty
    else { return nil }
    let received = m[0].lowercased() == "received"
    guard received == (m[2].lowercased() == "from") else { return nil }
    var entry = Entry(amount: amount)
    entry.importedMessage = true
    entry.direction = received ? "Income" : "Expense"
    entry.status = "Draft"
    entry.payee = m[3].clean
    entry.purpose = "M-Money"
    if let parts = groups(#"\b(?:to|from)\s+(.+?)\s+\(?([0-9]{5,15})\)?(?=\s|[.,;]|$)"#).first,
      entry.payee.hasSuffix(parts[1]) || entry.payee.hasSuffix(parts[1] + ")")
    {
      entry.payee = parts[0].clean
      entry.reference = parts[1]
    }
    if m[0].lowercased().hasPrefix("pa") { entry.method = "MoMo Pay" }
    let identifiers = groups(
      #"\b(?:tx\s*id|transaction\s*(?:id|number))\s*[:#-]?\s*([A-Z0-9-]{5,40})\b"#)
    guard identifiers.count <= 1 else { return nil }
    entry.confirmationID = identifiers.first?.first?.uppercased()
    if let stamp = groups(#"\b([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}(?::[0-9]{2})?)\b"#)
      .first?.first
    {
      guard let date = timestamp(stamp) else { return nil }
      entry.date = date
    }
    return entry
  }

  private static func timestamp(_ stamp: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Africa/Kigali")
    formatter.dateFormat = stamp.count == 16 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd HH:mm:ss"
    return formatter.date(from: stamp)
  }
}

extension Entry {
  func repeatsConfirmation(in book: Ledger) -> Bool {
    guard importedMessage == true else { return false }
    return book.entries.contains { other in
      guard other.id != id else { return false }
      if let confirmationID { return other.confirmationID == confirmationID }
      return !reference.isEmpty && other.reference == reference && other.amount == amount
        && other.direction == direction && abs(other.date.timeIntervalSince(date)) < 1
    }
  }
}

extension Ledger {
  var motoMethods: [String] {
    methods.filter { method in
      guard let pattern = templates[method] else { return false }
      return Self.valid(pattern) && pattern.components(separatedBy: "{recipient}").count == 2
        && pattern.components(separatedBy: "{amount}").count == 2
    }
  }

  func motoRide(fare: String, recipient: String, method: String) -> Entry? {
    let number = recipient.clean.replacingOccurrences(of: " ", with: "")
    guard motoMethods.contains(method), let amount = Int(fare), amount > 0,
      fare.allSatisfy({ $0.isNumber }),
      number.range(of: #"^[0-9]{1,24}$"#, options: .regularExpression) != nil
    else { return nil }
    return Entry(
      amount: amount, method: method, payee: "Moto", reference: number, purpose: "Moto ride")
  }

  // Resolve both levels in a copy so a cancelled ride never changes the ledger.
  func startingMoto(_ ride: Entry) -> Ledger? {
    guard !entries.contains(where: { $0.id == ride.id }), ride.status == "Pending",
      let code = ride.code(templates[ride.method] ?? ""), Self.phoneURL(code) != nil,
      motoMethods.contains(ride.method)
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
