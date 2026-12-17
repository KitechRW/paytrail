import Foundation

var book = Ledger()
let food = book.groups[0].id
let child = Grouping(name:"Lunch",parent:food)
book.groups.append(child)
var item = Entry(amount:3500,payee:"Cafe",reference:"01234",purpose:"Lunch",category:food,child:child.id)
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
precondition(filter.select(book.entries,now:item.date).count == 1)
book.replace(book.groups[0],with:book.groups[1].id)
precondition(book.valid && book.entries[0].child == child.id)
let restored = try JSONDecoder().decode(Ledger.self,from:JSONEncoder().encode(book))
precondition(restored.valid && restored.csv(categories:false).contains("Lunch"))
book.groups.append(Grouping(name:"transport"))
precondition(!book.valid)
book.groups.removeLast()
book.entries[0].child = UUID()
precondition(!book.valid)
print("Ledger checks passed")
