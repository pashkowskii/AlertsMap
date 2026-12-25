import SwiftUI

/// Where the token is pasted, with the answer of the server under it.
struct TokenField: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: SetupModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SecureField(l10n("New token"), text: $model.draft, prompt: Text(l10n("Paste the token")).foregroundStyle(Color(Palette.dim)))
                    .labelsHidden().textFieldStyle(.plain).font(.system(size: 13)).focused($isFocused).onSubmit(verify)
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(Color(Palette.well), in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isFocused ? Color(Palette.action) : Color(Palette.wellLine), lineWidth: isFocused ? 2 : 1))
                    .disabled(model.check == .checking)
                PanelButton(title: l10n("Check"), isMain: true, height: 32, action: verify).disabled(model.draft.isEmpty || model.check == .checking)
            }
            answer.font(.system(size: 12)).frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
        }
        .onAppear { isFocused = true }
        .onChange(of: model.check) { _, new in
            if new != .idle { AccessibilityNotification.Announcement(Self.text(new, l10n)).post() }
            if new == .rejected || new == .malformed || new == .offline || new == .unavailable { isFocused = true }
        }
    }

    private func verify() { Task { await model.verify() } }

    @ViewBuilder private var answer: some View {
        let text = Self.text(model.check, l10n)
        switch model.check {
        case .idle: Text(verbatim: text).foregroundStyle(Color(Palette.dim))
        case .checking: HStack(spacing: 6) { ProgressView().controlSize(.small); Text(verbatim: text).foregroundStyle(Color(Palette.dim)) }
        case .saved: Label(text, systemImage: "checkmark").fontWeight(.semibold).foregroundStyle(Color(Palette.okText))
        default:
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
            }
            .fontWeight(.semibold).foregroundStyle(Color(Palette.ink))
        }
    }

    private static func text(_ check: SetupModel.Check, _ l10n: L10n) -> String {
        switch check {
        case .idle: l10n("The token is kept only in the Keychain of this Mac.")
        case .checking: l10n("Checking…")
        case .rejected: l10n("The token was rejected. Check that you copied all of it.")
        case .malformed: l10n("This does not look like a token: it has no spaces and only Latin letters.")
        case .offline: l10n("No connection. Try again.")
        case .unavailable: l10n("alerts.in.ua cannot check the token right now. Try again in a minute.")
        case .notSaved: l10n("The token works, but the Keychain did not save it. Try again.")
        case .saved: l10n("The new token is saved")
        }
    }
}

struct TokenLinkRow: View {
    @Environment(\.l10n) private var l10n
    let open: (URL) -> Void
    var body: some View {
        HStack {
            Text(l10n("No token yet?")).foregroundStyle(Color(Palette.dim))
            Spacer()
            LinkButton(title: l10n("Get one at alerts.in.ua")) { open(Links.token) }
        }
        .font(.system(size: 12.5)).padding(.horizontal, 12).frame(height: 40)
    }
}
