import Foundation
import Testing
import UIKit

@testable import Embr

/// Numbers, dates and quotations as each language writes them, wherever Embr puts them on screen.
@MainActor
@Suite struct NumberWordsTests {
    private nonisolated static let languages = ["da", "de", "en", "es", "fi", "fr", "is", "it", "ja", "ko", "nb", "pl", "pt-BR", "sv", "zh-Hans", "zh-Hant"]

    @Test(arguments: [
        ("en-US", ["312", "1.2K", "41.2K", "312.5K", "1.0M", "1.2M"]), ("de-DE", ["312", "1,2K", "41,2K", "312,5K", "1,0M", "1,2M"]),
        ("ja-JP", ["312", "1,234", "4.1万", "31.2万", "100万", "123.5万"]), ("ko-KR", ["312", "1,234", "4.1만", "31.2만", "100만", "123.5만"]),
        ("zh-Hans-CN", ["312", "1,234", "4.1万", "31.2万", "100万", "123.5万"]), ("zh-Hant-TW", ["312", "1,234", "4.1萬", "31.2萬", "100萬", "123.5萬"]),
    ])
    func aCountIsShortInTheLanguagesOwnUnits(locale: String, texts: [String]) {
        #expect([312, 1_234, 41_234, 312_460, 999_990, 1_234_567].map { ShortNumber.text($0, locale: Locale(identifier: locale)) } == texts)
    }

    @Test(arguments: [
        ("fyrir 40 mín.", "fyrir~40~mín."), ("2 klst. og 14 mín.", "2~klst. og~14~mín."), ("Innrás með 312", "Innrás með~312"), ("41,2K Aufrufe", "41,2K~Aufrufe"),
        ("No numbers at all", "No numbers at all"), ("", ""), (" 7 ", "~7~"), ("a · 3 b", "a · 3~b"), ("40", "40"), ("90 s Pause~· 2 übrig", "90~s Pause~· 2~übrig"),
        ("Hintergrundaktualisierungen 3", "Hintergrundaktualisierungen 3"), ("1 2 3 4 5 6 7 8 9 10 11 12", "1~2~3~4~5~6~7~8~9 10~11~12"),
        ("von 20,4K gestiegen", "von 20,4K~gestiegen"), ("Quedan 2 aplazamientos", "Quedan 2~aplazamientos"), ("2 Std., 8 Min. übrig", "2~Std.,~8~Min. übrig"),
        ("since 12 Mar 2026, 41 days", "since~12~Mar~2026, 41~days"), ("Clip 3 of 12", "Clip~3~of~12"),
        ("2,3K visualizaciones", "2,3K visualizaciones"), ("視聴者4.1万人", "視聴者4.1^万^人"), ("클립 3개 · 26분", "클립~3^개~· 26^분"),
    ])
    func aNumberStaysBesideWhatItCounts(words: String, held: String) {
        let words = words.replacingOccurrences(of: "~", with: "\u{00A0}")
        #expect(words.holdingNumbers == held.replacingOccurrences(of: "~", with: "\u{00A0}").replacingOccurrences(of: "^", with: "\u{2060}"))
        #expect(words.holdingNumbers.holdingNumbers == words.holdingNumbers)
        #expect([words].dotted == words.holdingNumbers)
    }

    @Test func aProductsNameOfTwoWordsStaysOnOneLine() {
        #expect("Den virker også på Apple TV.".holdingNames == "Den virker også på Apple\u{00A0}TV.")
        #expect("Studio Pro auf iPhone und Apple TV".holdingNames == "Studio\u{00A0}Pro auf iPhone und Apple\u{00A0}TV")
    }

    /// A Korean name and the particle or the honour behind it are one word, so that no line begins with "님이" alone. What is
    /// sent to chat holds no joiner.
    @Test func aKoreanNameIsWrittenTogetherWithItsHonour() throws {
        let bundle = try #require(Bundle.main.path(forResource: "ko", ofType: "lproj").flatMap(Bundle.init(path:)))
        let table = try #require(bundle.path(forResource: "Localizable", ofType: "strings").flatMap { NSDictionary(contentsOfFile: $0) as? [String: String] })
        #expect(table.count > 1000)
        let loose = table.filter { $0.value.range(of: #"@( 님|님|에|의|을|를|로|\(으\)로|부터|쯤|처럼)"#, options: .regularExpression) != nil }
        #expect(loose.keys.allSatisfy { $0.hasPrefix("Thank you") || $0.hasPrefix("the ") }, "\(loose)")
        let sent = table.filter { $0.key.hasPrefix("Thank you") || $0.key.hasPrefix("the ") }
        #expect(sent.count > 4)
        #expect(sent.values.allSatisfy { !$0.contains("\u{2060}") && !$0.contains("\u{00A0}") })
    }

    @Test func aSpaceDividesSentencesOnlyWhereTheirStopBringsNone() {
        #expect(["You wore a beam today.", "One purchase."].sentences == "You wore a beam today. One purchase.")
        #expect(["今日はもう使いました。", "一度だけの購入です。"].sentences == "今日はもう使いました。一度だけの購入です。")
        #expect(["「流星」！", "50 回"].sentences == "「流星」！50 回")
        #expect(["Alone."].sentences == "Alone.")
        #expect([String]().sentences.isEmpty)
    }

    @Test(arguments: languages)
    func noLineBreaksInsideATimeAgoOrALength(language: String) {
        let locale = Locale(identifier: language), font = UIFont.systemFont(ofSize: 12, weight: .medium)
        func expectWhole(_ words: String) {
            let narrow = words.width(in: font) + 4
            for width in stride(from: narrow, through: narrow + 90, by: 6) {
                #expect(words.lines(behind: "Just Chatting\u{00A0}· ", font: font, width: width) == 1, "\(language): \(words) at \(width)")
            }
        }
        for style in [RelativeDateTimeFormatter.DateTimeStyle.numeric, .named] {
            let formatter = TimeAgo.formatter(style, locale: locale)
            for seconds: TimeInterval in [60, 2_400, 10_800, 432_000, 1_814_400, 34_560_000] {
                expectWhole(formatter.localizedString(fromTimeInterval: -seconds).unbroken)
            }
        }
        for seconds: TimeInterval in [150, 8_040, 100_800] {
            let words = ShortDuration.text(seconds, in: [.day, .hour, .minute, .second], locale: locale) ?? ""
            #expect(words.range(of: #"\d \S"#, options: .regularExpression) == nil, "\(language): \(words)")
            if words.replacingOccurrences(of: "\u{2060}", with: "").count <= 14 { expectWhole(words) }
        }
    }

    @Test(arguments: [
        ("en", "“hi”"), ("de", "„hi“"), ("da", "»hi«"), ("fr", "«\u{00A0}hi\u{00A0}»"), ("ja", "「hi」"), ("is", "„hi“"), ("pl", "„hi”"), ("sv", "”hi”"),
    ])
    func aQuotationWearsTheLanguagesOwnMarks(language: String, text: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(String(format: bundle.localizedString(forKey: "“%@”", value: nil, table: nil), "hi") == text)
    }

    @Test(arguments: [("da", "S"), ("is", "S"), ("fr", "D"), ("en", "S"), ("pl", "N")])
    func aDayThatHeadsAListBeginsWithACapital(language: String, letter: String) {
        let sunday = Date(timeIntervalSince1970: 1_797_800_000)
        let style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day().locale(Locale(identifier: language))
        #expect(sunday.formatted(style.atLineStart).hasPrefix(letter))
    }

    @Test(arguments: languages)
    func aPercentageLooksTheSameInASentenceAsAlone(language: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let alone = ShortNumber.percent(62, locale: Locale(identifier: language)).replacingOccurrences(of: "\u{202F}", with: "\u{00A0}")
        for (key, values) in [
            ("%@ leads · %lld%%", ["Ann", 62]), ("%@ wins with %lld%%", ["Ann", 62]), ("Tied at %lld%%", [62]), ("%lld%% to level %lld", [62, 4]),
            ("Save %lld%%", [62]), ("Save %lld%% against monthly", [62]),
        ] as [(String, [any CVarArg])] {
            let sentence = String(format: bundle.localizedString(forKey: key, value: nil, table: nil), arguments: values)
            #expect(sentence.contains(alone), "\(language): \(sentence)")
        }
    }

    @Test func aSpeedIsWrittenWithATimesSign() {
        let comma = Locale.current.decimalSeparator ?? "."
        #expect(TimesText.text(2) == "2×")
        #expect(TimesText.text(1.25) == "1\(comma)25×")
        #expect(TimesText.text(1, decimals: 2...2) == "1\(comma)00×")
    }

    @Test func theTagOnAPictureIsAsWideAsItsWord() {
        let tag = PaddedTagLabel()
        tag.font = .systemFont(ofSize: 10, weight: .heavy)
        tag.text = "Í BEINNI"
        let word = ("Í BEINNI" as NSString).size(withAttributes: [.font: tag.font as Any]).width
        #expect(tag.intrinsicContentSize.width >= word + 10)
        let narrow = tag.intrinsicContentSize.width
        tag.padding = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        #expect(tag.intrinsicContentSize.width == narrow + 14)
    }
}
