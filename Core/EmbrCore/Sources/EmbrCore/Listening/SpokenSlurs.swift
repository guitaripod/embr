import Foundation

/// The slurs that are masked when a stream is written down. Shorter than the list chat is filtered by: speech is masked
/// word by word instead of hidden whole, a streamer who talks about a crime has to stay readable, and a word that is a
/// slur in one language is an everyday word in another ("retard" is late in French, "fag" a subject in Danish), so each
/// language adds its own to the few that are slurs everywhere.
public enum SpokenSlurs {
    /// The terms for a text in `language`, given as an identifier such as "en-US".
    public static func terms(for language: String) -> [String] {
        everywhere + (byLanguage[SpokenLanguage.code(of: language)] ?? [])
    }

    private static let everywhere = [
        "nigger", "niggers", "nigga", "niggas", "faggot", "faggots", "kike", "kikes", "wetback", "wetbacks",
        "sandnigger", "sandniggers", "raghead", "ragheads", "tranny", "trannies", "beaner", "beaners", "gook", "gooks",
        "chink", "chinks"
    ]

    private static let byLanguage: [String: [String]] = [
        "en": ["retard", "retards", "retarded", "fag", "fags", "dyke", "dykes", "coon", "coons", "spic", "spics", "cunt", "cunts"],
        "es": ["maricón", "maricones", "marica", "maricas", "sudaca", "sudacas", "negrata", "negratas"],
        "pt": ["viado", "viados", "viadinho", "traveco", "travecos", "boiola", "boiolas"],
        "fr": ["pédé", "pédés", "négro", "négros", "bougnoule", "bougnoules", "youpin", "youpins", "tarlouze", "tarlouzes"],
        "de": ["schwuchtel", "schwuchteln", "neger", "negern", "kanake", "kanaken"],
        "it": ["frocio", "froci", "ricchione", "ricchioni", "negro", "negri"],
        "nl": ["flikker", "flikkers", "neger", "negers"],
        "pl": ["pedał", "pedały", "czarnuch", "czarnuchy"],
        "ru": ["пидор", "пидоры", "пидорас", "пидорасы", "хач", "хачи"]
    ]
}
