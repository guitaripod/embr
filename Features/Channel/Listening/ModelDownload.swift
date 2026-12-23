import Foundation

/// Getting a language's model. That fails for a moment now and then, so it is begun again by itself, each time after a
/// longer pause, before it is given up.
@MainActor
struct ModelDownload {
    var tries = 5
    /// How long to wait after it failed that many times: about a minute in all.
    var pause: (Int) -> Duration = { .seconds(2 * $0 * $0) }

    /// Whether `download` came through. False once it is given up, or when nobody waits for it any more. `failed` is told
    /// of every failure, with how many there were.
    func run(_ download: () async throws -> Void, failed: (Int, any Error) -> Void) async -> Bool {
        for count in 1 ... tries {
            do {
                try await download()
                return true
            } catch {
                guard !Task.isCancelled else { return false }
                failed(count, error)
            }
            guard count < tries else { break }
            try? await Task.sleep(for: pause(count))
            guard !Task.isCancelled else { break }
        }
        return false
    }
}
