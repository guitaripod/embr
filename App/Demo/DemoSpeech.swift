#if DEBUG
import EmbrCore
import Foundation

/// What the invented streamers say, for a capture of the subtitles and of messages read aloud without a stream to listen
/// to. Each line says how long it takes and what it is in English, `readings` holds the other languages the app speaks;
/// the lines follow each other and begin again at the end.
enum DemoSpeech {
    struct Line {
        let seconds: Double
        let spoken: String
        var english: String?

        /// The line as a viewer reads it who chose `language`: in English where nobody put it into theirs, and as it was
        /// spoken where that is English already.
        func read(in language: String) -> String? {
            DemoSpeech.readings(in: language)?[spoken] ?? english
        }
    }

    /// "zh-TW" and "zh-Hant" are one language, so names are compared written out in full.
    private static func readings(in language: String) -> [String: String]? {
        let wanted = Locale.Language(identifier: language).maximalIdentifier
        return readings.first { Locale.Language(identifier: $0.key).maximalIdentifier == wanted }?.value
    }

    /// Two chat messages the streamer reads aloud soon after they arrive: the demo viewer's own and somebody else's.
    struct Question {
        let own: String
        let other: String
        let answers: [Line]
    }

    /// What `SHOT_ANSWERS=1` has the viewer ask and the streamer answer.
    static func question(to login: String) -> Question? {
        guard ProcessInfo.processInfo.environment["SHOT_ANSWERS"] != nil else { return nil }
        switch login {
        case "kitsunetea": return japaneseQuestion
        case "paperlantern": return spanishQuestion
        default: return englishQuestion
        }
    }

    static func lines(of login: String) -> [Line] {
        switch login {
        case "kitsunetea": japanese
        case "paperlantern": spanish
        default: english
        }
    }

    /// The channel's lines laid out from `start` on, `rounds` times over, for a ledger, with their English for a viewer
    /// who reads `language`.
    static func ledger(of login: String, from start: Double, rounds: Int = 12, readIn language: String?) -> [SpokenLine] {
        var at = start, lines: [SpokenLine] = []
        func say(_ line: Line) {
            let translation = language.flatMap { language in line.read(in: language).map { SpokenLine.Translation($0, in: language) } }
            lines.append(SpokenLine(id: lines.count, from: at, to: at + line.seconds, spoken: line.spoken, translation: translation, ready: at - 4))
            at += line.seconds + 0.6
        }
        for line in question(to: login)?.answers ?? [] { say(line) }
        for _ in 0 ..< rounds {
            for line in Self.lines(of: login) { say(line) }
            at += 1.5
        }
        return lines
    }

    /// One of the channel's lines, held for three minutes so a picture of it needs no luck with the moment it is taken,
    /// or with `SHOT_ANSWERS=1` one of its answers for forty seconds, about as long as Embr remembers the words of one.
    static func held(_ number: Int, of login: String, from start: Double, readIn language: String?) -> [SpokenLine] {
        let answers = question(to: login)?.answers, lines = answers ?? Self.lines(of: login)
        let line = lines[min(max(number, 1), lines.count) - 1], end = start + (answers == nil ? 180 : 40)
        let translation = language.flatMap { language in line.read(in: language).map { SpokenLine.Translation($0, in: language) } }
        return [SpokenLine(id: 0, from: start, to: end, spoken: line.spoken, translation: translation, ready: start - 4)]
    }

    private static let englishQuestion = Question(
        own: "which shield do I take?", other: "does the parry window change on hard mode",
        answers: [
            Line(seconds: 3.6, spoken: "Alright, that phase is done, let me catch up with chat."),
            Line(seconds: 2.4, spoken: "Which shield do I take?"),
            Line(seconds: 3.4, spoken: "The mirror one, honestly, it forgives you everything."),
            Line(seconds: 3.0, spoken: "Does the parry window change on hard mode?"),
            Line(seconds: 2.4, spoken: "No, it only feels that way.")
        ]
    )

    private static let spanishQuestion = Question(
        own: "se puede hacer con pescado en vez de carne?", other: "cuanto tiempo se deja reposar el arroz",
        answers: [
            Line(seconds: 3.4, spoken: "A ver, voy a leer un poco el chat mientras hierve.", english: "Let's see, I'll read some chat while it boils."),
            Line(seconds: 3.4, spoken: "¿Se puede hacer con pescado en vez de carne?", english: "Can you make it with fish instead of meat?"),
            Line(seconds: 3.0, spoken: "Claro, y con marisco todavía mejor.", english: "Of course, and with seafood it's even better."),
            Line(seconds: 3.0, spoken: "¿Cuánto tiempo se deja reposar el arroz?", english: "How long do you let the rice rest?"),
            Line(seconds: 2.0, spoken: "Cinco minutos.", english: "Five minutes.")
        ]
    )

    private static let japaneseQuestion = Question(
        own: "今日のお茶は何度で入れましたか", other: "猫の名前を教えてください",
        answers: [
            Line(seconds: 3.2, spoken: "ちょっとコメント読みますね。", english: "Let me read some comments."),
            Line(seconds: 3.2, spoken: "今日のお茶は何度で入れましたか。", english: "What temperature did you brew today's tea at?"),
            Line(seconds: 2.6, spoken: "七十度くらいかな、甘くなるので。", english: "About seventy degrees, it comes out sweeter."),
            Line(seconds: 2.4, spoken: "猫の名前を教えてください。", english: "Tell us the cat's name."),
            Line(seconds: 2.0, spoken: "もちです。", english: "It's Mochi.")
        ]
    )

    private static let english: [Line] = [
        Line(seconds: 3.4, spoken: "Okay chat, this is attempt number fourteen, and I have a good feeling."),
        Line(seconds: 3.0, spoken: "Somebody asked if the mirror shield is worth it."),
        Line(seconds: 4.2, spoken: "Honestly? Only if you can parry, because the first boss hits through everything else."),
        Line(seconds: 2.2, spoken: "Watch this jump, watch this jump."),
        Line(seconds: 1.4, spoken: "Oh my god!"),
        Line(seconds: 3.6, spoken: "Did you see that? I was one pixel away from losing the whole run."),
        Line(seconds: 2.8, spoken: "Alright, deep breath, the glass hall is next."),
        Line(seconds: 4.0, spoken: "The trick here is that the floor breaks in the same order every time."),
        Line(seconds: 3.2, spoken: "Left, left, right, wait for the crack, and go."),
        Line(seconds: 2.6, spoken: "Chat, stop saying it, you're going to jinx me."),
        Line(seconds: 3.8, spoken: "I found this skip by accident at two in the morning, by the way."),
        Line(seconds: 2.4, spoken: "Second phase, no damage so far."),
        Line(seconds: 3.6, spoken: "If he raises the left arm it's a feint, and if he raises both, you run."),
        Line(seconds: 1.6, spoken: "Both arms, both arms!"),
        Line(seconds: 3.0, spoken: "We live. I don't know how, but we live."),
        Line(seconds: 3.4, spoken: "After this one I'm making tea, remind me.")
    ]

    private static let spanish: [Line] = [
        Line(seconds: 3.8, spoken: "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.", english: "Okay, now we lower the heat, and from here nobody touches the rice."),
        Line(seconds: 3.2, spoken: "Mi abuela me mataba si lo removía, en serio.", english: "My grandmother would have killed me for stirring it, seriously."),
        Line(seconds: 4.4, spoken: "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.", english: "People ask if you can put chorizo in it. Look, you can, nobody will stop you."),
        Line(seconds: 2.6, spoken: "Pero no se lo digan a nadie de Valencia.", english: "Just don't tell anyone from Valencia."),
        Line(seconds: 1.6, spoken: "¡Miren ese color!", english: "Look at that color!"),
        Line(seconds: 3.6, spoken: "El azafrán lo tosté un minuto antes, por eso huele así.", english: "I toasted the saffron a minute before, that's why it smells like this."),
        Line(seconds: 3.0, spoken: "Ahora viene la parte difícil: no hacer nada.", english: "Now comes the hard part: doing nothing."),
        Line(seconds: 3.4, spoken: "Doce minutos, y mientras tanto les cuento lo del mercado.", english: "Twelve minutes, and meanwhile I'll tell you what happened at the market."),
        Line(seconds: 4.2, spoken: "El señor de las gambas ya me conoce, me guarda las buenas y me regaña si llego tarde.", english: "The shrimp man knows me by now, he saves me the good ones and scolds me when I'm late."),
        Line(seconds: 2.6, spoken: "¿Escuchan eso? Ese ruidito es el socarrat.", english: "Do you hear that? That little sound is the crust forming.")
    ]

    private static let japanese: [Line] = [
        Line(seconds: 3.4, spoken: "今日ね、駅でずっと探してたお茶を見つけたんですよ。", english: "So today, at the station, I found the tea I've been looking for."),
        Line(seconds: 2.8, spoken: "もう二年くらい探してたやつです。", english: "I'd been hunting for that one for about two years."),
        Line(seconds: 4.0, spoken: "で、うれしくて三つも買ったら、家に着く前に一つ落としました。", english: "I was so happy I bought three, and then I dropped one before I even got home."),
        Line(seconds: 2.2, spoken: "笑わないでくださいよ、本当に。", english: "Don't laugh, I mean it."),
        Line(seconds: 3.4, spoken: "でも缶はちょっとへこんだだけで、中身は無事でした。", english: "The tin only got a small dent, though, and the tea is fine."),
        Line(seconds: 2.6, spoken: "じゃあ、一緒に開けてみましょう。", english: "So let's open it together."),
        Line(seconds: 3.0, spoken: "わあ、香りがもう全然違う。", english: "Wow, the smell is on another level."),
        Line(seconds: 3.6, spoken: "お湯は少し冷ましてから、ゆっくり入れますね。", english: "I'll let the water cool a little, then pour it slowly."),
        Line(seconds: 2.8, spoken: "雨の音とお茶って、最高じゃないですか。", english: "Rain and tea, isn't that the best?")
    ]
}
#endif
