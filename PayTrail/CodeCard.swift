import SwiftUI
import UIKit

struct CodeCard: View {
    let code: String
    let method: String
    @State private var result = CopyResult.idle
    @State private var attempt = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum CopyResult { case idle, copied, manual }
    private let mint = Color(red:0.78,green:0.98,blue:0.87)

    private func copy() {
        let board = UIPasteboard.general
        board.setItems([[ "public.utf8-plain-text": code ]], options: [
            .localOnly:true, .expirationDate:Date().addingTimeInterval(120)
        ])
        result = board.string == code ? .copied : .manual
        attempt += 1
        UIAccessibility.post(notification:.announcement,argument:result == .copied ? "Code copied. Payment status unchanged." : "Copy failed. Touch and hold the code.")
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Image(systemName:"point.topleft.down.to.point.bottomright.curvepath.fill").foregroundStyle(mint)
                Text("PayTrail").font(.headline)
                Spacer()
                Text(method).font(.subheadline.weight(.medium))
            }
            Divider().overlay(.white.opacity(0.4))
            Text("USSD code").font(.caption.bold()).foregroundStyle(mint)
            Text(verbatim:code)
                .font(.title3.monospaced().weight(.semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityLabel("USSD code " + code.map(String.init).joined(separator:" "))
            Button(action:copy) {
                Label(result == .copied ? "Code copied" : "Copy code",
                      systemImage:result == .copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.headline).foregroundStyle(pine)
                    .frame(maxWidth:.infinity,minHeight:50)
                    .background(mint,in:RoundedRectangle(cornerRadius:15,style:.continuous))
            }.buttonStyle(.plain)
             .sensoryFeedback(trigger:attempt) { _,_ in result == .copied ? .success : .warning }
            Text(result == .manual ? "Copy failed. Touch and hold the code to select and copy it." :
                 result == .copied ? "On this iPhone for up to 2 minutes. Payment status unchanged." :
                 "Review the code before copying. Your payment status stays the same.")
                .font(.footnote).fixedSize(horizontal:false,vertical:true)
        }
        .padding(20).foregroundStyle(.white)
        .background(pine,in:RoundedRectangle(cornerRadius:22,style:.continuous))
        .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:result)
        .task(id:attempt) {
            guard result == .copied else { return }
            do { try await Task.sleep(for:.seconds(5)); result = .idle } catch {}
        }
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
}
