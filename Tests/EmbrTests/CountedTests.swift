import EmbrCore
import Foundation
import Testing

@testable import Embr

/// A count agrees with what it counts, from none to a million, in every language that has forms for it.
@MainActor
@Suite struct CountedTests {
    @Test func englishCountsOneAndMany() {
        #expect([0, 1, 312, 999, 1_000, 41_234].map(Counted.viewers) == ["0 viewers", "1 viewer", "312 viewers", "999 viewers", "1.0K viewers", "41.2K viewers"])
        #expect([1, 2, 1_500].map(Counted.votes) == ["1 vote", "2 votes", "1.5K votes"])
        #expect([1, 8].map(Counted.voters) == ["1 voter", "8 voters"])
        #expect([1, 3].map(Counted.followers) == ["1 follower", "3 followers"])
        #expect([1, 3].map(Counted.channels) == ["1 channel", "3 channels"])
        #expect([1, 3].map(Counted.views) == ["1 view", "3 views"])
        #expect([1, 3].map(Counted.ratings) == ["1 rating", "3 ratings"])
        #expect([1, 3].map(Counted.people) == ["1 person", "3 people"])
        #expect([1, 3].map(Counted.points) == ["1 point", "3 points"])
        #expect([1, 3].map(Counted.pts) == ["1 pt", "3 pts"])
        #expect([1, 3].map(Counted.watching) == ["1 watching", "3 watching"])
    }

    @Test(arguments: [
        ("de", "%lld views", 1, "1 Aufruf"), ("de", "%lld views", 0, "0 Aufrufe"), ("pl", "%lld votes", 1, "1 głos"), ("pl", "%lld votes", 3, "3 głosy"),
        ("pl", "%lld votes", 5, "5 głosów"), ("pl", "%lld votes", 22, "22 głosy"), ("is", "%lld viewers", 21, "21 áhorfandi"), ("is", "%lld viewers", 11, "11 áhorfendur"),
        ("fr", "%lld followers", 0, "0 follower"), ("fi", "%lld people", 4, "4 henkilöä"), ("de", "the %lld bits", 1, "das Bit"), ("de", "the %lld bits", 100, "die 100 Bits"),
        ("ja", "%lld votes", 1, "1票"), ("ko", "%lld viewers", 312, "시청자 312명"), ("zh-Hans", "%lld people", 2, "2 人"),
    ])
    func everyLanguageTakesItsOwnForm(language: String, key: String, count: Int, text: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(String(format: bundle.localizedString(forKey: key, value: nil, table: nil), locale: Locale(identifier: language), arguments: [count]) == text)
    }

    /// "Thank you for the 1 bits" went out into a streamer's chat.
    @Test func theThanksForOneBitNameOneBit() {
        func cheer(_ amount: Int) -> ActivityEntry {
            ActivityEntry(id: "cheer-\(amount)", channelID: "7", kind: .cheer, at: .now, userID: "1", userName: "ana", userLogin: "ana", amount: amount)
        }
        #expect(ActivityFormat.phrase(cheer(1)) == "Cheered 1 bit")
        #expect(ActivityFormat.phrase(cheer(1_500)) == "Cheered 1,500 bits")
        #expect(ActivityFormat.thanks(for: [cheer(1)]).contains("for the bit"))
        #expect(ActivityFormat.thanks(for: [cheer(100)]).contains("for the 100 bits"))
    }
}
