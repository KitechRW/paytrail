import Contacts
import ContactsUI
import SwiftUI

struct RecipientContacts: View {
  let prepare: () -> Void
  let select: (String) -> Void
  @State private var showing = false
  @State private var picked: String?
  @State private var invalid = false

  var body: some View {
    Button {
      prepare()
      picked = nil
      showing = true
    } label: {
      Label("Contacts", systemImage: "person.crop.circle.badge.plus")
        .frame(minHeight: 44)
    }
    .buttonStyle(.borderless)
    .accessibilityIdentifier("recipientContacts")
    .sheet(isPresented: $showing, onDismiss: {
      guard let value = picked else { return }
      picked = nil
      guard let number = contactMobile(value) else {
        invalid = true
        return
      }
      select(number)
    }) {
      SystemPhoneContactPicker { value in
        picked = value?.phone
        showing = false
      }
    }
    .alert("Choose a Rwandan mobile number", isPresented: $invalid) {
      Button("Choose another") { showing = true }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Select a number starting with 07 or +250 7. The recipient has not changed.")
    }
  }
}

// Use the system's single-property picker without requesting address book access.
struct SelectedPhoneContact {
  var name: String
  var phone: String
}

struct SystemPhoneContactPicker: UIViewControllerRepresentable {
  let finish: (SelectedPhoneContact?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(finish) }

  func makeUIViewController(context: Context) -> CNContactPickerViewController {
    let picker = CNContactPickerViewController()
    picker.delegate = context.coordinator
    picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
    picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
    picker.predicateForSelectionOfContact = NSPredicate(value: false)
    picker.predicateForSelectionOfProperty = NSPredicate(format: "key == %@", CNContactPhoneNumbersKey)
    return picker
  }

  func updateUIViewController(_ picker: CNContactPickerViewController, context: Context) {}

  final class Coordinator: NSObject, CNContactPickerDelegate {
    let finish: (SelectedPhoneContact?) -> Void
    init(_ finish: @escaping (SelectedPhoneContact?) -> Void) { self.finish = finish }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) { finish(nil) }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
      guard let number = (property.value as? CNPhoneNumber)?.stringValue else { finish(nil); return }
      let name = CNContactFormatter.string(from: property.contact, style: .fullName) ?? ""
      finish(SelectedPhoneContact(name: name.clean, phone: number.clean))
    }
  }
}
