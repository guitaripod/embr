import EmbrCore
import Foundation
import MidgarCore

/// The rest of a feed, a page at a time: what the pager asks for when the viewer nears the end.
@MainActor
protocol ClipPaging: AnyObject {
    var hasMore: Bool { get }
    func next() async -> [Clip]
}

@MainActor
final class ClipPager: ClipPaging {
    private let api: TwitchAPIProviding
    private let broadcasterID: String
    private var cursor: String?
    private(set) var hasMore: Bool

    init(api: TwitchAPIProviding, broadcasterID: String, cursor: String?, hasMore: Bool) {
        self.api = api
        self.broadcasterID = broadcasterID
        self.cursor = cursor
        self.hasMore = hasMore && cursor != nil
    }

    func next() async -> [Clip] {
        guard hasMore else { return [] }
        do {
            let page = try await api.clips(broadcasterID: broadcasterID, after: cursor, first: 20)
            cursor = page.cursor
            hasMore = page.cursor != nil
            return page.items
        } catch {
            MidgarLog.notice("clip feed page for \(broadcasterID) failed: \(error)", category: .api)
            return []
        }
    }
}

/// How the clip feed lays out in a window: any window at least 700 points wide that is either a
/// tablet window or wider than it is tall gets a horizontal carousel of 16:9 cards with the next
/// clip peeking at either side — a phone on its side lays out like a tablet because the clip is
/// horizontal and the window finally has the width for it. Every narrower or taller window keeps
/// the phone's page-height vertical feed.
