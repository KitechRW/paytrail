import Foundation

var book = Ledger()
let food = book.groups[0].id
let child = Grouping(name: "Lunch", parent: food)
book.groups.append(child)
var item = Entry(
  amount: 3500, method: "MoMo Pay", payee: "Cafe", reference: "001234", purpose: "Lunch",
  category: food, child: child.id
)
book.entries.append(item)
precondition(book.valid && item.spending == 0)
precondition(item.code("*182*{recipient}*{amount}#") == "*182*001234*3500#")
precondition(item.code("*182*{pin}#") == nil && item.status == "Pending")
item.status = "Successful"
precondition(item.spending == 3500)
item.direction = "Transfer"
precondition(item.spending == 0)
var filter = Filters()
filter.query = "cafe"
precondition(filter.select(book.entries, now: item.date).count == 1)
book.replace(book.groups[0], with: book.groups[1].id)
precondition(book.valid && book.entries[0].child == child.id)
let restored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(book))
precondition(restored.valid && restored.name(child.id) == "Lunch")
book.groups.append(Grouping(name: "transport"))
precondition(!book.valid)
book.groups.removeLast()
book.entries[0].child = UUID()
precondition(!book.valid)
let link = Ledger.phoneURL("*182*001234*3500#")
precondition(link?.absoluteString == "tel:*182*001234*3500%23" && link?.fragment == nil)
for invalid in [
  "*182*10#;123", "*182*1%23", "*182*1##", "*182*1#\n", "**21*123#", "https://example.com",
] {
  precondition(Ledger.phoneURL(invalid) == nil)
}
print("Ledger checks passed")
let merchant = MoneyMessage.parse(
  "TxId: 12345678. Your payment of 1,250 RWF to Test Store 001234 has been completed at 2026-12-15 12:30:00. Balance 999 RWF."
)
precondition(merchant?.amount == 1250 && merchant?.payee == "Test Store")
precondition(merchant?.reference == "001234" && merchant?.confirmationID == "12345678")
precondition(merchant?.status == "Successful" && merchant?.spending == 1250)
let incoming = MoneyMessage.parse("You have received RWF 2500 from Jane on 2026-11-30 08:00:00.")
precondition(incoming?.direction == "Income" && incoming?.payee == "Jane")
for invalid in [
  "Payment of 300 RWF to Ada pending", "Reversal of payment of 150 RWF to Shop", "OTP 1234",
  "Your balance is 100 RWF", "Sent 400 RWF to Test. Sent 100 RWF to Test.",
] {
  precondition(MoneyMessage.parse(invalid) == nil)
}
print("Message checks passed")
let transferText =
  "*165*S*800 RWF transferred to Test Person (250700000000) at 2025-01-02 12:00:00 .Fee: 20RWF.Balance: 9999RWF.Dial *123# for offers *EN#"
let transferred = MoneyMessage.parse(transferText)!
precondition(transferred.amount == 800 && transferred.reference == "250700000000")
precondition(transferred.payee == "Test Person" && transferred.status == "Successful")
precondition(transferred.fee == 20 && transferred.notes.isEmpty)
precondition(transferred.date == ISO8601DateFormatter().date(from: "2025-01-02T10:00:00Z"))
let repeated = MoneyMessage.parse(transferText)!
precondition(repeated.repeatsConfirmation(in: Ledger(entries: [transferred])))
precondition(MoneyMessage.parse(transferText + " " + transferText) == nil)
print("Transfer confirmation checks passed")
var rides = Ledger()
precondition(rides.motoMethods.isEmpty)
rides.templates["MoMo Pay"] = "*182*{recipient}*{amount}#"
let ride = rides.motoRide(fare: "800", recipient: "001234", method: "MoMo Pay")!
precondition(ride.code(rides.templates["MoMo Pay"]!) == "*182*001234*800#")
precondition(rides.motoRide(fare: "0", recipient: "001234", method: "MoMo Pay") == nil)
precondition(rides.motoRide(fare: "800", recipient: "01#23", method: "MoMo Pay") == nil)
rides = rides.startingMoto(ride)!
precondition(rides.valid && rides.entries[0].spending == 0 && rides.entries[0].status == "Pending")
precondition(
  rides.name(rides.entries[0].category) == "Transport"
    && rides.name(rides.entries[0].child) == "Moto")
precondition(rides.startingMoto(ride) == nil)
let nextRide = rides.motoRide(fare: "500", recipient: "002345", method: "MoMo Pay")!
precondition(rides.startingMoto(nextRide)?.groups.count == rides.groups.count)
rides.groups[rides.groups.firstIndex(where: { $0.id == rides.motoCategoryID })!].archived = true
precondition(rides.startingMoto(nextRide) == nil)
print("Moto checks passed")

var trips = Ledger()
trips.templates["MTN MoMo"] = "*182*{recipient}*{amount}#"
var taxi = trips.motoRide(fare: "800", recipient: "0700000000", method: "MTN MoMo")!
taxi.date = transferred.date.addingTimeInterval(-50)
trips = trips.startingMoto(taxi)!
let updated = trips.linkingRide(taxi.id, to: transferred)!
precondition(updated.entries.count == 1 && updated.entries[0].id == taxi.id)
precondition(updated.entries[0].payee == "Test Person" && updated.entries[0].expenseFees == 20)
precondition(updated.entries[0].spending == 820 && updated.entries[0].amount == 800)
precondition(
  updated.entries[0].child == trips.motoCategoryID && updated.entries[0].reference == "0700000000")
precondition(
  repeated.repeatsConfirmation(in: updated) && updated.linkingRide(taxi.id, to: transferred) == nil)
let roundTrip = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(updated))
precondition(roundTrip.valid && roundTrip.entries[0].fee == 20)
trips.entries[0].status = "Successful"
precondition(trips.linkingRide(taxi.id, to: transferred)?.entries[0].spending == 820)
trips.entries[0].reference = "0711111111"
precondition(trips.linkingRide(taxi.id, to: transferred) == nil)
trips.entries[0].reference = taxi.reference
trips.entries[0].date = transferred.date.addingTimeInterval(-3600)
precondition(trips.linkingRide(taxi.id, to: transferred) == nil)
trips.entries[0].fee = Int.max
precondition(!trips.valid)
precondition(MoneyMessage.parse("Paid 800 RWF to Shop. Charge: RWF 1,200.")?.fee == 1200)
precondition(
  MoneyMessage.parse(transferText.replacingOccurrences(of: "20RWF", with: "0RWF"))?.fee == 0)
print("Fee and matching checks passed")

let receipt = MoneyMessage.parse(
  "You have received 123 RWF from Test  LTD (*********000) at 2025-01-06 10:23:08 . Balance:456 RWF. FT Id: 11111111111"
)!
precondition(
  receipt.payee == "Test LTD" && receipt.confirmationID == "11111111111"
    && receipt.balance?.amount == 456)
let remittance = MoneyMessage.parse(
  "You have received 200 RWF from Example Limited (*********111) on your mobile money account at 2025-01-05 22:58:58. Message from Test, Example. Your new balance:300 RWF. Financial Transaction Id: 22222222222"
)!
precondition(
  remittance.payee == "Example Limited" && remittance.confirmationID == "22222222222"
    && remittance.balance?.amount == 300)
let shop = MoneyMessage.parse(
  "TxId:33333333333*S*Your payment of 1,100 RWF to TEST LIMITED 000123 was completed at 2025-01-04 17:04:43.  Balance: 1,002 RWF. Fee 0 RWF.*EN#"
)!
precondition(shop.balance?.amount == 1002 && shop.reference == "000123" && shop.fee == 0)
let partner = MoneyMessage.parse(
  "*164*S*Y'ello, A transaction of 900 RWF by Example Ltd  was completed at 2025-01-04 16:14:41. Balance:2102 RWF. Fee  0 RWF. FT Id: 44444444444. ET  Id: T2-abcdef.*EN#"
)!
precondition(
  partner.direction == "Expense" && partner.balance?.amount == 2102
    && partner.confirmationID == "44444444444")
let bankText =
  "TRANSFER - EKASH Beneficiary: Test Person Credited account: 0700000000 Debited account: 000000000000 Amount:RWF 900.00 Transaction Charge:RWF 20 Event #:FTCMTEST001 Status: COMPLETED Date: 2025-01-04 16:14:03.632 Channel:MOBILE Available Balance:RWF 2,500 For enquiry call BK:000"
let bankEntry = MoneyMessage.parse(bankText)!
precondition(
  bankEntry.fee == 20 && bankEntry.amount == 900 && bankEntry.balance?.amount == 2500
    && bankEntry.reference == "0700000000" && bankEntry.funding == .bk)
let ownMomoText =
  "You have received 25000 RWF from FRIDOLIN NIYONSABA (*********915) on your mobile money account at 2026-12-29 09:20:13. Message from Sender:FRIDOLIN NIYONSABA,AcctId:XXXXXXXXX361,FSP:Bank of Kigali. Your new balance:27498 RWF. Financial Transaction Id: 32955831616"
let ownBKText =
  "TRANSFER - EKASH Beneficiary: Fridolin NIYONSABA Credited account: 0788232369 Debited account: 100086336361 Amount:RWF 25000.00 Transaction Charge:RWF 20 Event #:FTCM27363EIGKCG4N Status: COMPLETED Date: 2026-12-29 09:20:12.566 Channel:MOBILE Available Balance:RWF 5,000 For enquiry call BK:250788143000/4455"
let ownMomo = MoneyMessage.parse(ownMomoText)!
let ownBK = MoneyMessage.parse(ownBKText)!
precondition(ownMomo.sourceInstitution == BalanceSource.bk.rawValue
  && ownMomo.counterpartySuffix == "361" && ownMomo.balance?.amount == 27498)
precondition(ownBK.accountSuffix == "6361" && ownBK.balance?.amount == 5000)
for pair in [[ownMomo, ownBK], [ownBK, ownMomo]] {
  let merged = SMSBatch(Ledger(), pair).ledger
  precondition(merged.valid && merged.entries.count == 2)
  let sent = merged.entries.first { $0.institution == .bk }!
  let received = merged.entries.first { $0.institution == .momo }!
  precondition(sent.direction == "Transfer" && sent.spending == 20
    && sent.paymentTitle == "Bank of Kigali → MTN MoMo")
  precondition(received.direction == "Transfer in" && received.originalPayment == sent.id)
  precondition(merged.entries.map(\.netSpending).reduce(0, +) == 20)
  precondition(merged.latestBalance(.momo)?.amount == 27498
    && merged.latestBalance(.bk)?.amount == 5000)
  precondition(Filters(period: "All time").select(merged.trackedEntries).count == 1)
  precondition(Filters(period: "All time", account: BalanceSource.momo.rawValue)
    .select(merged.trackedEntries).count == 1)
  precondition(SMSBatch(merged, pair).duplicates == 2)
}
let unrelatedMomo = MoneyMessage.parse(ownMomoText.replacingOccurrences(
  of: "AcctId:XXXXXXXXX361", with: "AcctId:XXXXXXXXX999"))!
let unrelated = SMSBatch(Ledger(), [ownBK, unrelatedMomo]).ledger
precondition(unrelated.entries.first { $0.institution == .bk }?.direction == "Expense")
precondition(unrelated.entries.first { $0.institution == .momo }?.direction == "Income")
var oldPair = Ledger()
var oldMomo = ownMomo
oldMomo.sourceInstitution = nil
oldMomo.counterpartySuffix = nil
oldPair.entries = [ownBK, oldMomo]
for i in oldPair.entries.indices { oldPair.entries[i].category = oldPair.groups[0].id }
precondition(SMSBatch(oldPair, []).ledger.entries.first { $0.institution == .momo }?.direction == "Transfer in")
print("BK to MoMo statement pairing passed")
precondition(
  MoneyMessage.parse(bankText.replacingOccurrences(of: "COMPLETED", with: "FAILED"))?.status
    == "Failed")
let domestic = MoneyMessage.parse(
  "TRANSFER - Bank of Kigali Credited account: 000000000000001  Debited account: 000000000000  Amount: RWF 1,200,000 Transaction Charge: RWF 0 Event #: FTCMTEST002  Status: COMPLETED Date: 1/3/25, 3:22 PM  Channel:MOBILE Available Balance:  RWF 48,000 For enquiry call BK: 000"
)!
precondition(
  domestic.amount == 1_200_000
    && domestic.date == ISO8601DateFormatter().date(from: "2025-01-03T13:22:00Z"))
var statements = Ledger(entries: [receipt, bankEntry, remittance, shop, partner, domestic])
precondition(statements.entries.allSatisfy { $0.status == "Successful" })
precondition(
  statements.latestBalance(.bk)?.amount == 2500 && statements.latestBalance(.momo)?.amount == 456)
precondition(roundTrip.latestBalance(.momo)?.amount == 9999)
print("Balance checks passed")
let decline = MoneyMessage.parse(
  "Your payment of 300 RWF to Test Store 000123 was declined at 2025-01-03 12:30:00. Balance: 700 RWF."
)!
precondition(decline.status == "Failed" && decline.spending == 0)
precondition(Ledger(entries: [decline]).latestBalance(.momo) == nil)
precondition(MoneyMessage.parse("Payment of 300 RWF to Ada failed")?.status == "Failed")
precondition(MoneyMessage.parse("Payment of 300 RWF to Ada") == nil)
var pendingBook = Ledger()
pendingBook.templates["MoMo Pay"] = "*182*{recipient}*{amount}#"
var attempt = pendingBook.motoRide(fare: "300", recipient: "000123", method: "MoMo Pay")!
attempt.date = decline.date
pendingBook = pendingBook.startingMoto(attempt)!
precondition(pendingBook.linkingRide(attempt.id, to: decline)?.entries.first?.status == "Failed")
pendingBook.entries[0].status = "Successful"
precondition(pendingBook.linkingRide(attempt.id, to: decline) == nil)
print("SMS outcome checks passed")
precondition(methods == ["eKash", "MoMo Pay", "MTN MoMo"])
precondition(domestic.reference == "000000000000001" && domestic.method == "Bank")
precondition(recipientNumber("+250 700 000 000", method: "MTN MoMo") == "0700000000")
precondition(recipientNumber("001234", method: "MoMo Pay") == "001234")
precondition(recipientNumber("123", method: "MoMo Pay") == nil)
for invalid in ["", "07", "07888*1234", "*********123", "001234", "2507123456789"] {
  precondition(recipientNumber(invalid, method: "MTN MoMo") == nil)
}
var routes = Ledger()
routes.templates["Cash"] = "*182*{amount}#"
routes.templates["eKash"] = "*182*{recipient}*{amount}#"
precondition(routes.valid && routes.motoMethods.isEmpty)
let bkKey = paymentRoute("eKash", .bk)
let momoKey = paymentRoute("eKash", .momo)
routes.templates[bkKey] = "*334*{recipient}*{amount}#"
routes.templates[momoKey] = "*182*{recipient}*{amount}#"
routes.templates["MTN MoMo"] = "*334*{recipient}*{amount}#"
precondition(routes.valid && routes.motoMethods == [momoKey])
precondition(routes.motoRide(fare: "900", recipient: "0700000000", method: bkKey) == nil)
precondition(bankEntry.code(routes.templates[momoKey]!) == nil)
precondition(Ledger.phoneURL("*334*0700000000*900#") == nil)
let momoRide = routes.motoRide(fare: "900", recipient: "0700000000", method: momoKey)!
precondition(
  momoRide.funding == .momo && momoRide.code(routes.templates[momoKey]!) == "*182*0700000000*900#")
precondition(!bankEntry.matchesRide(momoRide, categoryID: nil))
precondition(momoRide.code(routes.templates[bkKey]!) == nil)
let restoredRoutes = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(routes))
precondition(restoredRoutes.valid && restoredRoutes.motoMethods == [momoKey])
print("Recipient and funding checks passed")

let monday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14))!
var first = item
first.direction = "Expense"
first.date = monday
var sunday = first
sunday.id = UUID()
sunday.date = monday.addingTimeInterval(-1)
let daily = Filters()
precondition(daily.period == "Today")
let weekly = Filters(period: "This week")
let sample = [first, sunday]
precondition(Filters(period: "This month").select(sample, now: monday).count == 2)
precondition(daily.select(sample, now: monday).count == 1)
precondition(weekly.select(sample, now: monday).first?.id == first.id)
precondition(Filters(period: "Last week").select(sample, now: monday).first?.id == sunday.id)
precondition(Filters(period: "Yesterday").select(sample, now: monday).first?.id == sunday.id)
precondition(daily.trend(sample, now: monday).1.count == 24)
let points = weekly.trend(sample, now: monday).1
precondition(points.count == 7 && points.map(\.amount).reduce(0, +) == first.spending)
var shortcuts = Ledger()
let custom = NamedTemplate(
  name: "Shop", route: "MoMo Pay", pattern: "*182*8*1*{recipient}*{amount}#")
shortcuts.extraTemplates = [custom]
precondition(shortcuts.valid)
var purchase = shortcuts.motoRide(
  fare: "1100", recipient: "000123", method: custom.route, templateKey: custom.key)!
purchase.quick = true
purchase.date = shop.date
purchase.purpose = "Lunch"
shortcuts = shortcuts.startingQuick(purchase)!
precondition(shortcuts.favorites.isEmpty)
shortcuts = shortcuts.linkingRide(purchase.id, to: shop)!
precondition(shortcuts.entries.count == 1 && shortcuts.favorites.first?.payee == shop.payee)
var repeatShop = shortcuts.entries[0]
repeatShop.id = UUID()
repeatShop.confirmationID = nil
shortcuts.entries.append(repeatShop)
var secondShop = repeatShop
secondShop.id = UUID()
secondShop.reference = "000124"
shortcuts.entries.append(secondShop)
precondition(
  shortcuts.favorites.count == 1 && shortcuts.actionName(shortcuts.favorites[0]) == "Other")
secondShop.id = UUID()
secondShop.purpose = "Dinner"
shortcuts.entries.append(secondShop)
precondition(shortcuts.favorites.count == 2 && shortcuts.favorites.first?.purpose == "Lunch")
precondition(shortcuts.quickTiles.count == 1 && Ledger().quickTiles.isEmpty)
precondition(secondShop.shortcutKey != repeatShop.shortcutKey)
precondition(updated.actionName(updated.entries[0]) == "Moto")
shortcuts.pins = [secondShop.shortcutKey!]
let savedShortcuts = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(shortcuts))
precondition(savedShortcuts.valid && savedShortcuts.favorites.first?.purpose == "Dinner")
shortcuts.extraTemplates = []
precondition(shortcuts.valid && shortcuts.favorites.isEmpty)
shortcuts.extraTemplates = [NamedTemplate(name: "Invalid", route: bkKey, pattern: custom.pattern)]
precondition(!shortcuts.valid)
print("Period, chart, Quick Pay and template checks passed")

var presets = savedShortcuts
presets.pins = nil
let alternate = NamedTemplate(
  name: "Market", route: custom.route, pattern: "*182*8*2*{recipient}*{amount}#")
presets.extraTemplates = [custom, alternate]
var lunch = repeatShop
lunch.payee = "Sample name"
lunch.reference = "000987"
presets.toggleAction(lunch)
var altLunch = lunch
altLunch.templateKey = alternate.key
presets.toggleAction(altLunch)
precondition(presets.savedActions?.count == 2 && presets.pins?.count == 2)
presets.entries = []
let presetData = try JSONEncoder().encode(presets)
let presetJSON = String(decoding: presetData, as: UTF8.self)
precondition(!presetJSON.contains("000987") && !presetJSON.contains("Sample name"))
var decodedPins = try JSONDecoder().decode(Ledger.self, from: presetData)
precondition(decodedPins.valid && decodedPins.favorites.count == 2)
precondition(
  decodedPins.favorites.allSatisfy {
    $0.reference.isEmpty && $0.amount == 0 && $0.category == lunch.category && $0.purpose == "Lunch"
  })
decodedPins.toggleAction(lunch)
precondition(
  decodedPins.favorites.count == 1 && decodedPins.favorites.first?.templateKey == alternate.key)
print("Quick Pay preset checks passed")

let eqText =
  "1600.00 RWF has been successfully sent to EXAMPLE SHOP LTD 2*******1111 . Ref. TESTA001 on 16/11/2025 at 19:04 CAT. Balance: RWF 780.00 Charges  RWF 20.00, SMS alert charge RWF 4.00 Customer care: +250700000000"
let eqOut = MoneyMessage.parse(eqText)!
precondition(
  eqOut.status == "Successful" && eqOut.spending == 1624 && eqOut.fee == 24 && eqOut.smsFee == 4)
precondition(
  eqOut.accountSuffix == nil && eqOut.counterpartySuffix == "1111" && eqOut.reference.isEmpty)
precondition(eqOut.date == ISO8601DateFormatter().date(from: "2025-11-16T17:04:00Z"))
let eqIn = MoneyMessage.parse(
  "You have received 11000.00 RWF from SAMPLE COMPANY LTD 2********2222 to your Equity account 3********3333. Ref. TESTB001 on 12 Nov 2025 at 18:24 CAT"
)!
precondition(
  eqIn.direction == "Income" && eqIn.accountSuffix == "3333" && eqIn.balance == nil
    && eqIn.counterpartySuffix == "2222")
let eqCashText =
  "You have just received RWF 1500.00 0000000000001, REF  TESTC001 09 Nov 2025 on eKash. Your new balance is RWF 3456.69"
let eqCash = MoneyMessage.parse(eqCashText)!
precondition(
  eqCash.balance?.display == "3,456.69 RWF" && eqCash.balance?.dayOnly == true
    && eqCash.accountSuffix == nil && eqCash.smsOnly)
let eqOther = MoneyMessage.parse(
  eqCashText.replacingOccurrences(of: "TESTC001", with: "TESTC002").replacingOccurrences(
    of: "3456.69", with: "1000.00"))!
var equities = Ledger(entries: [eqOther, eqCash])
precondition(equities.snapshots("Equity Bank").count == 2)
equities.entries.append(eqOut)
precondition(
  equities.snapshots("Equity Bank").first?.amount == 780
    && equities.snapshots("Equity Bank").count == 1)
precondition(MoneyMessage.parse(eqText)!.repeatsConfirmation(in: equities))
let ownEquityText =
  "25020.00 RWF has been successfully sent to FRIDOLIN NIYONSABA 1*******6361 . Ref. X832A2107AB6C on 30/12/2026 at 16:25 CAT. Balance: RWF 5246.00 Charges  RWF 20.00, SMS alert charge RWF 4.00 Customer care: +250788190000"
let ownEquitySent = MoneyMessage.parse(ownEquityText)!
var trackedBK = Ledger()
trackedBK.trackedSuffixes = [BalanceSource.bk.rawValue: "6361"]
let ownTransferBatch = SMSBatch(trackedBK, [ownEquitySent])
precondition(ownTransferBatch.ledger.valid)
let ownDebit = ownTransferBatch.ledger.entries.first { $0.institution == .equity }!
let ownCredit = ownTransferBatch.ledger.entries.first { $0.institution == .bk }!
precondition(ownDebit.direction == "Transfer" && ownDebit.spending == 24)
precondition(ownCredit.direction == "Transfer in" && ownCredit.amount == 25020
  && ownCredit.accountSuffix == "6361" && ownCredit.originalPayment == ownDebit.id)
precondition(SMSBatch(ownTransferBatch.ledger, [ownEquitySent]).ledger.entries.count == 2)
var otherBK = Ledger()
otherBK.trackedSuffixes = [BalanceSource.bk.rawValue: "1111"]
precondition(SMSBatch(otherBK, [ownEquitySent]).ledger.entries.count == 1)
var earlierOwn = ownDebit
earlierOwn.direction = "Expense"
var earlierBook = Ledger()
earlierBook.trackedSuffixes = [BalanceSource.bk.rawValue: "6361"]
earlierBook.entries = [earlierOwn]
let backfilled = SMSBatch(earlierBook, []).ledger
precondition(backfilled.entries.count == 2 && backfilled.entries[0].direction == "Transfer")
print("Equity transfers to tracked BK accounts passed")
equities.entries[0].accountSuffix = "4444"
equities.entries[1].accountSuffix = "3333"
equities.entries.append(eqIn)
for i in equities.entries.indices { equities.entries[i].category = equities.groups[0].id }
let eqRestore = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(equities))
precondition(
  eqRestore.valid && eqRestore.needsSelection(.equity) && eqRestore.latestBalance(.equity) == nil)
precondition(
  Filters(period: "All time", account: eqIn.accountLabel).select(eqRestore.entries).count == 2)
precondition(MoneyMessage.parse(eqText.replacingOccurrences(of: "20.00", with: "20.20")) == nil)
precondition(
  MoneyMessage.parse(eqText.replacingOccurrences(of: "successfully", with: "unsuccessfully")) == nil
)
print("Equity and account checks passed")
precondition(eqRestore.reportedTotal == nil)
equities.entries[2].accountSuffix = "5555"
precondition(equities.reportedTotal == nil)
equities.trackedSuffixes = ["Equity Bank": "3333"]
precondition(equities.latestBalance(.equity)?.cents == 69 && equities.trackedEntries.count == 2)
precondition(!equities.accepts(equities.entries[0]) && equities.accepts(eqIn))
let personal = Ledger(entries: [eqIn, eqOut, bankEntry, receipt])
precondition(personal.balanceLabels.count == 3 && personal.accountLabels.count == 3)
precondition(personal.latestBalance(.equity)?.amount == 780)
precondition(personal.reportedTotal == 3736)
precondition(personal.trackedEntries.count == 4 && personal.accepts(eqOut))
precondition(
  Filters(period: "All time", account: "Equity Bank").select(personal.trackedEntries).count == 2)
var different = eqIn
different.accountSuffix = "9876"
precondition(!personal.accepts(different))
let accountRestore = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(equities))
precondition(accountRestore.valid && accountRestore.trackedSuffix(.equity) == "3333")
print("Personal account checks passed")

let transportSMS =
  "*164*S*Y'ello, A transaction of 750 RWF by Yego Innovision Ltd was completed at 2025-02-05 09:10:11. Balance:1200 RWF. Fee 0 RWF. FT Id: 55555555555. ET Id: T2-demo123-789.*EN#"
let transportPayment = MoneyMessage.parse(transportSMS)!
precondition(transportPayment.direction == "Expense" && transportPayment.spending == 750)
precondition(
  transportPayment.confirmationID == "55555555555"
    && transportPayment.externalID == "T2-demo123-789")
precondition(transportPayment.merchantCode == nil && transportPayment.reference.isEmpty)
precondition(partner.externalID == "T2-abcdef" && partner.direction == "Expense")
let coded = MoneyMessage.parse(
  "TxId:99999999*S*Your payment of 350 RWF to Sample Shop MoMo code: 001002 was completed at 2025-01-05 08:00:00. Ref: INV-001. Balance: 700 RWF. Fee 0 RWF.*EN#"
)!
precondition(
  coded.merchantCode == "001002" && coded.payee == "Sample Shop"
    && coded.paymentReference == "INV-001")
precondition(shop.merchantCode == "000123" && transferred.merchantCode == nil)
let identifiersBook = [transportPayment, coded]
for query in ["T2-demo", "55555555555", "001002", "INV-001"] {
  precondition(Filters(period: "All time", query: query).select(identifiersBook).count == 1)
}
var oldPayment = transportPayment
oldPayment.externalID = nil
oldPayment.direction = "Transfer"
let enriched = Ledger(entries: [oldPayment]).enrichedReceipt(transportPayment)!
precondition(
  enriched.id == oldPayment.id && enriched.externalID == transportPayment.externalID
    && enriched.direction == "Transfer")
precondition(Ledger(entries: [enriched]).enrichedReceipt(transportPayment) == nil)
let referenceBackup = try JSONDecoder().decode(
  [Entry].self, from: JSONEncoder().encode(identifiersBook))
precondition(
  referenceBackup[0].externalID == transportPayment.externalID
    && referenceBackup[1].paymentReference == "INV-001")
print("Receipt reference checks passed")
for merchantName in ["Example Pharmacy", "Market 42", "Test Payments Ltd"] {
  let sample = transportSMS.replacingOccurrences(of: "Yego Innovision Ltd", with: merchantName)
    .replacingOccurrences(of: "Fee 0", with: "Fee 15")
  let popup = MoneyMessage.parse(sample)!
  precondition(popup.method == "MoMo Pay" && popup.direction == "Expense" && popup.spending == 765)
  precondition(
    popup.payee == merchantName && popup.purpose != "Transport" && popup.reference.isEmpty)
  let plain = sample.replacingOccurrences(of: "*164*S*", with: "")
  precondition(MoneyMessage.parse(plain)?.direction == "Transfer")
  precondition(
    MoneyMessage.parse(sample.replacingOccurrences(of: "was completed", with: "is pending")) == nil)
}
var legacyPopup = partner
legacyPopup.method = "MTN MoMo"
legacyPopup.direction = "Transfer"
legacyPopup.popupPayment = nil
let corrected = Ledger(entries: [legacyPopup]).enrichedReceipt(partner)!
precondition(
  corrected.id == legacyPopup.id && corrected.spending == 900 && corrected.method == "MoMo Pay")
precondition(Ledger(entries: [corrected]).enrichedReceipt(partner) == nil)
print("Popup expense checks passed")

var bkBook = Ledger()
precondition(bkBook.quickChoices.contains { $0.route == bkKey })
precondition(bkBook.bkTransfer(amount: "0", recipient: "0700000000") == nil)
precondition(bkBook.bkTransfer(amount: "900", recipient: "*123#") == nil)
var bkPending = bkBook.bkTransfer(amount: "900", recipient: "0700000000")!
bkPending.date = bankEntry.date
bkPending.category = bkBook.groups.first!.id
precondition(bkPending.launchCode("ignored") == "*334#")
precondition(Ledger.phoneURL("*334#")?.absoluteString == "tel:*334%23")
precondition(Ledger.phoneURL("*334*1234*2*4*0700000000*1*900#") == nil)
bkBook = bkBook.startingQuick(bkPending)!
bkBook = bkBook.linkingRide(bkPending.id, to: bankEntry)!
precondition(bkBook.entries.count == 1 && bkBook.entries[0].fee == 20)
precondition(bkBook.latestBalance(.bk)?.amount == 2500 && bkBook.entries[0].spending == 920)
bkBook.toggleAction(bkBook.entries[0])
precondition(bkBook.savedActions?.first?.entry.route == bkKey)
print("BK eKash menu and reconciliation checks passed")

let testBKPin = "0387"
precondition(bkPending.bkPaymentURL(pin: testBKPin)?.absoluteString ==
  "tel:*334*0387*2*4*0700000000*1*900%23")
for invalid in ["", "123", "1234567", "12*4", "123#", "１２３４", "1234\n"] {
  precondition(bkPending.bkPaymentURL(pin: invalid) == nil)
}
precondition(momoRide.bkPaymentURL(pin: testBKPin) == nil)
precondition(bkBook.entries[0].bkPaymentURL(pin: testBKPin) == nil)
var invalidBK = bkPending
invalidBK.reference = "0700000000*1"
precondition(invalidBK.bkPaymentURL(pin: testBKPin) == nil)
let dialBackup = try JSONEncoder().encode(bkBook)
precondition(!String(decoding: dialBackup, as: UTF8.self).contains("*334*0387*"))
print("BK shortcut checks passed")

let ussdReceipt =
  "TRANSFER - EKASH Beneficiary: Sample Recipient Credited account: 0700000000 Debited account: 000000001234 Amount:RWF 1000.00 Transaction Charge:RWF 20 Event #:FTCMTEST002 Status: COMPLETED Date: 2026-12-19 22:15:18.819 Channel:USSD Available Balance:RWF 19,154 For enquiry call BK:000/000"
guard let ussdEntry = MoneyMessage.parse(ussdReceipt) else { fatalError("BK USSD parse failed") }
precondition(ussdEntry.status == "Successful" && ussdEntry.route == bkKey)
precondition(ussdEntry.payee == "Sample Recipient" && ussdEntry.confirmationID == "FTCMTEST002")
precondition(ussdEntry.amount == 1000 && ussdEntry.fee == 20 && ussdEntry.accountSuffix == "1234")
var ussdPending = bkPending
ussdPending.amount = 1000
ussdPending.date = ussdEntry.date.addingTimeInterval(-30)
let ussdBook = Ledger().startingQuick(ussdPending)!.linkingRide(ussdPending.id, to: ussdEntry)!
precondition(ussdBook.entries.count == 1 && ussdBook.entries[0].status == "Successful")
precondition(ussdBook.latestBalance(.bk)?.amount == 19154 && ussdEntry.repeatsConfirmation(in: ussdBook))
precondition(MoneyMessage.parse(ussdReceipt.replacingOccurrences(of: "USSD", with: "UNKNOWN")) == nil)
print("BK USSD receipt and pending transfer checks passed")

var providers = Ledger()
providers.templates[momoKey] = "*182*1*{recipient}*{amount}#"
providers.templates[bkKey] = bkMenu
let namedBK = NamedTemplate(name: "BK direct", route: bkKey, pattern: bkShortcut)
providers.extraTemplates = [namedBK]
precondition(providers.valid && providers.motoMethods == [momoKey])
precondition(!Ledger.verifiedTemplate(bkShortcut, route: momoKey))
precondition(!Ledger.verifiedTemplate("*182*1*{recipient}*{amount}#", route: bkKey))
precondition(!Ledger.verifiedTemplate("*334*1234*2*4*{eKashID}*1*{amount}#", route: bkKey))
let restoredProviders = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(providers))
precondition(restoredProviders.pattern(for: bkPending) == bkMenu)
var presetBook = restoredProviders.preparingMoto()!
precondition(providers.motoCategoryID == nil && providers.entries.isEmpty)
var bkFare = bkPending
bkFare.templateKey = namedBK.key
bkFare.child = presetBook.motoCategoryID
bkFare.category = presetBook.groups.first { $0.id == bkFare.child }!.parent
bkFare.purpose = "Moto ride"
precondition(presetBook.pattern(for: bkFare) == bkShortcut)
presetBook = presetBook.startingQuick(bkFare)!
precondition(presetBook.entries.first?.direction == "Expense")
precondition(presetBook.linkingRide(bkFare.id, to: bankEntry)?.entries.first?.spending == 920)
print("Provider templates, backup and Moto preset checks passed")

// A custom name must not mask the phone-only method in Quick Pay.
var customBook = Ledger()
let customBank = NamedTemplate(name: "eKash", route: "MTN MoMo", pattern: "*182*9*{recipient}*{amount}#")
customBook.extraTemplates = [customBank]
let sampleAccount = "100000000001"
precondition(customBank.pickerTitle != momoKey && customBank.canCorrectToEKash(sampleAccount))
precondition(!customBank.canCorrectToEKash("0700000000"))
precondition(!customBank.canCorrectToEKash("1234*10#"))
precondition(customBook.motoRide(fare: "1000", recipient: sampleAccount, method: customBank.route, templateKey: customBank.key) == nil)
let correctedBook = customBook.correctingEKashTemplate(customBank.id)!
let correctedTemplate = correctedBook.quickChoices.first { $0.key == customBank.key }!
precondition(correctedTemplate.route == momoKey && correctedTemplate.pattern == customBank.pattern)
var paymentToBank = correctedBook.motoRide(fare: "1000", recipient: sampleAccount, method: correctedTemplate.route, templateKey: correctedTemplate.key)!
paymentToBank.quick = true
paymentToBank.category = correctedBook.groups.first!.id
let dialBank = paymentToBank.launchCode(correctedBook.pattern(for: paymentToBank))!
precondition(dialBank == "*182*9*100000000001*1000#" && Ledger.phoneURL(dialBank) != nil)
precondition(correctedBook.startingQuick(paymentToBank)?.entries.first?.funding == .momo)
print("Custom eKash account and USSD preview checks passed")

var networks = providers
networks.extraTemplates = [namedBK, correctedTemplate]
precondition(networks.templatesForPayment(momoKey).map(\.key) == [momoKey, customBank.key])
precondition(networks.templatesForPayment(bkKey).map(\.key) == [bkKey, namedBK.key])
precondition(networks.templatesForPayment("MTN MoMo").isEmpty)
for source in [BalanceSource.bk, .momo] {
  let route = paymentRoute("eKash", source)
  precondition(paymentMethod(for: route) == "eKash")
  for number in ["0012", "00012345", "0700000000", "+250700000000", sampleAccount, "000000000000001"] {
    var transfer = (source == .bk ? networks.bkTransfer(amount: "1000", recipient: number)
      : networks.motoRide(fare: "1000", recipient: number, method: route))!
    transfer.quick = true
    transfer.category = networks.groups.first!.id
    transfer.purpose = "Refund"
    transfer.status = "Successful"
    precondition(transfer.reference == recipientNumber(number, method: "eKash"))
    precondition(transfer.funding == source && transfer.route == route)
    var pinsBook = networks
    pinsBook.toggleAction(transfer)
    let decoded = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(pinsBook))
    precondition(decoded.favorites.first?.route == route)
  }
}
print("eKash funding, template filtering and pin restore checks passed")

let outgoingEKash = "TransactionId: 12345678901 Your payment of 1000 RWF to SAMPLE PERSON at BANK OF KIGALI with token and ET Id:  SUCCESSFUL at 2026-12-20T08:20:20.807+02:00.Fee: 20 RWF. Balance 12352 RWF."
let outgoingReceipt = MoneyMessage.parse(outgoingEKash)!
precondition(outgoingReceipt.unnumberedEKashReceipt && outgoingReceipt.externalID == nil)
precondition(outgoingReceipt.status == "Successful" && outgoingReceipt.direction == "Expense")
precondition(outgoingReceipt.route == momoKey && outgoingReceipt.confirmationID == "12345678901")
precondition(outgoingReceipt.payee == "SAMPLE PERSON" && outgoingReceipt.destinationInstitution == "BANK OF KIGALI")
precondition(outgoingReceipt.amount == 1000 && outgoingReceipt.fee == 20 && outgoingReceipt.cost == 1020)
precondition(outgoingReceipt.balance?.source == .momo && outgoingReceipt.balance?.amount == 12352)
precondition(Int(outgoingReceipt.date.timeIntervalSince1970) == Int(ISO8601DateFormatter().date(from: "2026-12-20T06:20:20Z")!.timeIntervalSince1970))
let otherBank = outgoingEKash.replacingOccurrences(of: "BANK OF KIGALI", with: "EXAMPLE BANK")
  .replacingOccurrences(of: "  SUCCESSFUL", with: " TEST-001 SUCCESSFUL")
let otherReceipt = MoneyMessage.parse(otherBank)!
precondition(otherReceipt.destinationInstitution == "EXAMPLE BANK" && otherReceipt.externalID == "TEST-001")
precondition(MoneyMessage.parse(outgoingEKash.replacingOccurrences(of: "SUCCESSFUL", with: "FAILED"))?.status == "Failed")
precondition(MoneyMessage.parse(outgoingEKash.replacingOccurrences(of: "SUCCESSFUL", with: "PENDING")) == nil)
var candidate = paymentToBank
candidate.date = outgoingReceipt.date.addingTimeInterval(-40)
let linkedBook = correctedBook.startingQuick(candidate)!.linkingRide(candidate.id, to: outgoingReceipt)!
precondition(linkedBook.entries.count == 1 && linkedBook.entries[0].reference == sampleAccount)
precondition(linkedBook.entries[0].destinationInstitution == "BANK OF KIGALI")
precondition(linkedBook.latestBalance(.bk) == nil && linkedBook.latestBalance(.momo)?.amount == 12352)
precondition(outgoingReceipt.repeatsConfirmation(in: linkedBook))
candidate.funding = .bk
precondition(!outgoingReceipt.matchesRide(candidate, categoryID: nil))
candidate.funding = .momo
candidate.date = outgoingReceipt.date.addingTimeInterval(-1900)
precondition(!outgoingReceipt.matchesRide(candidate, categoryID: nil))
print("MoMo eKash bank receipts and reviewed linking passed")

for code in ["0012", "01234", "001234", "0123456", "00123456"] {
  let payment = rides.motoRide(fare: "800", recipient: code, method: "MoMo Pay")!
  precondition(payment.code(rides.templates["MoMo Pay"]!) == "*182*\(code)*800#")
  for label in ["", "MoMo code: "] {
    let sms = MoneyMessage.parse("Your payment of 350 RWF to Sample Shop \(label)\(code) was completed at 2025-01-05 08:00:00. Balance: 700 RWF. Fee 0 RWF.")!
    precondition(sms.merchantCode == code && sms.payee == "Sample Shop")
  }
}
precondition(recipientNumber("123456789", method: "MoMo Pay") == nil)
let selectedExpenses = Filters(period: "All time", method: "MoMo Pay", query: "001002")
  .select([merchant!, coded])
precondition(selectedExpenses.map(\.spending).reduce(0, +) == 350)
print("Filtered spending and merchant code checks passed")

let channels = [partner, coded]
precondition(Filters(period: "All time", method: popupMethod).select(channels).map(\.id) == [partner.id])
precondition(Filters(period: "All time", method: "MoMo Pay").select(channels).map(\.id) == [coded.id])
precondition(partner.shortcutKey == nil && coded.paymentTitle == "MoMo Code")
var fromBank = Entry(method: "eKash")
fromBank.funding = .bk
var fromWallet = Entry(method: "eKash")
fromWallet.funding = .momo
var bySource = Filters(period: "All time", method: "eKash")
for payment in [fromBank, fromWallet] {
  bySource.selectAccount(payment.institution!.rawValue)
  precondition(bySource.select([fromBank, fromWallet]).map(\.id) == [payment.id])
}
bySource.selectAccount("Equity Bank")
precondition(bySource.method.isEmpty && bySource.availableMethods == ["Bank"])
print("Payment channel and eKash source checks passed")

precondition(RecipientMatch("0012")?.routes == ["MoMo Pay", momoKey, bkKey])
precondition(RecipientMatch("00123456")?.number == "00123456")
precondition(RecipientMatch("+250 700 000 000")?.routes == ["MTN MoMo", momoKey, bkKey])
precondition(RecipientMatch("250700000000")?.number == "0700000000")
precondition(RecipientMatch(sampleAccount)?.routes == [momoKey, bkKey])
precondition(RecipientMatch("000000000000001")?.number == "000000000000001")
for bad in ["", "0000", "123", "*182*8*1#", "07******00", "12345678901"] {
  precondition(RecipientMatch(bad) == nil)
}
print("Recipient recognition checks passed")

for code in ["0012", "00123", "001234", "0012345", "00123456"] {
  let bk = networks.bkTransfer(amount: "900", recipient: code)!
  precondition(bk.bkPaymentURL(pin: testBKPin)?.absoluteString.contains("*4*\(code)*1*900") == true)
  let mt = networks.motoRide(fare: "900", recipient: code, method: momoKey)!
  precondition(mt.code(networks.pattern(for: mt)) == "*182*1*\(code)*900#")
  precondition(!customBank.canCorrectToEKash(code))
}
print("eKash code checks passed for both sources")

let tileBook = try JSONDecoder().decode(Ledger.self, from: presetData)
precondition(tileBook.favorites.count == 2)
precondition(Set(tileBook.quickTiles.map { tileBook.actionName($0).lowercased() }).count == tileBook.quickTiles.count)
print("Quick shortcut checks passed")

var defaultsBook = networks
precondition(defaultsBook.defaultTemplate(momoKey)?.key == momoKey)
defaultsBook.prefer(correctedTemplate)
defaultsBook.prefer(namedBK)
let defaultsRestore = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(defaultsBook))
precondition(defaultsRestore.valid)
precondition(defaultsRestore.quickChoice(selected: momoKey, preferred: bkKey)?.key == correctedTemplate.key)
precondition(defaultsRestore.quickChoice(selected: "", preferred: bkKey)?.key == namedBK.key)
precondition(defaultsRestore.quickChoice(selected: "exact:" + momoKey, preferred: "")?.key == momoKey)
precondition(defaultsRestore.quickChoice(selected: "exact:" + bkKey, preferred: "")?.key == bkKey)
defaultsBook.extraTemplates = nil
precondition(defaultsBook.defaultTemplate(momoKey)?.key == momoKey)
precondition(defaultsBook.defaultTemplate(bkKey)?.key == bkKey)
var namedOnly = Ledger()
var wrong = NamedTemplate(name: "Sample eKash", route: "MTN MoMo", pattern: "*182*1*2*{recipient}*{amount}#")
namedOnly.updateTemplate(wrong)
precondition(wrong.suggestedRoute == momoKey && namedOnly.defaultTemplate(wrong.route)?.key == wrong.key)
var samplePin = lunch
samplePin.method = wrong.route
samplePin.templateKey = wrong.key
namedOnly.groups = presets.groups
namedOnly.toggleAction(samplePin)
precondition(namedOnly.favorites.count == 1)
wrong.route = momoKey
namedOnly.updateTemplate(wrong)
precondition(namedOnly.favorites.first?.route == momoKey && namedOnly.defaultTemplate(momoKey)?.key == wrong.key)
print("Template default, legacy fallback and pin migration checks passed")

var independent = tileBook
let pinnedID = lunch.child ?? lunch.category!
precondition(independent.pinnedCategories == [pinnedID])
precondition(independent.categoryShortcuts.filter { $0.id == pinnedID }.count == 1)
independent.toggleCategoryPin(pinnedID)
let unpinned = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(independent))
precondition(unpinned.pinnedCategories.isEmpty)
independent.toggleCategoryPin(pinnedID)
precondition(independent.pinnedCategories == [pinnedID])
precondition(Ledger.visibleRoutes("0700000000") == ["MTN MoMo", momoKey, bkKey])
precondition(Ledger.visibleRoutes("001234") == ["MoMo Pay", momoKey, bkKey])
precondition(Ledger.visibleRoutes(sampleAccount) == [momoKey, bkKey])
precondition(Ledger.visibleRoutes("12").isEmpty)
print("Category pin migration and method visibility passed")

precondition(Ledger().bkPattern == bkMenu)
var accounting = bkBook
var originalExpense = accounting.entries[0]
originalExpense.direction = "Expense"
accounting.entries = [originalExpense]
var credit = Entry(amount: 400, date: originalExpense.date.addingTimeInterval(7200),
  method: "Bank", status: "Successful", direction: "Refund", payee: "Shop",
  purpose: "Returned goods", category: originalExpense.category)
credit.originalPayment = originalExpense.id
accounting.entries.append(credit)
precondition(accounting.valid && accounting.estimate(.bk) == 2900)
precondition(accounting.entries.map(\.netSpending).reduce(0,+) == 520)
credit.status = "Pending"
precondition(credit.netSpending == 0)
credit.status = "Successful"
credit.balance = StatementBalance(source: .bk, amount: 2900, date: credit.date)
credit.importedMessage = true
accounting.entries[1] = credit
precondition(accounting.estimate(.bk) == 2900 && accounting.latestBalance(.bk)?.amount == 2900)
credit.id = UUID()
credit.direction = "Reversal"
credit.amount = 521
accounting.entries.append(credit)
precondition(!accounting.valid)
accounting.entries[2].amount = 520
precondition(accounting.valid && accounting.entries.map(\.netSpending).reduce(0,+) == 0)
accounting.entries[2].direction = "Transfer in"
precondition(accounting.entries[2].netSpending == 0)
print("Refund, reversal, transfer fee and reported balance checks passed")

let archive = try SMSFile(Data([transferText, transferText, bankText, eqText, "OTP 123456"].joined(separator: "\r\n").utf8))
let batch = SMSBatch(Ledger(), archive.messages)
precondition(batch.ledger.valid && batch.added.count == 3 && batch.duplicates == 1 && archive.skipped == 1)
precondition(SMSBatch(batch.ledger, archive.messages).duplicates == 4)
let jsonArchive = try SMSFile(JSONEncoder().encode([transferText, eqText]))
precondition(jsonArchive.messages.count == 2)
precondition((try? SMSFile(Data(repeating: 1, count: 2_000_001))) == nil)
candidate.date = outgoingReceipt.date.addingTimeInterval(-40)
let linkedBatch = SMSBatch(correctedBook.startingQuick(candidate)!, [outgoingReceipt])
precondition(linkedBatch.linked.count == 1 && linkedBatch.review.isEmpty && linkedBatch.added.isEmpty)
let smallReceipt = MoneyMessage.parse(outgoingEKash.replacingOccurrences(of: "1000 RWF", with: "500 RWF")
  .replacingOccurrences(of: "12352 RWF", with: "232 RWF"))!
candidate.amount = 500
let quickBook = correctedBook.startingQuick(candidate)!
let savedSMS = SMSBatch(quickBook, [smallReceipt, smallReceipt])
precondition(savedSMS.ledger.valid && savedSMS.linked.count == 1 && savedSMS.duplicates == 1)
precondition(savedSMS.ledger.entries.count == 1 && savedSMS.ledger.entries[0].status == "Successful")
precondition(savedSMS.ledger.entries[0].fee == 20 && savedSMS.ledger.latestBalance(.momo)?.amount == 232)
precondition(SMSBatch(Ledger(), [smallReceipt]).added.count == 1)
candidate.date = smallReceipt.date.addingTimeInterval(-301)
precondition(SMSBatch(correctedBook.startingQuick(candidate)!, [smallReceipt]).review.count == 1)
candidate.date = smallReceipt.date.addingTimeInterval(-15)
candidate.id = UUID()
var twoQuick = quickBook
twoQuick.entries.append(candidate)
precondition(SMSBatch(twoQuick, [smallReceipt]).review.count == 1)
var matching = bkPending
matching.status = "Pending"
let automaticMatch = SMSBatch(Ledger(groups: bkBook.groups, entries: [matching]), [bankEntry])
precondition(automaticMatch.linked.count == 1 && automaticMatch.ledger.entries.count == 1)
matching.id = UUID()
let ambiguous = SMSBatch(Ledger(groups: bkBook.groups, entries: [matching, bkPending]), [bankEntry])
precondition(ambiguous.review.count == 1 && ambiguous.linked.isEmpty)
print("Bulk SMS, duplicates, automatic match and ambiguity checks passed")

let fxText = "TRANSFER - Bank of Kigali Credited account: 100000000001  Debited account: 100000000002  Amount: USD 13 Transaction Charge: RWF 0 Event #: FTCMTESTFX  Status: COMPLETED Date: 12/21/26, 6:50 PM  Channel:MOBILE Available Balance:  RWF 4,276.50 For enquiry call BK: 000 / 000"
let fx = MoneyMessage.parse(fxText)!
precondition(fx.usdDisplay == "13.00 USD" && fx.amount == 0 && fx.spending == 0)
precondition(fx.confirmationID == "FTCMTESTFX" && fx.accountSuffix == "0002" && fx.status == "Successful")
let fxBook = SMSBatch(Ledger(), [fx, MoneyMessage.parse(fxText)!])
precondition(fxBook.ledger.valid && fxBook.added.count == 1 && fxBook.duplicates == 1)
precondition(fxBook.ledger.latestBalance(.bk)?.display == "4,276.50 RWF")
precondition(MoneyMessage.parse(fxText.replacingOccurrences(of: "USD 13", with: "USD 13.75"))?.usdCents == 1375)
precondition(MoneyMessage.parse(fxText.replacingOccurrences(of: "USD 13", with: "USD 13.751")) == nil)
precondition(MoneyMessage.parse(fxText.replacingOccurrences(of: "USD 13", with: "RWF 100"))?.amount == 100)
print("BK USD transfer and fractional RWF balance passed")
precondition(fxBook.ledger.entries[0].rwfEstimate == 19500)
var rateBook = fxBook.ledger
rateBook.usdRate = 1550
var anotherFX = fx
anotherFX.id = UUID()
anotherFX.confirmationID = "FX2"
anotherFX.usdCents = 1375
let converted = SMSBatch(rateBook, [anotherFX]).ledger
let restoredFX = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(converted))
precondition(restoredFX.valid && restoredFX.exchangeRate == 1550)
precondition(restoredFX.entries.first?.rwfEstimate == 19500)
precondition(restoredFX.entries.last?.convertedDisplay == "13.75 USD ≈ 21,312.5 RWF")
rateBook.usdRate = 0
precondition(!rateBook.valid)
print("Exchange rate, historical conversion and backup passed")
let warningBook = savedSMS.ledger
for route in paymentRoutes {
  precondition(warningBook.paymentWarning(route: route, amount: 500)?.shortfall == 268)
  precondition(warningBook.paymentWarning(route: route, amount: 232)?.shortfall == 0)
  precondition(warningBook.paymentWarning(route: route, amount: 231) == nil)
}
precondition(warningBook.paymentWarning(route: bkEKash, amount: 500) == nil)
precondition(fxBook.ledger.paymentWarning(route: bkEKash, amount: 4277)?.shortfall == Decimal(5) / 10)
precondition(fxBook.ledger.paymentWarning(route: "MTN MoMo", amount: 5000) == nil)
precondition(Ledger().paymentWarning(route: "MoMo Pay", amount: 500) == nil)
print("Funding-specific balance warnings passed")

var ownBook = Ledger()
ownBook.ownEKashIDs = ["0700000000", sampleAccount, "004321"]
precondition(ownBook.valid && ownBook.eKashDirection("+250700000000") == "Transfer")
precondition(ownBook.eKashDirection("0711110000") == "Expense")
precondition(ownBook.eKashDirection("004321") == "Transfer")
precondition(ownBook.bkTransfer(amount: "900", recipient: "0700000000")?.direction == "Transfer")
precondition(SMSBatch(ownBook, [bankEntry]).added.first?.spending == 20)
precondition(SMSBatch(Ledger(), [bankEntry]).added.first?.spending == 920)
precondition(SMSBatch(ownBook, [outgoingReceipt]).added.first?.spending == 1020)
var mine = correctedBook
mine.ownEKashIDs = [sampleAccount]
var selfPayment = paymentToBank
selfPayment.date = outgoingReceipt.date.addingTimeInterval(-60)
let selfMatch = SMSBatch(mine.startingQuick(selfPayment)!, [outgoingReceipt])
precondition(selfMatch.linked.count == 1 && selfMatch.ledger.entries.first?.spending == 20)
print("Own eKash recipients and external expense checks passed")

var overviewBook = Ledger()
let overviewChild = Grouping(name: "Example", parent: overviewBook.groups[5].id)
overviewBook.groups.append(overviewChild)
for index in 0..<6 {
  var expense = Entry(amount: (index + 1) * 100, status: "Successful", direction: "Expense")
  expense.category = overviewBook.groups[index].id
  if index == 5 { expense.child = overviewChild.id }
  overviewBook.entries.append(expense)
}
let overviewRank = SpendingBreakdown(book: overviewBook, rows: overviewBook.entries)
precondition(overviewRank.categories.prefix(5).map { overviewRank.amount($0) } == [600,500,400,300,200])
precondition(overviewRank.categories.map { overviewRank.amount($0) }.reduce(0,+) == 2100)
precondition(overviewRank.children[overviewBook.groups[5].id]?.first?.id == overviewChild.id)
print("Overview ranking and full category totals passed")

for phone in ["07 8000 0000", "+250 (780) 000-000", "250780000000", "00250 780 000 000", "0780\u{202F}000\u{00A0}000"] {
  precondition(contactMobile(phone) == "0780000000")
}
for phone in ["", "123456", "+254780000000", "0780000000;1", "*182*1#", "0780000000 ext 9", "100000000001"] {
  precondition(contactMobile(phone) == nil)
}
print("Contact mobile formatting and rejection checks passed")

var routingBook = Ledger()
precondition(!routingBook.payRoutes("").contains(bkKey))
for number in ["0720000000", "+250730000000", "0770000000", sampleAccount, "100000000000001"] {
  precondition(routingBook.payRoute(number, selected: "", preferred: bkKey) == momoKey)
}
for number in ["0780000000", "250790000000"] {
  precondition(routingBook.payRoute(number, selected: "", preferred: momoKey) == "MTN MoMo")
}
precondition(routingBook.payRoute("001234", selected: "", preferred: bkKey) == "MoMo Pay")
precondition(routingBook.payRoute("0720000000", selected: "MTN MoMo", preferred: "") == "MTN MoMo")
routingBook.templates[bkKey] = bkShortcut
precondition(routingBook.showsBK)
precondition(routingBook.payRoute(sampleAccount, selected: bkKey, preferred: "") == bkKey)
routingBook.bkQuickEnabled = false
routingBook.bkQuickName = "My BK"
let restoredRouting = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(routingBook))
precondition(!restoredRouting.showsBK && restoredRouting.bkPattern == bkShortcut)
precondition(restoredRouting.quickTitle(restoredRouting.defaultTemplate(bkKey)!) == "My BK")
precondition(restoredRouting.payRoute(sampleAccount, selected: bkKey, preferred: "") == momoKey)
print("Quick Pay routing and BK visibility checks passed")

var shortcutBook = Ledger()
let shortcut = PaymentShortcut(name: "Test bank", pattern: "*999*2*{recipient}*{amount}#", source: .bk, enabled: true)
shortcutBook.paymentShortcuts = [shortcut]
precondition(shortcutBook.valid && !shortcutBook.showsBK)
for unsafe in ["*999*{pin}*{pin}*{recipient}*{amount}#", "*999*1234*{recipient}*{amount}#",
               "*999*{recipient}*{amount}*{amount}#", "*999*{recipient}*{amount}#;1", "*182*{recipient}*{amount}#"] {
  var invalid = shortcut
  invalid.pattern = unsafe
  precondition(!invalid.valid)
}
var pendingShortcut = shortcut.payment(domestic.reference, amount: String(domestic.amount))!
pendingShortcut.date = domestic.date
precondition(shortcutBook.quickDial(pendingShortcut)?.url?.absoluteString == "tel:*999*2*000000000000001*1200000%23")
var equityShortcut = shortcut
equityShortcut.source = .equity
let equityPayment = equityShortcut.payment(domestic.reference, amount: String(domestic.amount))!
precondition(equityPayment.institution == .equity && shortcutBook.quickDial(equityPayment) == nil)
precondition(!domestic.matchesRide(equityPayment, categoryID: nil))
shortcutBook = shortcutBook.startingQuick(pendingShortcut)!
shortcutBook.paymentShortcuts?[0].enabled = false
precondition(shortcutBook.enabledShortcuts.isEmpty && shortcutBook.quickDial(pendingShortcut) == nil)
let storedShortcut = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(shortcutBook))
precondition(storedShortcut.valid && storedShortcut.paymentShortcuts?.first?.enabled == false)
shortcutBook.paymentShortcuts = []
let matchedShortcut = SMSBatch(shortcutBook, [domestic])
precondition(matchedShortcut.linked.count == 1 && matchedShortcut.ledger.entries.count == 1)
precondition(matchedShortcut.ledger.latestBalance(.bk)?.amount == 48000)
precondition(matchedShortcut.ledger.entries.first?.paymentTitle == "Test bank")
print("Custom shortcut validation, account isolation, backup and receipt checks passed")

var pinItem = PaymentShortcut(name: "Test PIN", pattern: "*999*{pin}*2*{recipient}*{amount}#", source: .equity, enabled: true)
var pinBook = Ledger(paymentShortcuts: [pinItem])
let pinRide = pinItem.payment(sampleAccount, amount: "500")!
let previewCode = pinBook.pinPreview(pinRide)!
precondition(previewCode == "*999*{pin}*2*" + sampleAccount + "*500#")
precondition(pinBook.quickDial(pinRide)?.url == nil)
precondition(pinBook.confirmedURL(pinRide, preview: previewCode, pin: "012345")?.absoluteString ==
  "tel:*999*012345*2*" + sampleAccount + "*500%23")
for invalid in ["", "123", "1234567", "1*23", "１２３４"] {
  precondition(pinBook.confirmedURL(pinRide, preview: previewCode, pin: invalid) == nil)
}
let pinData = try JSONEncoder().encode(pinBook.startingQuick(pinRide)!)
precondition(!String(decoding: pinData, as: UTF8.self).contains("*012345*"))
pinBook.paymentShortcuts?[0].pattern = "*999*2*{recipient}*{amount}*{pin}#"
precondition(pinBook.confirmedURL(pinRide, preview: previewCode, pin: "1234") == nil)
pinBook.paymentShortcuts?[0].enabled = false
precondition(pinBook.pinPreview(pinRide) == nil)
pinItem.source = .bk
pinItem.pattern = bkShortcut
pinBook.paymentShortcuts = [pinItem]
let customBK = pinItem.payment("0700000000", amount: "900")!
precondition(customBK.isBKQuick && pinBook.quickDial(customBK)?.url == nil)
precondition(pinBook.confirmedURL(customBK, preview: pinBook.pinPreview(customBK)!, pin: testBKPin) == bkPending.bkPaymentURL(pin: testBKPin))
print("PIN placeholder, confirmation, template changes and backup checks passed")


// Personal category search, creation, scoping, and recency.
var categoryBook = Ledger()
let categoryFood = categoryBook.options().first { $0.name == "Food" }!
let categoryTransport = categoryBook.options().first { $0.name == "Transport" }!
precondition(categoryBook.createCategory(" food ", parent: nil) == nil)
precondition(categoryBook.createCategory("   ", parent: nil) == nil)
precondition(categoryBook.createCategory("Invalid", parent: UUID()) == nil)
let dining = categoryBook.createCategory(" Dining out ", parent: categoryFood.id)!
let commute = categoryBook.createCategory("Dining out", parent: categoryTransport.id)!
precondition(dining.name == "Dining out" && dining.id != commute.id)
precondition(categoryBook.createCategory("dining out", parent: categoryFood.id) == nil)
precondition(categoryBook.categoryMatches(parent: categoryFood.id, query: "DINING").map(\.id) == [dining.id])
precondition(categoryBook.categoryMatches(parent: categoryTransport.id, query: "dining").map(\.id) == [commute.id])
let newer = categoryBook.createCategory("Fresh groceries", parent: categoryFood.id)!
let oldDate = Date(timeIntervalSince1970: 1000)
categoryBook.entries = [
  Entry(amount: 1000, date: oldDate.addingTimeInterval(100), status: "Successful",
    payee: "Test", purpose: "Groceries", category: categoryFood.id, child: newer.id),
  Entry(amount: 1000, date: oldDate, status: "Successful",
    payee: "Test", purpose: "Dining", category: categoryFood.id, child: dining.id),
  Entry(amount: 1000, date: oldDate.addingTimeInterval(200), status: "Pending",
    payee: "Test", purpose: "Commute", category: categoryTransport.id, child: commute.id)
]
precondition(categoryBook.recentCategories(parent: nil).map(\.id) == [categoryTransport.id, categoryFood.id])
precondition(categoryBook.recentCategories(parent: categoryFood.id).map(\.id) == [newer.id, dining.id])
precondition(categoryBook.recentCategories(parent: categoryFood.id, limit: 1).map(\.id) == [newer.id])
categoryBook.groups[categoryBook.groups.firstIndex(where: { $0.id == categoryFood.id })!].archived = true
precondition(categoryBook.createCategory("Other food", parent: categoryFood.id) == nil)
precondition(categoryBook.recentCategories(parent: categoryFood.id).isEmpty)
precondition(categoryBook.categoryMatches(parent: nil, query: "food").first?.archived == true)
precondition(categoryBook.valid)
let categoryRestored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(categoryBook))
precondition(categoryRestored.valid && categoryRestored.name(dining.id) == "Dining out")
print("Contextual category search, recency, duplicate prevention and backup checks passed")

let cashflowRows = [
  Entry(amount: 10_000, status: "Successful", direction: "Income"),
  Entry(amount: 5_000, status: "Successful", direction: "Transfer in"),
  Entry(amount: 3_000, status: "Successful", direction: "Transfer", fee: 100),
  Entry(amount: 2_000, status: "Successful", direction: "Expense", fee: 50),
  Entry(amount: 500, status: "Successful", direction: "Refund"),
  Entry(amount: 250, status: "Successful", direction: "Reversal"),
  Entry(amount: 60_000, status: "Pending", direction: "Income")
]
let cashflow = PersonalCashflowTotals(rows: cashflowRows)
precondition(cashflow.income == 10_000 && cashflow.grossSpending == 2_150)
precondition(cashflow.returned == 750 && cashflow.netSpending == 1_400)
var insightCalendar = Calendar(identifier: .gregorian)
insightCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
func insightDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
  insightCalendar.date(from: DateComponents(year: year, month: month, day: day))!
}
let insightNow = insightDate(2026, 1, 15)
let monthEntries = [
  Entry(amount: 600, date: insightDate(2025, 8, 2), status: "Successful"),
  Entry(amount: 3000, date: insightDate(2025, 12, 31), status: "Successful", direction: "Income"),
  Entry(amount: 800, date: insightNow, status: "Successful"),
  Entry(amount: 900, date: insightDate(2026, 1, 16), status: "Successful")
]
let monthPoints = PersonalInsightsData.monthlyComparison(monthEntries, through: insightNow,
  now: insightNow, calendar: insightCalendar)
precondition(monthPoints.map { $0.totals.grossSpending } == [600, 0, 0, 0, 0, 800])
precondition(monthPoints.map { $0.totals.income } == [0, 0, 0, 0, 3000, 0])
precondition(monthPoints.last?.isCurrentMonth == true)
print("Personal insights income, spending and monthly comparison checks passed")

// The comparison uses exactly the timeline and non-period filters already applied
// to the Personal history, with adaptive hour/day/month buckets.
let trendCalendar = Calendar.current
let trendNow = trendCalendar.date(from: DateComponents(year: 2026, month: 4, day: 16, hour: 12))!
let trendEarlier = trendCalendar.date(from: DateComponents(year: 2026, month: 4, day: 2, hour: 12))!
let trendPrevious = trendCalendar.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 12))!
let trendRows = [
  Entry(amount: 5000, date: trendNow, status: "Successful", direction: "Income", tags: ["work"]),
  Entry(amount: 800, date: trendNow, status: "Successful", direction: "Expense", tags: ["work"]),
  Entry(amount: 200, date: trendEarlier, status: "Successful", direction: "Expense", tags: ["family"]),
  Entry(amount: 900, date: trendPrevious, status: "Successful", direction: "Expense", tags: ["work"])
]
var periodFilter = Filters(period: "This month")
periodFilter.tag = "work"
let dailyTrend = PersonalInsightsData.trend(rows: periodFilter.select(trendRows, now: trendNow),
  filters: periodFilter, now: trendNow)
precondition(dailyTrend.bucket == .day)
precondition(dailyTrend.points.reduce(0) { $0 + $1.totals.income } == 5000)
precondition(dailyTrend.points.reduce(0) { $0 + $1.totals.grossSpending } == 800)
periodFilter.period = "Today"
let hourlyTrend = PersonalInsightsData.trend(rows: periodFilter.select(trendRows, now: trendNow),
  filters: periodFilter, now: trendNow)
precondition(hourlyTrend.bucket == .hour)
precondition(hourlyTrend.points.reduce(0) { $0 + $1.totals.grossSpending } == 800)
periodFilter.period = "This year"
let yearlyTrend = PersonalInsightsData.trend(rows: periodFilter.select(trendRows, now: trendNow),
  filters: periodFilter, now: trendNow)
precondition(yearlyTrend.bucket == .month)
precondition(yearlyTrend.points.reduce(0) { $0 + $1.totals.grossSpending } == 1700)
print("Personal dotted comparison respects selected period, tags and adaptive chart intervals")



// Reusable Personal tags remain independent of category IDs and payment routes.
precondition(PersonalTag.normalized(" #Family ") == "family")
precondition(PersonalTag.normalized("Airport ride") == "airport-ride")
precondition(PersonalTag.normalized("##invalid") == nil)
precondition(PersonalTag.normalized(String(repeating: "a", count: 33)) == nil)
precondition(!PersonalTag.valid(["family", "family"]))
precondition(!PersonalTag.valid(["Family"]))
var tagBook = Ledger()
let tagFood = tagBook.groups[0].id
let tagTransport = tagBook.groups[1].id
let tagNow = Date()
tagBook.entries = [
  Entry(amount: 500, date: tagNow, payee: "Market", purpose: "Groceries",
    category: tagFood, tags: ["family", "monthly"]),
  Entry(amount: 1000, date: tagNow.addingTimeInterval(-60), payee: "Taxi", purpose: "Taxi",
    category: tagTransport, tags: ["family", "work"]),
  Entry(amount: 1000, date: tagNow.addingTimeInterval(-120), payee: "Cafe", purpose: "Food",
    category: tagFood)
]
precondition(tagBook.valid)
precondition(tagBook.availableTags == ["family", "monthly", "work"])
precondition(tagBook.recentTags == ["family", "monthly", "work"])
var tagFilter = Filters(period: "All time")
tagFilter.tag = "family"
precondition(tagFilter.select(tagBook.entries).count == 2)
tagFilter.category = tagTransport
precondition(tagFilter.select(tagBook.entries).count == 1)
tagFilter.tag = ""; tagFilter.category = nil; tagFilter.query = "#monthly"
precondition(tagFilter.select(tagBook.entries).map(\.id) == [tagBook.entries[0].id])
let tagRestored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(tagBook))
precondition(tagRestored.valid && tagRestored.entries[0].tags == ["family", "monthly"])
precondition(tagRestored.entries[2].tags == nil)
var tagInvalid = tagRestored
tagInvalid.entries[0].tags = ["#invalid"]
precondition(!tagInvalid.valid)
var tagPayment = paymentToBank
tagPayment.date = outgoingReceipt.date.addingTimeInterval(-40)
tagPayment.id = UUID()
tagPayment.tags = ["work", "monthly"]
let tagPending = correctedBook.startingQuick(tagPayment)!
let tagLinked = tagPending.linkingRide(tagPayment.id, to: outgoingReceipt)!
precondition(tagLinked.entries.first(where: { $0.id == tagPayment.id })?.tags == ["work", "monthly"])
print("Tag normalization, filters, search, backup and receipt reconciliation checks passed")


// Starter catalog and legacy migration preserve record IDs, amounts, tags,
// custom/ambiguous categories, and both new and legacy pinned shortcuts.
let freshCatalog = Ledger()
precondition(freshCatalog.valid && freshCatalog.categoryCatalogVersion == Ledger.starterCategoryVersion)
let freshHome = freshCatalog.options().first { $0.name == "Home" }!
precondition(freshCatalog.options(freshHome.id).contains { $0.name == "Cooking fuel" })
let freshPersonal = freshCatalog.options().first { $0.name == "Personal" }!
precondition(freshCatalog.options(freshPersonal.id).contains { $0.name == "Hair & beauty" })
precondition(freshCatalog.options(freshPersonal.id).contains { $0.name == "Hygiene" })
precondition(!freshCatalog.options().contains { $0.name == "Family" || $0.name == "Bills" })

let legacyFood = Grouping(name: "Food")
let legacyHome = Grouping(name: "Home")
let legacySoftware = Grouping(name: "Software")
let legacyHosting = Grouping(name: "Hosting & domains")
let legacyFees = Grouping(name: "Fees")
let legacyFamily = Grouping(name: "Family")
let legacyBills = Grouping(name: "Bills")
let legacyTravel = Grouping(name: "Business travel")
let legacyOther = Grouping(name: "Other")
let legacyFamilyChild = Grouping(name: "Family support", parent: legacyFamily.id)
let legacyCustom = Grouping(name: "Custom plan", parent: legacySoftware.id)
let legacyBankFees = Grouping(name: "Bank fees", parent: legacyFees.id)
let legacyElectricity = Grouping(name: "Electricity", parent: legacyBills.id)
let legacyRoots = [legacyFood, legacyHome, legacySoftware, legacyHosting, legacyFees, legacyFamily,
  legacyBills, legacyTravel, legacyOther, legacyFamilyChild, legacyCustom, legacyBankFees, legacyElectricity]
var legacyBook = Ledger(groups: legacyRoots, categoryCatalogVersion: nil)
let migratedAt = Date(timeIntervalSince1970: 5000)
func legacyEntry(_ group: Grouping, child: Grouping? = nil, amount: Int = 1000, purpose: String) -> Entry {
  Entry(amount: amount, date: migratedAt, status: "Successful", payee: "Test",
    purpose: purpose, category: group.id, child: child?.id, tags: ["work"])
}
legacyBook.entries = [
  legacyEntry(legacySoftware, amount: 500, purpose: "Software renewal"),
  legacyEntry(legacySoftware, child: legacyCustom, purpose: "Custom plan"),
  legacyEntry(legacyHosting, purpose: "Domain"),
  legacyEntry(legacyFamily, purpose: "Unclear family expense"),
  legacyEntry(legacyFamily, child: legacyFamilyChild, purpose: "Family support"),
  legacyEntry(legacyFees, child: legacyBankFees, purpose: "Charges"),
  legacyEntry(legacyBills, child: legacyElectricity, purpose: "Electricity")
]
legacyBook.categoryPins = [legacySoftware.id, legacyCustom.id, legacyFamily.id, legacyBankFees.id, legacyElectricity.id]
legacyBook.savedActions = [PaymentPreset(legacyBook.entries[0])]
legacyBook.pins = ["action|MTN MoMo|\(legacySoftware.id.uuidString)||software renewal"]
precondition(legacyBook.valid)
let migratedBook = legacyBook.migratingStarterCategories()!
precondition(migratedBook.valid && migratedBook.categoryCatalogVersion == Ledger.starterCategoryVersion)
precondition(migratedBook.entries.map(\.id) == legacyBook.entries.map(\.id))
precondition(migratedBook.entries.map(\.amount) == legacyBook.entries.map(\.amount))
precondition(migratedBook.entries.map(\.purpose) == legacyBook.entries.map(\.purpose))
precondition(migratedBook.entries.map(\.tags) == legacyBook.entries.map(\.tags))
precondition(migratedBook.entries.map(\.date) == legacyBook.entries.map(\.date))
precondition(migratedBook.entries[1].category == legacySoftware.id && migratedBook.entries[1].child == legacyCustom.id)
precondition(migratedBook.entries[3].category == legacyFamily.id && migratedBook.entries[3].child == nil)
precondition(migratedBook.name(migratedBook.entries[0].category) == "Digital" &&
  migratedBook.name(migratedBook.entries[0].child) == "Software")
precondition(migratedBook.name(migratedBook.entries[2].category) == "Digital" &&
  migratedBook.name(migratedBook.entries[2].child) == "Hosting & domains")
precondition(migratedBook.name(migratedBook.entries[4].category) == "Giving")
precondition(migratedBook.name(migratedBook.entries[5].child) == "Bank charges")
precondition(migratedBook.name(migratedBook.entries[6].child) == "Electricity")
precondition(migratedBook.options().first { $0.name == "Food" }?.id == legacyFood.id)
precondition(migratedBook.options().first { $0.name == "Home" }?.id == legacyHome.id)
precondition(migratedBook.groups.first { $0.id == legacyTravel.id }?.archived == true)
precondition(migratedBook.groups.first { $0.id == legacyHosting.id }?.archived == true)
precondition(migratedBook.groups.first { $0.id == legacyFamily.id }?.archived == false)
let pinTargets = Set([migratedBook.entries[0].child!, legacyCustom.id, legacyFamily.id,
  migratedBook.entries[5].child!, migratedBook.entries[6].child!])
precondition(migratedBook.pinnedCategories == pinTargets)
precondition(migratedBook.savedActions?.first?.id == legacyBook.savedActions?.first?.id)
precondition(migratedBook.savedActions?.first?.child == migratedBook.entries[0].child)
precondition(migratedBook.pins?.contains("action|MTN MoMo|\(migratedBook.entries[0].category!.uuidString)|\(migratedBook.entries[0].child!.uuidString)|software renewal") == true)
let olderBackup = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(legacyBook))
precondition(olderBackup.categoryCatalogVersion == nil)
let recoveredCatalog = olderBackup.migratingStarterCategories()!
precondition(recoveredCatalog.valid && recoveredCatalog.entries.map(\.id) == legacyBook.entries.map(\.id))
let secondMigration = migratedBook.migratingStarterCategories()!
precondition(secondMigration.groups.map(\.id) == migratedBook.groups.map(\.id))
precondition(secondMigration.entries.map(\.category) == migratedBook.entries.map(\.category))
precondition(secondMigration.pinnedCategories == migratedBook.pinnedCategories)
print("Starter category migration, record and tag preservation, pin transfer and idempotency checks passed")
