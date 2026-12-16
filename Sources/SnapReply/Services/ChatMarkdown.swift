import Foundation

/// Renders the inline markdown the AI uses in chat answers (**bold**, *italic*, `code`, links) and keeps line breaks;
/// text that is not valid markdown is shown as is.
enum ChatMarkdown {
    static func attributed(_ s: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: options)) ?? AttributedString(s)
    }
}
