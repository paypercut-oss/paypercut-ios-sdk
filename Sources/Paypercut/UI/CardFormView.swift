#if canImport(BasisTheoryElements)
import SwiftUI
import UIKit

/// Bridges a card input element (a `UITextField` subclass) into SwiftUI. The field instance is
/// owned by `BasisTheoryCardElements` and shared with the tokenizer, so the captured value is read
/// straight from what the buyer sees.
struct BTElementField: UIViewRepresentable {
    let field: UITextField
    let theme: PaypercutTheme

    func makeUIView(context: Context) -> UITextField {
        Self.applyColors(to: field, theme: theme)
        return field
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        Self.applyColors(to: uiView, theme: theme)
    }

    /// Typed text in the text colour; the placeholder (shown only while empty) dimmed.
    static func applyColors(to field: UITextField, theme: PaypercutTheme) {
        field.textColor = theme.textUIColor
        field.attributedPlaceholder = NSAttributedString(
            string: field.attributedPlaceholder?.string ?? field.placeholder ?? "",
            attributes: [.foregroundColor: theme.placeholderUIColor]
        )
    }
}

/// The manual-card form: card number on one row, expiry + CVC on the next. Invalid fields turn red
/// once blurred, with the matching messages stacked below.
struct CardFormView: View {
    @ObservedObject var elements: BasisTheoryCardElements
    let theme: PaypercutTheme
    let locale: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            bordered(isError: elements.numberError) { BTElementField(field: elements.numberField, theme: theme) }
            HStack(spacing: 12) {
                bordered(isError: elements.expiryError) { BTElementField(field: elements.expiryField, theme: theme) }
                bordered(isError: elements.cvcError) { BTElementField(field: elements.cvcField, theme: theme) }
            }
            // Messages sit below the fields in normal flow, so they wrap and never overlap a field.
            if !errorMessages.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(errorMessages, id: \.self) { message in
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var errorMessages: [String] {
        var messages: [String] = []
        if elements.numberError { messages.append(Localization.string("ppc.error.cardNumberInvalid", locale: locale)) }
        if elements.expiryError { messages.append(Localization.string("ppc.error.cardExpiryInvalid", locale: locale)) }
        if elements.cvcError { messages.append(Localization.string("ppc.error.cardCvcInvalid", locale: locale)) }
        return messages
    }

    private func bordered<Content: View>(isError: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(height: 48)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: theme.cornerRadius)
                    .stroke(isError ? Color.red : theme.outline, lineWidth: 1)
            )
    }
}
#endif
