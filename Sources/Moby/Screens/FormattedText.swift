import MobyCore
import SwiftUI

/// Descriptions with their formatting, for display. See SPECIFICATIONS.md
/// section 8, "Displaying".
enum FormattedText {
    /// A description as styled text, with only the formatting the site keeps.
    /// Links are shown in the app's link colour, but aren't tappable.
    static func attributed(_ description: String, info: DescriptionInfo) -> AttributedString {
        guard info.html else { return AttributedString(description) }
        let document = RichText.display(description, tags: info.richTags)
        var result = AttributedString()
        for (index, paragraph) in document.paragraphs.enumerated() {
            if index > 0 { result += AttributedString("\n") }
            for span in paragraph {
                result += attributed(span)
            }
        }
        return result
    }

    static func attributed(_ span: RichSpan) -> AttributedString {
        var text = AttributedString(span.text)
        var intent: InlinePresentationIntent = []
        if span.styles.contains(.bold) { intent.insert(.stronglyEmphasized) }
        if span.styles.contains(.italic) { intent.insert(.emphasized) }
        if span.styles.contains(.strikethrough) { intent.insert(.strikethrough) }
        if !intent.isEmpty { text.inlinePresentationIntent = intent }
        if span.styles.contains(.underline) || span.link != nil { text.underlineStyle = .single }
        if span.link != nil { text.foregroundColor = .mobyAction }
        return text
    }
}
