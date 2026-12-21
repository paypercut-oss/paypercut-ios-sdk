#if canImport(BasisTheoryElements)
import SwiftUI

/// A brand vector from the SDK's asset catalog (Brands.xcassets), scaled to a fixed height.
struct BrandImage: View {
    let name: String
    var height: CGFloat = 22
    var body: some View {
        Image(name, bundle: .module)
            .resizable()
            .scaledToFit()
            .frame(height: height)
    }
}

/// The Visa wordmark asset for the current colour scheme — a light variant on dark so it stays legible.
func ppcVisaLogoName(_ colorScheme: ColorScheme) -> String {
    colorScheme == .dark ? "ppc_visa_light" : "ppc_visa_logo"
}

/// Visa + Mastercard badges indicating the supported card networks.
struct CardBrandBadges: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(spacing: 6) {
            BrandImage(name: ppcVisaLogoName(colorScheme), height: 10)
            BrandImage(name: "ppc_mastercard_logo", height: 16)
        }
        .accessibilityHidden(true)
    }
}

/// The badge for a single (saved) card brand — Visa / Mastercard as brand wordmarks, anything else
/// as a text label.
struct CardBrandBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let brand: String?
    var body: some View {
        switch brand?.lowercased() {
        case "visa":
            // Short wordmark — nudge down slightly so it optically centers on the row text.
            BrandImage(name: ppcVisaLogoName(colorScheme), height: 10)
                .offset(y: 1)
        case "mastercard", "master card":
            BrandImage(name: "ppc_mastercard_logo", height: 16)
        default:
            Text((brand ?? "Card").capitalized).font(.subheadline.weight(.medium))
        }
    }
}

/// The buyer-facing "save card for future payments" checkbox shown inside the card form. The whole
/// row is tappable; the box tints with the brand colour when checked.
struct SaveCardCheckbox: View {
    let label: String
    @Binding var isOn: Bool
    let tint: Color
    /// Primary text colour for the checkbox label (the sheet's `onSurface`).
    let onSurface: Color
    var font: Font = .footnote

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .imageScale(.large)
                    .foregroundStyle(isOn ? tint : Color.secondary)
                Text(label)
                    .font(font)
                    .foregroundStyle(onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// The billing-address form shown in the card flow when billing collection is enabled. Fields:
/// country, line 1, line 2 (optional), postal code, city.
struct BillingForm: View {
    @Binding var form: BillingAddressForm
    /// Collapsed (summary + Edit) only when a complete address was pre-filled at init.
    @Binding var expanded: Bool
    let theme: PaypercutTheme
    let t: (String) -> String
    @FocusState private var focused: BillingAddressForm.Field?
    @State private var lastFocused: BillingAddressForm.Field?

    /// A one-line summary of the pre-filled address for the collapsed state.
    private var summary: String {
        [form.line1, form.line2, form.postalCode, form.city, Self.name(for: form.country) ?? form.country]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// ISO region codes with their localized names, sorted for the country menu.
    private static let countries: [(code: String, name: String)] = Locale.isoRegionCodes
        .compactMap { code in
            Locale.current.localizedString(forRegionCode: code).map { (code, $0) }
        }
        .sorted { $0.name < $1.name }

    private static func name(for code: String) -> String? {
        Locale.current.localizedString(forRegionCode: code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Button { expanded.toggle() } label: {
                    HStack {
                        Text(t("ppc.billingHeader")).font(theme.font(.subheadline)).fontWeight(.medium)
                            .foregroundStyle(theme.onSurface)
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if form.showsIncompleteHint {
                    Text(t("ppc.billingIncomplete")).font(.footnote).foregroundStyle(.red)
                }
            }
            if expanded {
                withRequiredHint(.country) { countryMenu }
                field(.line1, t("ppc.billingLine1"), content: .fullStreetAddress)
                field(.line2, t("ppc.billingLine2"), content: .streetAddressLine2)
                HStack(alignment: .top, spacing: 12) {
                    field(.postalCode, t("ppc.billingPostalCode"), content: .postalCode)
                    field(.city, t("ppc.billingCity"), content: .addressCity)
                }
            } else {
                Text(summary)
                    .font(theme.font(.footnote))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: focused) { newValue in
            if let previous = lastFocused, previous != newValue { form.leave(previous) }
            lastFocused = newValue
        }
    }

    private var countryMenu: some View {
        Menu {
            ForEach(Self.countries, id: \.code) { entry in
                Button(entry.name) { form.country = entry.code }
            }
        } label: {
            HStack {
                Text(form.country.isEmpty ? BillingAddressForm.Field.country.placeholder(t("ppc.billingCountry")) : (Self.name(for: form.country) ?? form.country))
                    .font(theme.font(.body))
                    .foregroundStyle(form.country.isEmpty ? theme.placeholder : theme.onSurface)
                Spacer()
                Image(systemName: "chevron.down").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(height: 48)
            .background(border(for: .country))
        }
        .accessibilityLabel(Text(t("ppc.billingCountry")))
        .accessibilityValue(Text(form.country.isEmpty ? "" : (Self.name(for: form.country) ?? form.country)))
    }

    private func field(_ field: BillingAddressForm.Field, _ placeholder: String, content: UITextContentType) -> some View {
        withRequiredHint(field) {
            TextField("", text: $form[field])
                .sheetTextInput(field.placeholder(placeholder), isEmpty: form[field].isEmpty, theme: theme, accessibilityLabel: placeholder)
                .textContentType(content)
                .focused($focused, equals: field)
                .padding(.horizontal, 12).frame(height: 48)
                .background(border(for: field))
        }
    }

    private func border(for field: BillingAddressForm.Field) -> some View {
        RoundedRectangle(cornerRadius: theme.cornerRadius)
            .stroke(form.showsError(field) ? Color.red : theme.outline, lineWidth: 1)
    }

    private func withRequiredHint<Content: View>(_ field: BillingAddressForm.Field, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            content()
            if form.showsError(field) {
                Text(t("ppc.billingFieldRequired")).font(.footnote).foregroundStyle(.red)
            }
        }
    }
}

extension View {
    /// Styles a `TextField` created with an empty title: body font, typed text in the text colour, and
    /// `placeholder` in the dimmed placeholder colour while the field is empty. `accessibilityLabel`
    /// (default: the placeholder) is the field's spoken label.
    func sheetTextInput(_ placeholder: String, isEmpty: Bool, theme: PaypercutTheme, accessibilityLabel: String? = nil) -> some View {
        font(theme.font(.body))
            .foregroundStyle(theme.onSurface)
            .accessibilityLabel(Text(accessibilityLabel ?? placeholder))
            .overlay(alignment: .leading) {
                if isEmpty {
                    Text(placeholder)
                        .font(theme.font(.body))
                        .foregroundStyle(theme.placeholder)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// A hairline rule with a centered label — e.g. "or pay with" between the wallet and card sections.
struct OrSeparator: View {
    let text: String
    let outline: Color
    var body: some View {
        HStack(spacing: 8) {
            rule
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize()
            rule
        }
    }
    private var rule: some View { Rectangle().fill(outline).frame(height: 1) }
}

/// "Payment secured and powered by [Paypercut logo]" with a Privacy Policy link. The logo has light
/// and dark variants and follows the sheet's colour scheme automatically.
struct SheetFooter: View {
    let locale: String?
    let brand: Color
    @Environment(\.colorScheme) private var colorScheme
    private let privacyURL = URL(string: "https://paypercut.com/privacy-policy")!

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image("ppc_lock", bundle: .module)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 11)
                    .foregroundStyle(.secondary)
                Text(Localization.string("ppc.footerPoweredBy", locale: locale))
                    .font(.caption2).foregroundStyle(.secondary)
                Image("ppc_logo_footer", bundle: .module)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 10)
            }
            Link(Localization.string("ppc.footerPrivacy", locale: locale), destination: privacyURL)
                .font(.caption2)
                // Dark theme: brand colour (matches the Pay button); light theme: primary text so it
                // stays readable on the light background.
                .tint(colorScheme == .dark ? brand : .primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}
#endif
