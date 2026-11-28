import MobyCore
import SwiftUI
import UIKit

/// Asks for a link's address. See SPECIFICATIONS.md section 8, "Formatting".
struct LinkRequest: Identifiable {
    let id = UUID()
    /// The link being changed, or "" for a new one.
    let url: String
    /// Whether the link can be removed.
    let canRemove: Bool
    let apply: (_ url: String) -> Void
    let remove: () -> Void
}

/// The description field when the site keeps formatting: a text view with
/// bold, italic, underline, strikethrough and links. Selecting text adds a
/// Format menu to the system's edit menu, with the styles the site offers.
///
/// Styles are kept in attributes of their own, and the fonts and lines that
/// show them are drawn from those, so what's saved never depends on fonts.
struct FormattedTextEditor: UIViewRepresentable {
    /// The description when the editor opens. Afterwards the text view holds
    /// it, and reports each change.
    let initial: RichDocument
    let tags: RichTags
    let onChange: (RichDocument) -> Void
    let onLink: (LinkRequest) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FormattedTextView {
        let view = FormattedTextView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.accessibilityLabel = "What's happening?"
        view.accessibilityIdentifier = "description"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.attributedText = Formatting.attributed(initial)
        view.typingAttributes = Formatting.visual([:])
        view.inputAccessoryView = context.coordinator.makeDoneBar()
        context.coordinator.textView = view
        return view
    }

    func updateUIView(_ view: FormattedTextView, context: Context) {
        context.coordinator.parent = self
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: FormattedTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        // At least four lines, like the plain description field.
        let minimum = ceil(UIFont.preferredFont(forTextStyle: .body).lineHeight * 4)
        return CGSize(width: width, height: max(fitted.height, minimum))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: FormattedTextEditor
        weak var textView: FormattedTextView?

        init(_ parent: FormattedTextEditor) {
            self.parent = parent
        }

        /// A Done button above the keyboard, as the other fields have: the
        /// description is multi-line, so Return can't close the keyboard.
        func makeDoneBar() -> UIToolbar {
            let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
            toolbar.items = [
                .flexibleSpace(),
                UIBarButtonItem(title: "Done", primaryAction: UIAction { [weak self] _ in
                    self?.textView?.resignFirstResponder()
                }),
            ]
            toolbar.sizeToFit()
            return toolbar
        }

        // MARK: Edit menu

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            var items: [UIMenuElement] = []
            if range.length > 0 {
                for style in parent.tags.styles {
                    items.append(UIAction(title: Formatting.label(style), image: UIImage(systemName: Formatting.symbol(style)),
                                          state: isActive(style.key, in: range) ? .on : .off) { [weak self] _ in
                        self?.toggle(style)
                    })
                }
                if parent.tags.offersLinks {
                    items.append(UIAction(title: "Link", image: UIImage(systemName: "link")) { [weak self] _ in
                        self?.requestLink()
                    })
                }
            } else if parent.tags.offersLinks, link(at: range.location) != nil {
                // With the cursor in a link, it can be changed or removed.
                items.append(UIAction(title: "Edit Link", image: UIImage(systemName: "link")) { [weak self] _ in
                    self?.requestLink()
                })
            }
            guard !items.isEmpty else { return nil }
            var children = suggestedActions
            // After the standard edit commands, as Notes has it.
            children.insert(UIMenu(title: "Format", children: items), at: min(1, children.count))
            return UIMenu(children: children)
        }

        /// Whether all of a range has an attribute.
        private func isActive(_ key: NSAttributedString.Key, in range: NSRange) -> Bool {
            guard let storage = textView?.textStorage, range.length > 0 else { return false }
            var all = true
            storage.enumerateAttribute(key, in: range) { value, _, stop in
                if !Formatting.isOn(value) { all = false; stop.pointee = true }
            }
            return all
        }

        // MARK: Styles

        /// Adds a style to the selection, or removes it if all of the
        /// selection has it.
        func toggle(_ style: TextStyle) {
            guard let view = textView, parent.tags.offers(style) else { return }
            let range = view.selectedRange
            guard range.length > 0 else { return }
            let storage = view.textStorage
            storage.beginEditing()
            if isActive(style.key, in: range) {
                storage.removeAttribute(style.key, range: range)
            } else {
                storage.addAttribute(style.key, value: true, range: range)
            }
            Formatting.restyle(storage, in: range)
            storage.endEditing()
            view.selectedRange = range
            changed()
        }

        /// Adds a link to the selection, or changes the one the cursor is in.
        func requestLink() {
            guard let view = textView, parent.tags.offersLinks else { return }
            var range = view.selectedRange
            var existing: String?
            if range.length > 0 {
                // The selection's link, if all of it has the same one.
                var links = Set<String>()
                var unlinked = false
                view.textStorage.enumerateAttribute(.mobyLink, in: range) { value, _, _ in
                    if let link = Formatting.link(value) { links.insert(link) } else { unlinked = true }
                }
                if !unlinked && links.count == 1 { existing = links.first }
            } else if let (link, linkRange) = link(at: range.location) {
                existing = link
                range = linkRange
            } else {
                return
            }
            let target = range
            parent.onLink(LinkRequest(
                url: existing ?? "",
                canRemove: existing != nil,
                apply: { [weak self] url in self?.setLink(url, on: target) },
                remove: { [weak self] in self?.setLink(nil, on: target) }
            ))
        }

        /// The link around a cursor position, including right after its end,
        /// and its range.
        private func link(at location: Int) -> (String, NSRange)? {
            guard let storage = textView?.textStorage, location > 0, location <= storage.length else { return nil }
            var range = NSRange()
            let all = NSRange(location: 0, length: storage.length)
            guard let link = Formatting.link(storage.attribute(.mobyLink, at: location - 1, longestEffectiveRange: &range, in: all)) else { return nil }
            return (link, range)
        }

        private func setLink(_ url: String?, on range: NSRange) {
            guard let view = textView, range.length > 0, NSMaxRange(range) <= view.textStorage.length else { return }
            let storage = view.textStorage
            storage.beginEditing()
            if let url { storage.addAttribute(.mobyLink, value: url, range: range) } else { storage.removeAttribute(.mobyLink, range: range) }
            Formatting.restyle(storage, in: range)
            storage.endEditing()
            view.becomeFirstResponder()
            view.selectedRange = range
            changed()
        }

        // MARK: Changes

        /// Text typed right after a link isn't part of it, though it would
        /// otherwise take the link from the text before it.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            let storage = textView.textStorage
            guard !text.isEmpty, range.location > 0, range.location <= storage.length,
                  let link = Formatting.link(storage.attribute(.mobyLink, at: range.location - 1, effectiveRange: nil)) else { return true }
            let end = NSMaxRange(range)
            let next = end < storage.length ? Formatting.link(storage.attribute(.mobyLink, at: end, effectiveRange: nil)) : nil
            if next != link {
                // "" rather than removing the key, which doesn't stay removed.
                var attributes = textView.typingAttributes
                attributes[.mobyLink] = ""
                textView.typingAttributes = Formatting.visual(attributes)
            }
            return true
        }

        private func changed() {
            guard let view = textView else { return }
            parent.onChange(Formatting.document(view.textStorage))
            view.invalidateIntrinsicContentSize()
        }

        func textViewDidChange(_ textView: UITextView) {
            changed()
        }
    }
}

/// The text view, with keyboard shortcuts for the styles, and paste as plain
/// text.
final class FormattedTextView: UITextView {
    weak var coordinator: FormattedTextEditor.Coordinator?

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: "Bold", action: #selector(boldCommand), input: "b", modifierFlags: .command),
            UIKeyCommand(title: "Italic", action: #selector(italicCommand), input: "i", modifierFlags: .command),
            UIKeyCommand(title: "Underline", action: #selector(underlineCommand), input: "u", modifierFlags: .command),
            UIKeyCommand(title: "Link", action: #selector(linkCommand), input: "k", modifierFlags: .command),
        ]
    }

    @objc private func boldCommand() { coordinator?.toggle(.bold) }
    @objc private func italicCommand() { coordinator?.toggle(.italic) }
    @objc private func underlineCommand() { coordinator?.toggle(.underline) }
    @objc private func linkCommand() { coordinator?.requestLink() }

    // The system's own style commands set fonts, not the app's styles.
    override func toggleBoldface(_ sender: Any?) { coordinator?.toggle(.bold) }
    override func toggleItalics(_ sender: Any?) { coordinator?.toggle(.italic) }
    override func toggleUnderline(_ sender: Any?) { coordinator?.toggle(.underline) }

    /// Pasted text takes the styles at the cursor.
    override func paste(_ sender: Any?) {
        guard let text = UIPasteboard.general.string else { return }
        insertText(text)
    }
}

extension NSAttributedString.Key {
    static let mobyBold = NSAttributedString.Key("org.mobyapp.bold")
    static let mobyItalic = NSAttributedString.Key("org.mobyapp.italic")
    static let mobyUnderline = NSAttributedString.Key("org.mobyapp.underline")
    static let mobyStrikethrough = NSAttributedString.Key("org.mobyapp.strikethrough")
    /// The link's address.
    static let mobyLink = NSAttributedString.Key("org.mobyapp.link")
}

extension TextStyle {
    var key: NSAttributedString.Key {
        switch self {
        case .bold: .mobyBold
        case .italic: .mobyItalic
        case .underline: .mobyUnderline
        case .strikethrough: .mobyStrikethrough
        }
    }
}

/// Converts between descriptions and the text view's attributed text.
enum Formatting {
    static func symbol(_ style: TextStyle) -> String {
        switch style {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        }
    }

    static func label(_ style: TextStyle) -> String {
        switch style {
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strikethrough: "Strikethrough"
        }
    }

    static func attributed(_ document: RichDocument) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, paragraph) in document.paragraphs.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n", attributes: visual([:]))) }
            for span in paragraph {
                var attributes: [NSAttributedString.Key: Any] = [:]
                for style in span.styles { attributes[style.key] = true }
                if let link = span.link { attributes[.mobyLink] = link }
                result.append(NSAttributedString(string: span.text, attributes: visual(attributes)))
            }
        }
        return result
    }

    static func document(_ text: NSAttributedString) -> RichDocument {
        var paragraphs: [[RichSpan]] = [[]]
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let styles = Set(TextStyle.allCases.filter { isOn(attributes[$0.key]) })
            let link = link(attributes[.mobyLink])
            let lines = (text.string as NSString).substring(with: range).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                if index > 0 { paragraphs.append([]) }
                guard !line.isEmpty else { continue }
                let span = RichSpan(line, styles: styles, link: link)
                if let last = paragraphs[paragraphs.count - 1].last, last.styles == styles, last.link == link {
                    paragraphs[paragraphs.count - 1][paragraphs[paragraphs.count - 1].count - 1].text += line
                } else {
                    paragraphs[paragraphs.count - 1].append(span)
                }
            }
        }
        return RichDocument(paragraphs.filter { !$0.isEmpty })
    }

    /// Adds the font, lines and colour that show the styles in `attributes`.
    static func visual(_ attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var result = attributes
        let body = UIFont.preferredFont(forTextStyle: .body)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if isOn(attributes[.mobyBold]) { traits.insert(.traitBold) }
        if isOn(attributes[.mobyItalic]) { traits.insert(.traitItalic) }
        result[.font] = body.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: 0) } ?? body
        let link = link(attributes[.mobyLink]) != nil
        result[.underlineStyle] = isOn(attributes[.mobyUnderline]) || link ? NSUnderlineStyle.single.rawValue : 0
        result[.strikethroughStyle] = isOn(attributes[.mobyStrikethrough]) ? NSUnderlineStyle.single.rawValue : 0
        result[.foregroundColor] = link ? UIColor(Color.mobyAction) : UIColor.label
        return result
    }

    /// Redraws the styles in part of the text.
    static func restyle(_ storage: NSMutableAttributedString, in range: NSRange) {
        storage.enumerateAttributes(in: range) { attributes, run, _ in
            storage.setAttributes(visual(attributes), range: run)
        }
    }

    /// Whether a style attribute's value turns it on.
    static func isOn(_ value: Any?) -> Bool {
        (value as? Bool) == true || (value as? NSNumber)?.boolValue == true
    }

    /// A link attribute's address, or nil for none.
    static func link(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Asks for a link's address, in a sheet just tall enough for the field,
/// like the alt text sheet.
struct LinkSheet: View {
    let request: LinkRequest
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                TextField("URL", text: $url, prompt: Text("example.com"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .onSubmit(done)
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel("URL")
                    .accessibilityIdentifier("linkUrl")
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if request.canRemove {
                    Button("Remove link", role: .destructive) {
                        request.remove()
                        dismiss()
                    }
                    .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle("Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
            }
        }
        .onAppear {
            url = request.url
            focused = true
        }
        // Just tall enough for the field, so it sits right above the keyboard.
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }

    private var height: CGFloat {
        108 + (error == nil ? 0 : 24) + (request.canRemove ? 52 : 0)
    }

    private func done() {
        guard let link = RichText.normalizeLink(url) else {
            error = "Enter a web address."
            return
        }
        request.apply(link)
        dismiss()
    }
}
