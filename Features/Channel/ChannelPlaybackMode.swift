import Foundation

/// What the channel page plays and shows: chat only, audio only, and whether a TV has the picture through AirPlay or a
/// mirrored screen.
nonisolated struct ChannelPlaybackMode: Equatable, Sendable {
    var chatOnly = false
    var audioOnly = false
    private(set) var externalRoute: ExternalRoute?
    /// The page is chat's alone for as long as a TV has the picture, or until the viewer wants the player back on it.
    private(set) var leavesPageToChat = false

    /// Chat has the page to itself, by the viewer's choice or because a TV has the picture.
    var showsChatAlone: Bool { chatOnly || leavesPageToChat }

    /// The video area is on the page; while a TV has the picture it says where the stream plays.
    var showsVideo: Bool { !showsChatAlone && !audioOnly }

    /// Chat only stops the stream on this device, but a stream a TV is playing keeps playing there.
    var streamPlays: Bool { !chatOnly || externalRoute != nil }

    /// The compact player above chat: audio playing alone, or a TV playing the stream while the page shows only chat.
    var showsMiniPlayer: Bool { audioOnly || (showsChatAlone && externalRoute != nil) }

    init(chatOnly: Bool = false, audioOnly: Bool = false) {
        self.chatOnly = chatOnly
        self.audioOnly = audioOnly
    }

    /// A TV takes the picture or gives it back. Where the page is small, an empty player would only take room from chat, so
    /// it goes while the TV plays.
    mutating func setExternalRoute(_ route: ExternalRoute?, onSmallPage isSmall: Bool) {
        if route == nil { leavesPageToChat = false } else if externalRoute == nil { leavesPageToChat = isSmall }
        externalRoute = route
    }

    /// Puts chat alone on the page, or the player back. While a TV plays that is about this page and not a choice to keep.
    /// - Returns: false when it is the viewer's lasting choice to change, `chatOnly`.
    mutating func setChatAloneOnTV(_ alone: Bool) -> Bool {
        guard externalRoute != nil, !chatOnly else { return false }
        leavesPageToChat = alone
        return true
    }

    /// Sound alone plays in place of chat only, which had stopped the stream, and the picture comes back from it.
    mutating func setAudioOnly(_ on: Bool) {
        audioOnly = on
        if on { chatOnly = false }
    }
}
