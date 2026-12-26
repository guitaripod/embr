import Foundation
import EmbrCore

nonisolated struct Settings: Codable, Sendable, Equatable {
    enum ThemePreference: String, Codable, Sendable, Equatable, CaseIterable {
        case system
        case light
        case dark
    }

    enum StartTab: String, Codable, Sendable, Equatable, CaseIterable {
        case following
        case favorites
        case top
    }

    var theme: ThemePreference

    var showTimestamps: Bool
    var compactChat: Bool
    var messageScale: Double
    var fontSizeDelta: Int
    var highlightMentions: Bool
    var recentMessagesBackfill: Bool

    var animateEmotes: Bool
    var showThirdPartyEmotes: [EmoteProvider: Bool]

    var autoplay: Bool
    var chatDelaySeconds: Double
    var autoSyncChatDelay: Bool
    var keepScreenAwake: Bool

    var openLinksInApp: Bool
    var hapticsEnabled: Bool

    var chatOnly: Bool?
    var fullscreenChat: String?
    var overlayChatOpacity: Double?
    var overlayChatComposer: Bool?
    var overlayChatHidden: Bool?
    var overlayChatSide: String?
    var overlayChatWidth: String?
    var overlayChatWidthPoints: Double?
    var opensStreamsFullscreen: Bool?
    var remembersFullscreenPerChannel: Bool?
    var controlsHideDelay: Double?
    var backgroundAudio: Bool?
    var showsRecentlyWatched: Bool?
    var favoritesOnlyTop: Bool?
    var startTab: StartTab?
    var showClipsTab: Bool?

    var filterObjectionableContent: Bool?
    var mutedKeywords: [String]?

    var highlightWords: [String]?
    var highlightUsers: [String]?
    var highlightSound: Bool?
    var highlightHaptic: Bool?
    var moderatorTools: Bool?

    var accent: String?
    var palette: String?
    var chatFont: String?
    var supporterNameEffects: Bool?

    var tvChatVisible: Bool?
    var tvChatPlacement: ChatPlacement?
    var tvChatTextSize: ChatTextSize?
    var livePreviews: Bool?
    var hyperLowLatency: Bool?
    var translateChat: Bool?
    var chatterLookups: Bool?
    var eventCards: String?
    /// How the In Chat list is sorted, as its `Sort` raw value; nil is Recent.
    var chattersSort: String?
    var chatBeam: Bool?
    var pictureInPictureChat: String?
    var floatingWindow: String?
    var floatingPlayer: String?
    var floatingPlayerLines: Int?
    var floatingPlayerRises: Bool?
    var notifications: NotificationPreferences?
    var gestures: FullscreenGestures?
    var subtitles: SubtitlePreferences?
    /// Whether chat stays live while the picture is back in the stream, as last chosen on the chat's own pill.
    var pastChatStaysLive: Bool?

    enum ChatPlacement: String, Codable, Sendable, Equatable, CaseIterable {
        case right
        case left
    }

    enum ChatTextSize: String, Codable, Sendable, Equatable, CaseIterable {
        case small
        case medium
        case large
        case extraLarge
    }

    static let `default` = Settings(
        theme: .system,
        showTimestamps: false,
        compactChat: false,
        messageScale: 1.0,
        fontSizeDelta: 0,
        highlightMentions: true,
        recentMessagesBackfill: true,
        animateEmotes: true,
        showThirdPartyEmotes: [
            .sevenTV: true,
            .betterTTV: true,
            .frankerFaceZ: true
        ],
        autoplay: true,
        chatDelaySeconds: 0,
        autoSyncChatDelay: true,
        keepScreenAwake: true,
        openLinksInApp: true,
        hapticsEnabled: true,
        chatOnly: false,
        backgroundAudio: true,
        showsRecentlyWatched: true,
        favoritesOnlyTop: false,
        startTab: .following,
        filterObjectionableContent: true,
        mutedKeywords: []
    )

    func thirdPartyEmotesEnabled(_ provider: EmoteProvider) -> Bool {
        showThirdPartyEmotes[provider] ?? true
    }

    /// How a channel's new polls and predictions arrive over the chat: open for a moment and then folded, folded, or not
    /// at all.
    var eventCardArrival: EventCardPolicy.Arrival {
        eventCards.flatMap(EventCardPolicy.Arrival.init(rawValue:)) ?? .open
    }

    /// Whether the beam of light runs along the foot of a stream's chat.
    var chatBeamEnabled: Bool {
        chatBeam ?? true
    }

    /// Whether and where a stream's chat goes along into picture in picture.
    var floatingChat: FloatingChatChoice {
        get { pictureInPictureChat.flatMap(FloatingChatChoice.init(rawValue:)) ?? .below }
        set { pictureInPictureChat = newValue == .below ? nil : newValue.rawValue }
    }

    /// How large the window of picture in picture opens when the chat goes along.
    var floatingWindowOpening: FloatingWindowOpening {
        get { floatingWindow.flatMap(FloatingWindowOpening.init(rawValue:)) ?? .asLeft }
        set { floatingWindow = newValue == .asLeft ? nil : newValue.rawValue }
    }

    /// What becomes of a stream whose page is left for another one of Embr.
    var leavingStream: LeavingStreamChoice {
        get { floatingPlayer.flatMap(LeavingStreamChoice.init(rawValue:)) ?? .withChat }
        set { floatingPlayer = newValue == .withChat ? nil : newValue.rawValue }
    }

    static let floatingChatLinesRange = 1...6
    static let standardFloatingChatLines = 3

    /// How many lines of chat stand under the open floating player's picture, where there is room for them.
    var floatingChatLines: Int {
        get { min(max(floatingPlayerLines ?? Self.standardFloatingChatLines, Self.floatingChatLinesRange.lowerBound), Self.floatingChatLinesRange.upperBound) }
        set { floatingPlayerLines = newValue == Self.standardFloatingChatLines ? nil : newValue }
    }

    /// Whether the floating player comes up on a spring instead of standing there from the first frame.
    var floatingPlayerRisesEnabled: Bool {
        get { floatingPlayerRises ?? false }
        set { floatingPlayerRises = newValue ? true : nil }
    }

    /// Whether everything about the floating player and picture in picture is as it comes.
    var floatsAsStandard: Bool {
        [pictureInPictureChat, floatingWindow, floatingPlayer].allSatisfy { $0 == nil } && floatingPlayerLines == nil && floatingPlayerRises == nil
    }

    mutating func floatAsStandard() {
        (pictureInPictureChat, floatingWindow, floatingPlayer, floatingPlayerLines, floatingPlayerRises) = (nil, nil, nil, nil, nil)
    }

    /// Whether chat written in another language is translated on the device as it arrives.
    var translateChatEnabled: Bool {
        translateChat ?? false
    }

    /// How notifications look and sound, and when they arrive quietly.
    var notificationPreferences: NotificationPreferences {
        notifications ?? .standard
    }

    /// Which full-screen gestures are on and what each tap does.
    var fullscreenGestures: FullscreenGestures {
        gestures ?? .standard
    }

    /// How a stream is written down on its picture, and what is made of a message the streamer reads aloud.
    var subtitlePreferences: SubtitlePreferences {
        subtitles ?? .standard
    }

    /// Whether a chatter's card asks IVR's free services for their follow and subscription age and their earlier
    /// messages in the channel.
    var chatterLookupsEnabled: Bool {
        chatterLookups ?? true
    }

    var showsRecentlyWatchedEnabled: Bool {
        showsRecentlyWatched ?? true
    }

    var favoritesOnlyTopEnabled: Bool {
        favoritesOnlyTop ?? false
    }

    var startTabPreference: StartTab {
        startTab ?? .following
    }

    /// Whether the Clips room is offered on the tab bar and in the sidebars.
    var showsClipsTabEnabled: Bool {
        showClipsTab ?? true
    }

    var objectionableFilterEnabled: Bool {
        filterObjectionableContent ?? true
    }

    var mutedKeywordList: [String] {
        mutedKeywords ?? []
    }

    var highlightWordList: [String] {
        highlightWords ?? []
    }

    var highlightUserList: [String] {
        highlightUsers ?? []
    }

    var highlightSoundEnabled: Bool {
        highlightSound ?? false
    }

    var highlightHapticEnabled: Bool {
        highlightHaptic ?? true
    }

    var moderatorToolsEnabled: Bool {
        moderatorTools ?? false
    }

    /// What stands out in chat for the signed-in viewer: mentions of them, their chosen words and their chosen users.
    func makeHighlighter(login: String?) -> ChatHighlighter {
        ChatHighlighter(login: login, mentions: highlightMentions, words: highlightWordList, users: highlightUserList)
    }

    var tvChatVisibleEnabled: Bool {
        tvChatVisible ?? true
    }

    var tvChatPlacementPreference: ChatPlacement {
        tvChatPlacement ?? .right
    }

    var tvChatTextSizePreference: ChatTextSize {
        tvChatTextSize ?? .medium
    }

    var livePreviewsEnabled: Bool {
        livePreviews ?? true
    }

    /// The experimental Hyper Low Latency mode for live streams, off until the viewer turns it on.
    var hyperLowLatencyEnabled: Bool {
        hyperLowLatency ?? false
    }

    var liveLatency: LiveLatency {
        hyperLowLatencyEnabled ? .hyper : .standard
    }

    /// How much of a backdrop the Overlay chat card keeps over the picture, Glass until the viewer picks another.
    var overlayChatBackdrop: OverlayChatBackdrop {
        overlayChatOpacity.flatMap(OverlayChatBackdrop.init(rawValue:)) ?? .glass
    }

    /// The window edge the Overlay chat card keeps to, the trailing one until the viewer picks the other.
    var overlayChatEdge: OverlayChatEdge {
        overlayChatSide.flatMap(OverlayChatEdge.init(rawValue:)) ?? .trailing
    }

    /// How wide the Overlay chat card is beside the column width the viewer last dragged chat to.
    var overlayChatSize: OverlayChatSize {
        overlayChatWidth.flatMap(OverlayChatSize.init(rawValue:)) ?? .standard
    }

    /// The width the viewer dragged the Overlay chat card to, in points; nil keeps the chosen preset.
    var overlayChatWidthPoint: CGFloat? {
        overlayChatWidthPoints.flatMap { $0 > 0 ? CGFloat($0) : nil }
    }

    /// Whether each channel keeps the full-screen chat layout and Overlay options the viewer last picked while watching
    /// it, on until the viewer turns it off.
    var remembersFullscreenPerChannelEnabled: Bool {
        remembersFullscreenPerChannel ?? true
    }

    /// Whether an iPad opens a stream straight into full screen instead of beside or above its chat.
    var opensStreamsFullscreenEnabled: Bool {
        opensStreamsFullscreen ?? false
    }

    /// How long the player's controls stay up after the last touch.
    var controlsHideInterval: ControlsHideDelay {
        controlsHideDelay.flatMap(ControlsHideDelay.init(rawValue:)) ?? .standard
    }

    /// Whether the Overlay chat card keeps its message box while the viewer is not writing.
    var overlayChatComposerShown: Bool {
        overlayChatComposer ?? true
    }

    /// Whether the Overlay chat card stays hidden when the Overlay layout is in force, leaving the picture alone until
    /// the viewer taps the chat button or turns the switch off.
    var overlayChatHiddenEnabled: Bool {
        overlayChatHidden ?? false
    }

    /// Whether supporters' names show in their flame color and glow, as each supporter picked. Off, every name keeps
    /// its Twitch color; the badges stay.
    var supporterNameEffectsEnabled: Bool {
        supporterNameEffects ?? true
    }

    var supporterTheme: SupporterTheme {
        palette.flatMap(SupporterTheme.init(rawValue:)) ?? .standard
    }

    var supporterChatFont: SupporterChatFont {
        chatFont.flatMap(SupporterChatFont.init(rawValue:)) ?? .standard
    }

    /// The content filter derived from current settings. The severe-slur list is active
    /// whenever the objectionable-content toggle is on; the user's muted keywords always
    /// apply on top.
    func makeContentFilter() -> ContentFilter {
        ContentFilter(userTerms: mutedKeywordList, includeDefaultList: objectionableFilterEnabled)
    }
}

/// How much backdrop the Overlay chat card lays over the picture: frosted glass, a dark film at a
/// chosen strength, or none, leaving the messages straight over the stream.
nonisolated struct OverlayChatBackdrop: Hashable, Sendable {
    /// From 0, no backdrop, to 1, glass; anything between is a dark film of that strength.
    let rawValue: Double

    init?(rawValue: Double) {
        guard rawValue.isFinite, (0...1).contains(rawValue) else { return nil }
        self.rawValue = (rawValue * 100).rounded() / 100
    }

    private init(_ level: Double) {
        rawValue = level
    }

    static let glass = OverlayChatBackdrop(1)
    static let threeQuarters = OverlayChatBackdrop(0.75)
    static let half = OverlayChatBackdrop(0.5)
    static let quarter = OverlayChatBackdrop(0.25)
    static let none = OverlayChatBackdrop(0)

    /// The strengths the menus offer; a drag on the handle reaches every tenth between them too.
    static let allCases: [OverlayChatBackdrop] = [.glass, .threeQuarters, .half, .quarter, .none]

    var title: String {
        switch self {
        case .glass: String(localized: "Glass")
        case .none: String(localized: "None")
        default: rawValue.formatted(.percent)
        }
    }

    /// The darkness of the plain film the card lays down in place of glass.
    var dimming: Double {
        rawValue * 0.8
    }

    /// Whether the card keeps an edge, which only reads where there is a backdrop for it to bound.
    var drawsEdge: Bool {
        self != .none
    }

    /// The menu strength after this one, from glass down to none and round again; a strength a drag left between
    /// them goes on to the next one below it.
    var nextPreset: OverlayChatBackdrop {
        Self.allCases.first { $0.rawValue < rawValue - 1e-9 } ?? .glass
    }

    /// The value Settings keeps for it: nothing for glass, the default.
    var stored: Double? {
        self == .glass ? nil : rawValue
    }
}

/// The window edge the Overlay chat card keeps to.
nonisolated enum OverlayChatEdge: String, CaseIterable, Sendable {
    case leading
    case trailing

    var title: String {
        switch self {
        case .leading: String(localized: "Left")
        case .trailing: String(localized: "Right")
        }
    }
}

/// The Overlay chat card's width, as a share of the chat column's.
nonisolated enum OverlayChatSize: String, CaseIterable, Sendable {
    case narrow
    case standard
    case wide

    var title: String {
        switch self {
        case .narrow: String(localized: "Narrow")
        case .standard: String(localized: "Standard")
        case .wide: String(localized: "Wide")
        }
    }

    var scale: Double {
        switch self {
        case .narrow: 0.75
        case .standard: 1
        case .wide: 1.35
        }
    }
}

/// How long the player's controls stay up after the last touch, in seconds.
nonisolated enum ControlsHideDelay: Double, CaseIterable, Sendable {
    case quick = 2.5
    case standard = 5
    case relaxed = 10

    var title: String {
        Measurement(value: rawValue, unit: UnitDuration.seconds).formatted(.measurement(width: .abbreviated, numberFormatStyle: .number))
    }
}

/// Where the chat stands in picture in picture.
nonisolated enum FloatingChatChoice: String, CaseIterable, Sendable {
    case below
    case beside
    case off

    var title: String {
        switch self {
        case .below: String(localized: "Below")
        case .beside: String(localized: "Beside")
        case .off: String(localized: "Off")
        }
    }
}

/// What becomes of a stream when its page is left for another one of Embr.
nonisolated enum LeavingStreamChoice: String, CaseIterable, Sendable {
    case withChat
    case small
    case stop

    var title: String {
        switch self {
        case .withChat: String(localized: "Player with Chat")
        case .small: String(localized: "Small Player")
        case .stop: String(localized: "Stop the Stream", comment: "A choice for what happens when a stream's page is left; a short label under a picture")
        }
    }
}

/// How large the window of picture in picture opens.
nonisolated enum FloatingWindowOpening: String, CaseIterable, Sendable {
    case asLeft
    case wide
    case small

    var title: String {
        switch self {
        case .asLeft: String(localized: "As You Left It", comment: "Size of the picture in picture window: the one the viewer last gave it")
        case .wide: String(localized: "Full Width", comment: "Size of the picture in picture window: as wide as the screen")
        case .small: String(localized: "Small Window", comment: "Size of the picture in picture window")
        }
    }
}
