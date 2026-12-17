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
  func csv(categories: Bool) -> String {
    func row(_ fields: [String]) -> String {
      fields.map { field in
        let prefix = field.clean.first.map { "=+-@".contains($0) } == true ? "'" : ""
        return "\"" + prefix + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
      }.joined(separator: ",")
    }
    if categories {
      return
        (["ID,Name,Parent ID,Archived"]
        + groups.map {
          row([$0.id.uuidString, $0.name, $0.parent?.uuidString ?? "", String($0.archived)])
        }).joined(separator: "\r\n")
    }
    let iso = ISO8601DateFormatter()
    return
      ([
        "Date,RWF,Direction,Payee,Reference,Purpose,Method,Status,Category,Subcategory,Notes,Source"
      ]
      + entries.map { e in
        row([
          iso.string(from: e.date), String(e.amount), e.direction, e.payee, e.reference, e.purpose,
          e.method, e.status, name(e.category), name(e.child), e.notes,
          "PayTrail-generated record (user entered)",
        ])
      }).joined(separator: "\r\n")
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
