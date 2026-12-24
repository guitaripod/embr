import Foundation

extension String {
    /// What somebody wrote, between the quotation marks of the viewer's language.
    var quoted: String { String(localized: "“\(self)”", comment: "What somebody wrote in chat, in the language's own quotation marks") }
}
