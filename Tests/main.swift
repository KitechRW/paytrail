import Foundation

var book = Ledger()
let food = book.groups[0].id
let child = Grouping(name: "Lunch", parent: food)
book.groups.append(child)
var item = Entry(
  amount: 3500, payee: "Cafe", reference: "01234", purpose: "Lunch", category: food, child: child.id
)
book.entries.append(item)
precondition(book.valid && item.spending == 0)
precondition(item.code("*123*{recipient}*{amount}#") == "*123*01234*3500#")
precondition(item.code("*123*{pin}#") == nil && item.status == "Pending")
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
let link = Ledger.phoneURL("*123*01234*3500#")
precondition(link?.absoluteString == "tel:*123*01234*3500%23" && link?.fragment == nil)
for invalid in [
  "*123*10#;123", "*123*1%23", "*123*1##", "*123*1#\n", "**21*123#", "https://example.com",
] {
  precondition(Ledger.phoneURL(invalid) == nil)
}
print("Ledger checks passed")
let merchant = MoneyMessage.parse(
  "TxId: 12345678. Your payment of 1,250 RWF to Test Store 001234 has been completed at 2026-12-15 12:30:00. Balance 999 RWF."
)
precondition(merchant?.amount == 1250 && merchant?.payee == "Test Store")
precondition(merchant?.reference == "001234" && merchant?.confirmationID == "12345678")
precondition(merchant?.status == "Draft" && merchant?.spending == 0)
let incoming = MoneyMessage.parse("You have received RWF 2500 from Jane on 2026-11-30 08:00:00.")
precondition(incoming?.direction == "Income" && incoming?.payee == "Jane")
for invalid in [
  "Payment of 300 RWF to Ada failed", "Reversal of payment of 150 RWF to Shop", "OTP 1234",
  "Your balance is 100 RWF", "Sent 400 RWF to Test. Sent 100 RWF to Test.",
] {
  precondition(MoneyMessage.parse(invalid) == nil)
}
print("Message checks passed")
let transferText =
  "*165*S*800 RWF transferred to Test Person (250700000000) at 2025-01-02 12:00:00 .Fee: 20RWF.Balance: 9999RWF.Dial *123# for offers *EN#"
let transferred = MoneyMessage.parse(transferText)!
precondition(transferred.amount == 800 && transferred.reference == "250700000000")
precondition(transferred.payee == "Test Person" && transferred.status == "Draft")
precondition(transferred.fee == 20 && transferred.notes.isEmpty)
precondition(transferred.date == ISO8601DateFormatter().date(from: "2025-01-02T10:00:00Z"))
let repeated = MoneyMessage.parse(transferText)!
precondition(repeated.repeatsConfirmation(in: Ledger(entries: [transferred])))
precondition(MoneyMessage.parse(transferText + " " + transferText) == nil)
print("Transfer confirmation checks passed")
var rides = Ledger()
precondition(rides.motoMethods.isEmpty)
rides.templates["MoMo Pay"] = "*123*{recipient}*{amount}#"
let ride = rides.motoRide(fare: "800", recipient: "001234", method: "MoMo Pay")!
precondition(ride.code(rides.templates["MoMo Pay"]!) == "*123*001234*800#")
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
rides.groups[rides.groups.count - 1].archived = true
precondition(rides.startingMoto(nextRide) == nil)
print("Moto checks passed")

var trips = Ledger()
trips.templates["MTN MoMo"] = "*123*{recipient}*{amount}#"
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
