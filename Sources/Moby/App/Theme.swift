import SwiftUI
import UIKit

/// The app's colors, which adapt to light and dark mode so actions stay
/// legible. See SPECIFICATIONS.md section 15.
extension Color {
    /// Actions, links and icons: back, edit, settings, log out, and so on.
    /// Very light gray on dark backgrounds and dark gray on light ones, as the
    /// Android app's toolbar icons and text buttons are.
    static let mobyAction = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xE3 / 255, green: 0xE3 / 255, blue: 0xE3 / 255, alpha: 1)
            : UIColor(red: 0x1F / 255, green: 0x1F / 255, blue: 0x1F / 255, alpha: 1)
    })

    /// The brand blue, for filled buttons and switches. Dark blue on light
    /// backgrounds (about 7:1 against white); light blue on dark ones (about
    /// 12:1 against black).
    static let mobyAccent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xA8 / 255, green: 0xC8 / 255, blue: 0xFF / 255, alpha: 1)
            : UIColor(red: 0x1E / 255, green: 0x5A / 255, blue: 0xA8 / 255, alpha: 1)
    })

    /// Text and icons on a filled accent background: white on the dark blue,
    /// dark navy on the light blue.
    static let mobyOnAccent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x0A / 255, green: 0x2A / 255, blue: 0x55 / 255, alpha: 1)
            : .white
    })
}

/// A filled button whose label keeps enough contrast in both modes.
struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.mobyOnAccent)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Color.mobyAccent.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var mobyProminent: ProminentButtonStyle { ProminentButtonStyle() }
}

extension View {
    /// Gives an icon button at least the 44-point touch area Apple recommends.
    func touchTarget(width: CGFloat = 44, height: CGFloat = 44) -> some View {
        frame(minWidth: width, minHeight: height).contentShape(Rectangle())
    }
}

/// A floating, fully rounded button in the lower right, such as New post.
struct FloatingPillButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage).labelStyle(.titleAndIcon)
                .font(.body.weight(.semibold))
                .padding(.horizontal, 20)
                .frame(minHeight: 56)
                .foregroundStyle(Color.mobyOnAccent)
                .background(Color.mobyAccent, in: Capsule())
                .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
    }
}

extension View {
    /// Shows a full-width prominent button as its own row in a form, without
    /// the row's background, like Android's filled buttons.
    func prominentFormRow() -> some View {
        buttonStyle(.mobyProminent)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
    }

    /// Shows a link or button in a form without the row's background or
    /// separator, like Android's text and outlined buttons below a form.
    ///
    /// - Parameter isLink: Whether it's a text link, which lines up with the
    ///   text in rows and footers. Buttons fill the form's width.
    func plainFormRow(isLink: Bool = false) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: isLink ? 20 : 0, bottom: 6, trailing: 0))
    }
}

/// A form section's heading: bold and in sentence case, as in the Android app,
/// rather than iOS's small capitals.
struct SectionHeading<Icon: View>: View {
    let title: String
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        Label { Text(title) } icon: { icon() }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .textCase(nil)
    }
}

extension SectionHeading where Icon == EmptyView {
    init(_ title: String) {
        self.title = title
        self.icon = { EmptyView() }
    }
}

extension SectionHeading where Icon == Image {
    init(_ title: String, systemImage: String) {
        self.title = title
        self.icon = { Image(systemName: systemImage) }
    }
}
