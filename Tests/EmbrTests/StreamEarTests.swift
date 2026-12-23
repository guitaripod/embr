import EmbrCore
import Foundation
import Testing

@testable import Embr

/// The ear on a live stream that stands still, as through an ad or while the streamer's connection is gone.
struct StreamEarTests {
    private static let address = URL(string: "https://video.example/sound.m3u8")!

    /// One piece, over and over, until the stream is closed.
    private static func list(isClosed: Bool) -> Data {
        Data("""
        #EXTM3U
        #EXT-X-TARGETDURATION:2
        #EXT-X-MEDIA-SEQUENCE:7
        #EXT-X-PROGRAM-DATE-TIME:2026-12-23T07:00:00.000Z
        #EXTINF:2.000,live
        https://video.example/7.ts
        \(isClosed ? "#EXT-X-ENDLIST" : "")
        """.utf8)
    }

    @Test func aStreamThatStandsStillIsSaidToAndThenAskedForLessOften() async throws {
        let asked = LockedBox<[Date]>([])
        let session = GatewayStub.session { request in
            guard request.url == Self.address else { return (200, [:], Data()) }
            asked.value.append(Date())
            return (200, [:], Self.list(isClosed: asked.value.count > 11))
        }
        let ear = StreamEar(playlist: Self.address, origin: .live(nil), start: .behindEnd(.infinity), turn: { _ in .hear }, session: session)
        var ends = 0, standstills: [Int] = []
        for try await heard in ear.sound() {
            switch heard {
            case .end: ends += 1
            case .standstill: standstills.append(ends)
            case .nothing(let from, let to): #expect(to - from == 2)
            case .sound: Issue.record("the piece holds no sound")
            }
        }
        #expect(standstills == [10])
        let waits = zip(asked.value, asked.value.dropFirst()).map { $1.timeIntervalSince($0) }
        #expect(waits.count == 11)
        #expect(waits.dropLast().allSatisfy { $0 >= 0.29 })
        #expect(waits.last ?? 0 >= 0.99)
    }
}
