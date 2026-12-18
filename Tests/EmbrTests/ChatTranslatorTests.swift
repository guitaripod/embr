import Foundation
import Testing
@testable import Embr

@MainActor
@Suite struct ChatTranslatorTests {
    private let english = Locale.Language(identifier: "en")

    @Test func tellsAForeignLanguageApart() {
        let spanish = ChatTranslator.foreignLanguage(of: "qué buena jugada, no lo puedo creer", target: english)
        #expect(spanish?.languageCode?.identifier == "es")
        let german = ChatTranslator.foreignLanguage(of: "das war wirklich unglaublich gut gespielt", target: english)
        #expect(german?.languageCode?.identifier == "de")
    }

    @Test func leavesTheViewersOwnLanguageAlone() {
        #expect(ChatTranslator.foreignLanguage(of: "the music is perfect tonight everyone", target: english) == nil)
        #expect(ChatTranslator.foreignLanguage(of: "the music is perfect tonight", target: Locale.Language(identifier: "en-GB")) == nil)
    }

    @Test func namesTheLanguageInTheViewersOwn() {
        let name = ChatTranslator(target: english).name(of: Locale.Language(identifier: "es"))
        #expect(name.isEmpty == false)
        #expect(name != "es")
    }
}
