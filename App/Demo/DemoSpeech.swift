#if DEBUG
import EmbrCore
import Foundation

/// What the invented streamers say, for a capture of the subtitles and of messages read aloud without a stream to listen
/// to. Each line says how long it takes and what it is in English; the lines follow each other and begin again at the end.
enum DemoSpeech {
    struct Line {
        let seconds: Double
        let spoken: String
        var english: String?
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

    /// The channel's lines laid out from `start` on, `count` times over, for a ledger.
    static func ledger(of login: String, from start: Double, rounds: Int = 12, translated: Bool) -> [SpokenLine] {
        var at = start, lines: [SpokenLine] = []
        for line in question(to: login)?.answers ?? [] {
            lines.append(SpokenLine(id: lines.count, from: at, to: at + line.seconds, spoken: line.spoken, translation: translated ? line.english : nil, ready: at - 4))
            at += line.seconds + 0.6
        }
        for _ in 0 ..< rounds {
            for line in Self.lines(of: login) {
                lines.append(SpokenLine(id: lines.count, from: at, to: at + line.seconds, spoken: line.spoken, translation: translated ? line.english : nil, ready: at - 4))
                at += line.seconds + 0.6
            }
            at += 1.5
        }
        return lines
    }

    private static let englishQuestion = Question(
        own: "which shield would you take for a first run?", other: "does the parry window change on hard mode",
        answers: [
            Line(seconds: 3.6, spoken: "Alright, that phase is done, let me catch up with chat."),
            Line(seconds: 3.0, spoken: "Which shield would you take for a first run?"),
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
        Line(seconds: 3.6, spoken: "Did you see that? I was one pixel away from losing the whole run.")
    ]

    private static let spanish: [Line] = [
        Line(seconds: 3.8, spoken: "Bueno, ahora bajamos el fuego y ya no se toca más el arroz.", english: "Okay, now we lower the heat, and from here nobody touches the rice."),
        Line(seconds: 3.2, spoken: "Mi abuela me mataba si lo removía, en serio.", english: "My grandmother would have killed me for stirring it, seriously."),
        Line(seconds: 4.4, spoken: "Me preguntan si se le puede poner chorizo. Mira, poder, se puede.", english: "People ask if you can put chorizo in it. Look, you can, nobody will stop you."),
        Line(seconds: 2.6, spoken: "Pero no se lo digan a nadie de Valencia.", english: "Just don't tell anyone from Valencia."),
        Line(seconds: 1.6, spoken: "¡Miren ese color!", english: "Look at that color!")
    ]

    private static let japanese: [Line] = [
        Line(seconds: 3.4, spoken: "今日ね、駅でずっと探してたお茶を見つけたんですよ。", english: "So today, at the station, I found the tea I've been looking for."),
        Line(seconds: 2.8, spoken: "もう二年くらい探してたやつです。", english: "I'd been hunting for that one for about two years."),
        Line(seconds: 4.0, spoken: "で、うれしくて三つも買ったら、家に着く前に一つ落としました。", english: "I was so happy I bought three, and then I dropped one before I even got home."),
        Line(seconds: 2.2, spoken: "笑わないでくださいよ、本当に。", english: "Don't laugh, I mean it.")
    ]
}
#endif
