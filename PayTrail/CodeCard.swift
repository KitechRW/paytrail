import SwiftUI
import UIKit

struct CodeCard: View {
  @AppStorage("sendingLine") private var sendingLine = ""
  let code: String
  let method: String
  @State private var opening = false
  @State private var declined = false
  private let mint = Color(red: 0.78, green: 0.98, blue: 0.87)

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill").foregroundStyle(
          mint)
        Text("PayTrail").font(.headline)
        Spacer()
        Text(method).font(.subheadline.weight(.medium))
      }
      Divider().overlay(.white.opacity(0.4))
      Text("USSD code").font(.caption.bold()).foregroundStyle(mint)
      Text(verbatim: code)
        .font(.title3.monospaced().weight(.semibold))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("USSD code " + code.map(String.init).joined(separator: " "))
      if sendingLine.isEmpty {
        Text("Set your MoMo sending line in Settings before calling.")
      } else if let url = Ledger.phoneURL(code) {
        Text("Use MTN MoMo SIM •••• " + String(sendingLine.suffix(4)) + " in Phone").font(.footnote)
        Button {
          guard !opening, !sendingLine.isEmpty else { return }
          opening = true
          declined = false
          UIApplication.shared.open(url, options: [:]) { accepted in
            opening = false
            declined = !accepted
          }
        } label: {
          Label("Pay via USSD", systemImage: "phone.arrow.up.right")
            .font(.headline).foregroundStyle(pine)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(mint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(opening)
        if declined {
          Text("Phone didn’t open. You can dial the code manually.").font(.footnote)
        }
      } else {
        Text("Check your template in Settings. This code can’t be opened in Phone.").font(.footnote)
      }
    }
    .padding(20).foregroundStyle(.white)
    .background(pine, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
  }
}
