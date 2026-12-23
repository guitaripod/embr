import Foundation

enum LegalText {
    static let supportEmail = "marcus@midgarcorp.cc"
    static let lastUpdated = String(localized: "23 December 2026")

    static let termsURL = URL(string: "https://midgarcorp.cc/legal/embr/terms")!

    static let privacyURL = URL(string: "https://midgarcorp.cc/legal/embr/privacy")!

    static let termsTitle = String(localized: "Terms of Use")
    static let privacyTitle = String(localized: "Privacy Policy")

    /// The terms shown in the app, one localized section at a time.
    static var terms: String {
        [termsBasics, termsStudio, termsPurchases].joined(separator: "\n\n")
    }

    private static let termsBasics = String(localized: """
    Embr is an independent, open-source client for watching Twitch streams and chat. It is not \
    affiliated with, endorsed by, or sponsored by Twitch Interactive, Inc. By using Embr you agree \
    to these terms and to Twitch's own Terms of Service and Community Guidelines.

    User-generated content
    Embr displays live chat and other content created by Twitch users. Embr does not create, endorse, \
    or control that content. There is zero tolerance for objectionable content or abusive behaviour. \
    Embr filters objectionable content automatically, and lets you mute keywords, report any message, \
    and block any user — blocked and reported users are hidden from your chat instantly and flagged to \
    the developer. Reports are reviewed and acted on within 24 hours: offending content is removed and \
    offending users are ejected. Twitch's own moderation and reporting tools also apply.

    Acceptable use
    Do not use Embr to harass, threaten, or abuse others, to post unlawful content, or to circumvent \
    Twitch's terms. Streams play through Twitch's official embedded player, including any advertising \
    Twitch serves.

    No warranty
    Embr is provided "as is", without warranty of any kind. Availability depends on Twitch's services \
    and may change at any time.
    """)

    private static let termsStudio = String(localized: """
    Embr Studio
    Embr Studio shows your own Twitch channel, or one you moderate, through Twitch's official API with \
    the permissions you grant when you sign in. What you do in Studio, such as running or snoozing an \
    ad, posting a message, pinning, changing chat modes, turning on Shield Mode, timing out or banning \
    someone, is done on Twitch as you, under Twitch's terms.
    """)

    private static let termsPurchases = String(localized: """
    Purchases and subscriptions
    Founding Member and Studio Pro are optional and sold through Apple In-App Purchase. Studio \
    Pro is a monthly or yearly auto-renewing subscription, or a one-time lifetime purchase. Payment is \
    charged to your Apple Account when you confirm. A subscription renews at the same price unless it \
    is cancelled at least 24 hours before the period ends; manage or cancel it in your Apple Account's \
    subscription settings. The free Pro week needs no purchase and never turns into a subscription. \
    Refunds are handled by Apple.
    """)

    /// The privacy policy shown in the app, one localized section at a time.
    static var privacy: String {
        [
            privacyIntro,
            privacyOnDevice,
            privacyListening,
            privacyMidgarID,
            privacyPurchases,
            privacySupporter,
            privacyStudio,
            privacyMoreApps,
            privacyCrashReports,
            privacyBugReports,
            privacyTwitchSignIn,
            privacyReports,
            privacyServices,
            privacyChatterDetails,
            privacySharing,
            privacyFullPolicy,
            privacyContact,
        ].joined(separator: "\n\n")
    }

    private static let privacyIntro = String(localized: """
    Embr has no advertising and no tracking, and the developer does not sell or share your data. The \
    usage counts and crash reports it sends are anonymous and described below.
    """)

    private static let privacyOnDevice = String(localized: """
    What stays on your device
    Your settings, watch history, and blocked or hidden users are stored only on your device. The \
    channels you star are also kept in your own iCloud account, so they appear on your other devices \
    signed in to it; the developer never sees them. Diagnostic logs are written to the app's private \
    storage and never leave your device unless you explicitly choose to share them.
    """)

    private static let privacyListening = String(localized: """
    Subtitles and messages read aloud
    Embr listens to the stream's sound on your device and writes down what is said while subtitles are \
    on, while What Was Said is open and for about a minute after you write in chat, so it can mark the \
    messages a streamer reads aloud and buzz just before yours. You can turn those marks off in \
    Settings › Subtitles. The sound and the words are kept in memory only, never leave your device and \
    are gone when you leave the stream. Embr never uses your microphone. The speech and translation \
    models are Apple's and run on your device.
    """)

    private static let privacyMidgarID = String(localized: """
    The Midgar ID
    Embr keeps an anonymous Midgar ID, a random identifier with no name, email address or other detail \
    about you, in your iCloud Keychain. It is created the first time the app starts and is shared with \
    Midgar's other apps on your devices, so a purchase is recognised everywhere.
    """)

    private static let privacyPurchases = String(localized: """
    Purchases
    Founding Member and Studio Pro are optional and bought through Apple. When you buy one, the purchase \
    record from Apple (which product, the price, the dates and your App Store country) is sent to Midgar's \
    own server together with your Midgar ID. Midgar never receives your payment details.
    """)

    private static let privacySupporter = String(localized: """
    Founding Member
    Founding Member is an optional one-time purchase through Apple that unlocks only looks. If you are \
    signed in with Twitch, your Twitch user id is \
    stored with the purchase, your founding number and the badge color and name style you pick, so a \
    flame badge can appear beside your name in chat. Those are published to everyone using Embr so \
    their app can show them. Your Twitch token is used to confirm the account and is not kept.
    """)

    private static let privacyStudio = String(localized: """
    Embr Studio and Studio Pro
    Studio reads your own channel's events, chat and ad schedule straight from Twitch with the \
    permissions you grant, and sends the actions you choose to Twitch as you; none of it passes through \
    Midgar's servers. Recaps and Studio's settings stay on your device, and your quick messages are kept \
    in your own iCloud account. A Studio Pro purchase record, renewals included, is handled as described under Purchases.
    """)

    private static let privacyMoreApps = String(localized: """
    More Apps
    The More Apps card in Settings sends anonymous counts of how often it is opened, shown and tapped. \
    They carry no identifier and are not linked to you.
    """)

    private static let privacyCrashReports = String(localized: """
    Crash Reports and Usage Counts
    When Embr crashes or freezes it sends a short report: the kind of fault, where in the app's code it \
    happened, the app version, the system version and the device model. It also sends anonymous counts of \
    how the app is used, such as which parts are opened and whether the install is free or paying. \
    Neither carries an identifier or anything you wrote, and both stop when you turn off Usage Counts in Settings.
    """)

    private static let privacyBugReports = String(localized: """
    Report a Bug
    What you write on the Report a Bug page, the pictures you attach and a few facts about the app and \
    your device go to Midgar's own server with your Midgar ID when you send them. The developer reads and \
    answers them. An AI model, Claude by Anthropic, reads them only if you say yes to that. A copy without \
    your Midgar ID is kept at GitHub. Delete Conversation on the same page deletes a report.
    """)

    private static let privacyTwitchSignIn = String(localized: """
    Sign in with Twitch
    If you choose to sign in, authentication happens through Twitch's official OAuth flow. Your Twitch \
    access token is stored in the device Keychain and is sent only to Twitch's own APIs (via a thin \
    proxy that keeps no copy of it) to load chat and your follows. You can log out at any time, which \
    removes the token from your device.
    """)

    private static let privacyReports = String(localized: """
    Reports
    When you report or block a chat message or user, the message, its author, and your selected reason \
    are sent to the developer so the report can be reviewed and acted on. These reports do not include \
    your identity.
    """)

    private static let privacyServices = String(localized: """
    Twitch and other services
    Video and chat come from Twitch, whose privacy policy governs the data Twitch collects when its \
    embedded player and services are used. Emotes come from 7TV, BetterTTV and FrankerFaceZ and recent \
    chat from recent-messages.robotty.de; they receive the channel name and your IP address.
    """)

    private static let privacyChatterDetails = String(localized: """
    Chatter Details
    When you open the In Chat list or a chatter's card, the app asks IVR's public services how many people are \
    connected to the chat and how long that person has followed and subscribed to the channel (api.ivr.fi), and \
    what they said there before (logs.ivr.fi). They receive the Twitch names involved and your IP address. The \
    answers stay in memory on your device for ten minutes and are never saved. You can turn this off in Settings \
    › Chat › Chatter Details.
    """)

    private static let privacySharing = String(localized: """
    Shared pages
    When you share a channel, clip, broadcast, category or lineup, Embr makes a link to its page at \
    embr.midgarcorp.cc. A chat message you add, and the name you sign it with, are written in the link itself, so \
    anyone who has the link can read them. Midgar's server shows the page and keeps neither the words nor a log of \
    the links opened. A chat message shared as a picture is drawn on your device.
    """)

    private static let privacyFullPolicy = String(localized: """
    The full policy, including how to have your Midgar ID deleted, is at \
    midgarcorp.cc/legal/embr/privacy.
    """)

    private static let privacyContact = String(localized: """
    Contact
    Questions about privacy: \(supportEmail)
    """)
}
