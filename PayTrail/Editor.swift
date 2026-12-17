import SwiftUI
import PhotosUI

struct Editor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var item: Entry
    @State var amount: String
    @State var adding: Grouping?
    @State var deleting = false
    @State var photo: PhotosPickerItem?
    @State var feedback = ""
    @State var problem = ""
    let newTab: Bool
    let done: (Entry) -> Void

    init(initial:Entry,newTab:Bool = false,done:@escaping (Entry)->Void) {
        _item = State(initialValue:initial)
        _amount = State(initialValue:initial.amount == 0 ? "" : String(initial.amount))
        self.newTab = newTab
        self.done = done
    }

    var original: Entry? { store.book.entries.first { $0.id == item.id } }

    func selection(_ parent: UUID?, _ id: Binding<UUID?>) -> some View {
        let title = parent == nil ? "Category" : "Subcategory"
        return Group {
            Picker(title,selection:id) {
                Text(parent == nil ? "Choose" : "None").tag(UUID?.none)
                ForEach(store.book.options(parent).filter { !$0.archived || $0.id == id.wrappedValue }) { g in
                    Text(g.name).tag(Optional(g.id))
                }
            }
            Button { adding = Grouping(name:"",parent:parent) } label: { Label("Create " + title.lowercased(),systemImage:"plus") }
        }
    }

    func save() {
        item.amount = Int(amount) ?? 0
        item.payee = item.payee.clean
        item.reference = item.reference.clean
        item.purpose = item.purpose.clean
        var b = store.book
        b.entries.removeAll { $0.id == item.id }
        b.entries.append(item)
        if store.save(b) { done(item) }
        else { problem = store.error ?? "Save failed"; store.error = nil }
    }

    var helper: some View {
        Section("USSD · Never enter a PIN here") {
            if let e = original, e.method == item.method, e.amount == Int(amount), e.reference == item.reference,
               let code = e.code(store.book.templates[e.method] ?? "") {
                Text(code).font(.title3.monospaced()).textSelection(.enabled)
                Button("Copy code") {
                    let board = UIPasteboard.general
                    board.setItems([["public.utf8-plain-text":code]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                    feedback = board.string == code ? "Copied for two minutes." : "Touch and hold the code to copy manually."
                }
                if !feedback.isEmpty { Text(feedback) }
                Text("Paste in Phone. Check the recipient and amount, complete the provider prompts, then return to update the status and save.")
            } else {
                Text("Use your provider’s menu manually. To preview a code, configure a template in Settings and save this entry with any required numeric reference.")
            }
        }
    }

    var body: some View {
        Form {
            Section {
                TextField("Amount in RWF",text:$amount).keyboardType(.numberPad).font(.title.bold())
                Picker("Direction",selection:$item.direction) { ForEach(directions,id:\.self) { Text($0) } }
                DatePicker("Date",selection:$item.date)
                Picker("Method",selection:$item.method) { ForEach(methods,id:\.self) { Text($0) } }
                TextField("Payee",text:$item.payee)
                TextField("Phone, merchant or bank reference",text:$item.reference)
                TextField("Purpose",text:$item.purpose)
            }
            Section {
                selection(nil,$item.category)
                if let c = item.category { selection(c,$item.child) }
            }
            Section("User-entered outcome") {
                Picker("Status",selection:$item.status) { ForEach(statuses,id:\.self) { Text($0) } }
                TextField("Notes",text:$item.notes,axis:.vertical)
                PhotosPicker(selection:$photo,matching:.images) { Label("Choose receipt",systemImage:"paperclip") }
                if let data = item.receipt, let image = UIImage(data:data) {
                    Image(uiImage:image).resizable().scaledToFit().accessibilityLabel("Receipt")
                    Button("Remove receipt",role:.destructive) { item.receipt = nil; photo = nil }
                }
            }
            helper
            Section {
                Button("Save transaction",action:save).bold()
                if original != nil {
                    Button("Duplicate as pending") {
                        item.id = UUID()
                        item.date = Date()
                        item.receipt = nil
                        item.status = "Pending"
                        feedback = ""
                    }
                    Button("Delete transaction",role:.destructive) { deleting = true }
                }
            }
        }
        .navigationTitle(original == nil ? "New transaction" : "Transaction")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.confirmationAction) { Button("Save",action:save) }
            if !newTab { ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onChange(of:item.category) { item.child = nil }
        .task(id:photo) {
            guard let photo else { return }
            guard let bytes = try? await photo.loadTransferable(type:Data.self),
                  let image = UIImage(data:bytes), let data = image.jpegData(compressionQuality:0.7), data.count <= 2_000_000 else {
                problem = "Use a smaller receipt image (2 MB maximum)."
                return
            }
            if !Task.isCancelled { item.receipt = data }
        }
        .sheet(item:$adding) { g in
            GroupForm(group:g) { created in
                if created.parent == nil { item.category = created.id } else { item.child = created.id }
            }
        }
        .alert("Check transaction",isPresented:Binding(get:{!problem.isEmpty},set:{_ in problem = ""})) {
            Button("OK") {}
        } message: { Text(problem) }
        .confirmationDialog("Delete this transaction?",isPresented:$deleting,titleVisibility:.visible) {
            Button("Delete",role:.destructive) {
                var b = store.book
                b.entries.removeAll { $0.id == item.id }
                if store.save(b) { dismiss() }
            }
        }
    }
}

struct Categories: View {
    @EnvironmentObject var store: Store
    let parent: UUID?
    @State var editing: Grouping?
    var body: some View {
        let groups = store.book.options(parent)
        List {
            ForEach(groups) { g in
                HStack {
                    if parent == nil {
                        NavigationLink(g.name + (g.archived ? " (archived)" : "")) { Categories(parent:g.id) }
                    } else { Text(g.name + (g.archived ? " (archived)" : "")); Spacer() }
                    Button { editing = g } label: { Image(systemName:"pencil.circle").frame(width:44,height:44) }
                        .buttonStyle(.borderless).accessibilityLabel("Edit " + g.name)
                }
            }.onMove { from, to in
                var b = store.book
                var ordered = groups
                ordered.move(fromOffsets:from,toOffset:to)
                b.groups.removeAll { $0.parent == parent }
                b.groups += ordered
                store.save(b)
            }
            Button { editing = Grouping(name:"",parent:parent) } label: {
                Label(parent == nil ? "Add category" : "Add subcategory",systemImage:"plus")
            }
        }.navigationTitle(parent == nil ? "Categories" : store.book.name(parent))
            .toolbar { EditButton() }
            .sheet(item:$editing) { g in GroupForm(group:g) { _ in } }
    }
}

struct GroupForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var group: Grouping
    @State private var target: UUID?
    @State private var confirm = false
    @State private var issue = ""
    var selected: (Grouping) -> Void
    init(group:Grouping,selected:@escaping (Grouping)->Void) {
        _group = State(initialValue:group)
        self.selected = selected
    }
    func apply(_ b: Ledger) {
        if store.save(b) { dismiss() }
        else { issue = "Check for blank or duplicate names, including moved subcategories."; store.error = nil }
    }
    var body: some View {
        let b = store.book
        let exists = b.groups.contains { $0.id == group.id }
        let used = b.entries.contains { $0.category == group.id || $0.child == group.id } || !b.options(group.id).isEmpty
        NavigationStack {
            Form {
                TextField("Name",text:$group.name)
                if exists { Toggle("Archived",isOn:$group.archived) }
                Button("Save") {
                    var next = b
                    group.name = group.name.clean
                    if let i = next.groups.firstIndex(where:{ $0.id == group.id }) { next.groups[i] = group }
                    else { next.groups.append(group) }
                    if next.valid { selected(group) }
                    apply(next)
                }
                if exists {
                    Section {
                        if used {
                            Picker("Move records and children to",selection:$target) {
                                Text("Choose").tag(UUID?.none)
                                ForEach(b.options(group.parent).filter { $0.id != group.id && !$0.archived }) { g in
                                    Text(g.name).tag(Optional(g.id))
                                }
                            }
                        }
                        Button("Delete",role:.destructive) { confirm = true }.disabled(used && target == nil)
                    }
                }
                if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
            }.navigationTitle(group.parent == nil ? "Category" : "Subcategory")
                .toolbar { Button("Cancel") { dismiss() } }
                .confirmationDialog("Delete and move any linked records?",isPresented:$confirm,titleVisibility:.visible) {
                    Button("Delete",role:.destructive) {
                        var next = b
                        next.replace(group,with:target)
                        apply(next)
                    }
                }
        }
    }
}
