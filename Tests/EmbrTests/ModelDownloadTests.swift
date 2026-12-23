import Foundation
import Testing

@testable import Embr

/// A model's download that fails for a moment, as on an iPad whose first try ended in a network error after 0.3 seconds.
@MainActor
struct ModelDownloadTests {
    private struct NetworkError: Error {}

    private var download: ModelDownload { ModelDownload(tries: 4) { .milliseconds($0) } }

    @Test func oneThatFailsForAMomentIsBegunAgain() async {
        var begun = 0, failures: [Int] = []
        let came = await download.run {
            begun += 1
            if begun < 3 { throw NetworkError() }
        } failed: { count, _ in failures.append(count) }
        #expect(came && begun == 3 && failures == [1, 2])
    }

    @Test func oneThatNeverComesIsGivenUp() async {
        var begun = 0, failures: [Int] = []
        let came = await download.run {
            begun += 1
            throw NetworkError()
        } failed: { count, _ in failures.append(count) }
        #expect(!came && begun == 4 && failures == [1, 2, 3, 4])
    }

    /// A viewer who goes over to another language or leaves cuts the download off, which is no failure.
    @Test func oneThatIsCutOffIsNotBegunAgain() async {
        let begun = LockedBox(0), failures = LockedBox(0)
        let task = Task {
            await ModelDownload(tries: 4) { _ in .milliseconds(1) }.run {
                begun.value += 1
                try await Task.sleep(for: .seconds(20))
            } failed: { _, _ in failures.value += 1 }
        }
        while begun.value == 0 { await Task.yield() }
        task.cancel()
        let came = await task.value
        #expect(!came && begun.value == 1 && failures.value == 0)
    }

    @Test func triesGoOnForAboutAMinute() {
        let download = ModelDownload()
        let waits = (1 ..< download.tries).map(download.pause)
        #expect(waits == waits.sorted() && waits.reduce(.zero, +) == .seconds(60))
    }
}
