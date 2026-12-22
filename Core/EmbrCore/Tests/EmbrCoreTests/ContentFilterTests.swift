import Testing
@testable import EmbrCore

@Suite struct ContentFilterTests {
    private let filter = ContentFilter()

    @Test func mutedNordicWordsMatchTheirAsciiSpelling() {
        let muted = ContentFilter(userTerms: ["spøiler", "þáttur", "lærer"], includeDefaultList: false)
        #expect(muted.shouldHide("ingen spoiler her"))
        #expect(muted.shouldHide("nyr thattur i kvold"))
        #expect(muted.shouldHide("min laerer sa det"))
        #expect(!muted.shouldHide("god stream i aften"))
    }

    @Test func allowsCleanMessages() {
        #expect(!filter.shouldHide("great stream today, love the gameplay"))
        #expect(!filter.shouldHide("PogChamp that was insane"))
        #expect(!filter.shouldHide(""))
    }

    @Test func hidesSevereSlurEmbeddedInSentence() {
        #expect(filter.shouldHide("you are such a faggot lol"))
        #expect(filter.shouldHide("retard"))
    }

    @Test func doesNotHideBenignWordsContainingATerm() {
        for word in ["classic", "assassin", "grape", "grapes", "therapist", "scrape",
                     "class", "kiss", "cockburn", "scunthorpe", "encyclopedia"] {
            #expect(!filter.shouldHide("what a \(word) moment"), "false positive on \(word)")
        }
    }

    @Test func doesNotHideShorterWordsThatCollapseOntoATerm() {
        for word in ["con", "cons", "icon", "bacon", "second", "gok"] {
            #expect(!filter.shouldHide("pros and \(word) here"), "false positive on \(word)")
        }
    }

    @Test func defeatsLeetspeakObfuscation() {
        #expect(filter.shouldHide("n1gg3r"))
        #expect(filter.shouldHide("f4ggot"))
        #expect(filter.shouldHide("f@g"))
    }

    @Test func defeatsCharacterElongation() {
        #expect(filter.shouldHide("niiiggerrr"))
        #expect(filter.shouldHide("faaaggg"))
    }

    @Test func userKeywordsHideMatchingMessages() {
        let custom = ContentFilter(userTerms: ["spoiler"], includeDefaultList: false)
        #expect(custom.shouldHide("big SPOILER ahead"))
        #expect(!custom.shouldHide("totally safe message"))
    }

    @Test func userPhrasesMatchAsSubstring() {
        let custom = ContentFilter(userTerms: ["free vbucks"], includeDefaultList: false)
        #expect(custom.shouldHide("get your free vbucks here"))
        #expect(!custom.shouldHide("vbucks are cool"))
    }

    @Test func userKeywordsWithInternalPunctuationStillMatch() {
        let custom = ContentFilter(userTerms: ["n-word", "web.gg"], includeDefaultList: false)
        #expect(custom.shouldHide("stop saying the n-word"))
        #expect(custom.shouldHide("visit web.gg now"))
        #expect(!custom.shouldHide("just a normal message"))
    }

    @Test(arguments: ["faggot!", "faggot!!!", "!faggot", "f@ggot!", "faggot!you", "@faggot", "shut up faggot|", "kys!"])
    func aSignBesideASlurDoesNotHideItFromTheFilter(message: String) {
        #expect(filter.shouldHide(message))
    }

    @Test(arguments: ["wow!", "gg!!", "@coolguy hi", "c'mon! go", "100$ well spent", "co!on", "what a con!", "fa+gs"])
    func aSignInAnInnocentMessageHidesNothing(message: String) {
        #expect(!filter.shouldHide(message))
    }

    @Test func aMutedWordIsFoundInWritingsWithoutSpaces() {
        let muted = ContentFilter(userTerms: ["ネタバレ", "剧透", "สปอยล์", "草", "の"], includeDefaultList: false)
        #expect(muted.shouldHide("これはネタバレですよ"))
        #expect(muted.shouldHide("ﾈﾀﾊﾞﾚ注意"))
        #expect(muted.shouldHide("别剧透啊"))
        #expect(muted.shouldHide("อย่าสปอยล์นะ"))
        #expect(muted.shouldHide("それは草"))
        #expect(!muted.shouldHide("今日の配信たのしい"))
        #expect(!muted.shouldHide("good game everyone"))
        #expect(muted.masking("これはネタバレですよ、ネタバレ") == "これは•••ですよ、•••")
        #expect(muted.masking("别剧透啊") == "别•••啊")
    }

    @Test func aKoreanMutedWordIsFoundWithItsParticles() {
        let muted = ContentFilter(userTerms: ["스포일러"], includeDefaultList: false)
        #expect(muted.shouldHide("스포일러는 하지 마세요"))
        #expect(muted.shouldHide("제발 스포일러 금지"))
        #expect(!muted.shouldHide("노스포일러 방송"))
        #expect(muted.masking("오늘 스포일러는 없어요") == "오늘 ••• 없어요")
    }

    @Test func mutedWordsThatOverlapAreMaskedAsOne() {
        let muted = ContentFilter(userTerms: ["ネタバレ", "バレ注意", "secret"], includeDefaultList: false)
        #expect(muted.masking("a secret: ネタバレ注意だよ") == "a •••: •••だよ")
    }

    @Test func emptyFilterHidesNothing() {
        let inert = ContentFilter(userTerms: [], includeDefaultList: false)
        #expect(inert.isEmpty)
        #expect(!inert.shouldHide("nigger"))
    }

    @Test func userTermsComposeWithDefaultList() {
        let combined = ContentFilter(userTerms: ["mmr"], includeDefaultList: true)
        #expect(combined.shouldHide("stop talking about mmr"))
        #expect(combined.shouldHide("what a faggot"))
        #expect(!combined.shouldHide("good game everyone"))
    }
}
