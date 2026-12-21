import Foundation
import Testing
@testable import EmbrCore

struct StreamPreviewTests {
    private let preview = URL(string: "https://static-cdn.jtvnw.net/previews-ttv/live_user_lumenfox-444x249.jpg")!
    private let avatar = URL(string: "https://static-cdn.jtvnw.net/jtv_user_pictures/lumenfox-profile_image-300x300.png")!
    private let start = Date(timeIntervalSinceReferenceDate: 300 * 1000)

    @Test func keepsOneKeyWithinAPreviewsLifetime() {
        #expect(StreamPreview.cacheKey(for: preview, now: start) == StreamPreview.cacheKey(for: preview, now: start.addingTimeInterval(299)))
    }

    @Test func asksAgainOnceTheLifetimeIsOver() {
        #expect(StreamPreview.cacheKey(for: preview, now: start) != StreamPreview.cacheKey(for: preview, now: start.addingTimeInterval(300)))
    }

    @Test func leavesEveryOtherImageKeyedByItsAddress() {
        #expect(!StreamPreview.isPreview(avatar))
        #expect(StreamPreview.cacheKey(for: avatar, now: start) == avatar.absoluteString)
        #expect(StreamPreview.cacheKey(for: avatar, now: start.addingTimeInterval(86_400)) == avatar.absoluteString)
    }
}
