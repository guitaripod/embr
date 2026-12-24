import Foundation
import Testing

@testable import Embr

/// Sentences Embr puts together from two translations. Each half reads well alone, so only the whole shows a fault.
@Suite struct WholeSentenceTests {
    /// Prepositions that melt into the article after them, and those that lose their vowel, left apart.
    private nonisolated static let faults = [
        "pt-BR": #"(?i)\b(por|de|em) (o|a|os|as)\b"#, "es": #"(?i)\b(a|de) el\b"#,
        "fr": #"(?i)\b(à|de) (le|les)\b|\b(de|le|la|que) [aeiouéêh]"#, "it": #"(?i)\b(di|a|da|in|su) (il|lo|la|i|gli|le)\b"#,
        "de": #"(?i)\bfür (der|dem)\b"#,
    ]

    private nonisolated static let languages = ["da", "de", "en", "es", "fi", "fr", "is", "it", "ja", "ko", "nb", "pl", "pt-BR", "sv", "zh-Hans", "zh-Hant"]

    @Test(arguments: languages, [
        ("Thank you %@ for %@! 💜", ["the follow", "the sub", "the gifted sub", "the raid"], 1),
        ("Couldn't %@ — %@", ["ban", "unban", "time out", "delete the message"], 0),
    ])
    func aSentenceOfTwoTranslationsReadsAsOne(language: String, sentence: (key: String, parts: [String], place: Int)) throws {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let template = bundle.localizedString(forKey: sentence.key, value: nil, table: nil)
        for key in sentence.parts {
            let part = bundle.localizedString(forKey: key, value: nil, table: nil)
            let other = sentence.place == 1 ? "@ann" : "Twitch"
            let whole = String(format: template, sentence.place == 0 ? part : other, sentence.place == 0 ? other : part)
            #expect(whole.contains(part) && whole.contains(other), "\(language): \(whole)")
            #expect(whole.range(of: #"(?i)\b(\p{L}+) \1\b|  "#, options: .regularExpression) == nil, "\(language): \(whole)")
            guard let fault = Self.faults[language] else { continue }
            #expect(whole.range(of: fault, options: .regularExpression) == nil, "\(language): \(whole)")
        }
    }

    @Test(arguments: [
        ("en", "62% to level 4"), ("de", "62\u{00A0}% bis Level 4"), ("ja", "レベル 4 まで 62%"), ("ko", "레벨 4까지 62%"), ("zh-Hans", "62% 至 4 级"), ("zh-Hant", "62% 到等級 4"),
    ])
    func theHypeTrainsShareAndLevelKeepTheirPlaces(language: String, text: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(String(format: bundle.localizedString(forKey: "%lld%% to level %lld", value: nil, table: nil), 62, 4) == text)
    }

    @Test(arguments: [("en", "Donated $5 to Oxfam"), ("ja", "$5 を Oxfam に寄付"), ("zh-Hans", "向 Oxfam 捐赠了 $5"), ("zh-Hant", "向 Oxfam 捐贈了 $5")])
    func aDonationNamesTheMoneyAndTheCharityInTheirPlaces(language: String, text: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(String(format: bundle.localizedString(forKey: "Donated %@ to %@", value: nil, table: nil), "$5", "Oxfam") == text)
    }

    @Test(arguments: [("en", "2h\u{00A0}5m"), ("ja", "2時間5分"), ("zh-Hans", "2小时5分钟"), ("zh-Hant", "2小時5分鐘"), ("zh-TW", "2小時5分鐘")])
    func aLengthOfTimeNeverReadsAsATimeOfDay(locale: String, text: String) {
        #expect(ShortDuration.text(7_500, in: [.hour, .minute], locale: Locale(identifier: locale))?.replacingOccurrences(of: "\u{2060}", with: "") == text)
    }
}
