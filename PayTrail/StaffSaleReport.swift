import Foundation

struct StaffSaleReport: Identifiable, Equatable {
  var id = UUID()
  var date = Date()
  var customer = "Walk-in"
  var seller = ""
  var payment = "Cash"
  var total = 0
  var items = [ShopSaleItem]()
  var servedBy: String? = nil
  // The legacy format has neither a stable identity nor the actual sale time.
  var reference: String? = nil
  var reportedDate: Date? = nil
  var requiresDateReview = true

  static func parse(_ message: String) -> StaffSaleReport? {
    guard message.count <= 4000 else { return nil }
    let lines = message.components(separatedBy: .newlines).map(\.clean).filter { !$0.isEmpty }
    guard let first = lines.first?.uppercased(), first == "SALE REPORT" || first == "SHOP SALE" else {
      return nil
    }

    var fields = [String: String]()
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let key = String(line[..<colon]).clean.lowercased()
      let value = String(line[line.index(after: colon)...]).clean
      if value.isEmpty && ["date", "reference", "report reference", "report id", "sale reference"].contains(key) {
        return nil
      }
      if !value.isEmpty {
        guard fields[key] == nil || fields[key] == value else { return nil }
        fields[key] = value
      }
    }
    guard let seller = (fields["recorded by"] ?? fields["cashier"] ?? fields["seller"] ?? fields["staff"])?.clean, !seller.isEmpty,
      let itemText = fields["items"],
      let total = parseAmount(fields["total"] ?? ""), total > 0
    else { return nil }

    let parts = itemText.split(whereSeparator: { $0 == ";" || $0 == "|" })
    let items = parts.compactMap { parseItem(String($0).clean) }
    guard !items.isEmpty, items.count == parts.count, items.count <= 50 else { return nil }
    // An optional, stable report reference identifies one sale, not its contents.
    // Never derive identity from identical items or totals: two sales can be identical.
    let references = ["reference", "report reference", "report id", "sale reference"]
      .compactMap { fields[$0] }
    let normalized = references.map { $0.uppercased() }
    guard references.allSatisfy(BusinessBook.validStaffReportReference),
      Set(normalized).count <= 1 else { return nil }
    var reportedDate: Date?
    var requiresDateReview = true
    if let text = fields["date"] {
      guard let parsed = parseDate(text) else { return nil }
      reportedDate = parsed.date
      requiresDateReview = !parsed.includesTime
    }
    return StaffSaleReport(
      date: reportedDate ?? Date(),
      customer: fields["customer"]?.clean.isEmpty == false ? fields["customer"]!.clean : "Walk-in",
      seller: seller,
      payment: fields["payment"]?.clean.isEmpty == false ? fields["payment"]!.clean : "Cash",
      total: total,
      items: items,
      servedBy: fields["served by"]?.clean,
      reference: normalized.first,
      reportedDate: reportedDate,
      requiresDateReview: requiresDateReview
    )
  }

  static func parseDate(_ value: String, timeZone: TimeZone = .current) -> (date: Date, includesTime: Bool)? {
    // The sender writes the shop's local date/time, not the ingestion time.
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.isLenient = false
    for format in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
      formatter.dateFormat = format
      if let date = formatter.date(from: value), formatter.string(from: date) == value {
        return (date, format.contains("HH:mm"))
      }
    }
    return nil
  }

  private static func parseAmount(_ text: String) -> Int? {
    let digits = text.replacingOccurrences(of: ",", with: "")
      .replacingOccurrences(of: " ", with: "")
      .replacingOccurrences(of: "RWF", with: "", options: .caseInsensitive)
      .replacingOccurrences(of: "FRW", with: "", options: .caseInsensitive)
    return Int(digits)
  }

  private static func parseItem(_ text: String) -> ShopSaleItem? {
    // One service may be sent as "Haircut @ 5000"; existing quantity reports still work.
    let singlePattern = #"^([^@]+?)\s*@\s*([0-9,]+)$"#
    if let regex = try? NSRegularExpression(pattern: singlePattern),
      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let nameRange = Range(match.range(at: 1), in: text),
      let priceRange = Range(match.range(at: 2), in: text),
      String(text[nameRange]).range(of: #"\s+[x×]\s+"#, options: [.regularExpression, .caseInsensitive]) == nil,
      let price = parseAmount(String(text[priceRange])), price >= 0 {
      let name = String(text[nameRange]).clean
      if !name.isEmpty { return ShopSaleItem(productName: name, quantity: 1, unitPrice: price) }
    }
    let pattern = #"^(.+?)\s+[x×]\s*([0-9]+(?:\.[0-9]+)?)(?:\s*@\s*([0-9,]+))?$"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let nameRange = Range(match.range(at: 1), in: text),
      let quantityRange = Range(match.range(at: 2), in: text),
      let quantity = Double(text[quantityRange]), quantity > 0, quantity <= 100_000
    else { return nil }
    let price = Range(match.range(at: 3), in: text).flatMap { Int(text[$0].replacingOccurrences(of: ",", with: "")) }
    let name = String(text[nameRange]).clean
    guard !name.isEmpty else { return nil }
    return ShopSaleItem(productName: name, quantity: quantity, unitPrice: price)
  }
}
