import Foundation
import CryptoKit
import EmbrCore
import MidgarCore

/// Answers that change slowly (a category's IGDB id, a game's IGDB entry, its Steam store page, an encyclopedia
/// article), kept on disk so a page seen again asks no one, not even after a relaunch. Each request names how old an
/// answer it accepts. Bounded: nothing older than ``maxAge``, at most ``byteCap`` (16 MB) with the least recently read
/// out first, pruned on first use and every hour while the app runs, and touched when read.
actor ResponseShelf {
    static let shared = ResponseShelf()

    static let maxAge: TimeInterval = 30 * 24 * 3600
    static let largestAnswer = 2 * 1024 * 1024
    static let pruneEvery: Duration = .seconds(3600)

    private let directory: URL
    private let byteCap: Int
    private let fileManager = FileManager()
    private var pruning: Task<Void, Never>?
    private var hits = 0
    private var misses = 0

    init(directory: URL? = nil, byteCap: Int = 16 * 1024 * 1024) {
        self.byteCap = byteCap
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? caches.appendingPathComponent("ResponseShelf", isDirectory: true)
    }

    /// The kept answer to `request` when it is younger than `maxAge`; reading it makes it the most recently used.
    func body(for request: HTTPRequest, maxAge: TimeInterval, now: Date = Date()) -> Data? {
        startPruning()
        let file = url(for: request)
        guard let created = (try? fileManager.attributesOfItem(atPath: file.path))?[.creationDate] as? Date,
              now.timeIntervalSince(created) < min(maxAge, Self.maxAge),
              let data = try? Data(contentsOf: file)
        else {
            misses += 1
            return nil
        }
        try? fileManager.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        hits += 1
        return data
    }

    func keep(_ body: Data, for request: HTTPRequest) {
        guard !body.isEmpty, body.count <= Self.largestAnswer else { return }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = url(for: request)
        try? fileManager.removeItem(at: file)
        try? body.write(to: file, options: .atomic)
    }

    /// How many asks the shelf answered and how many went to the network since launch.
    func tally() -> (hits: Int, misses: Int) { (hits, misses) }

    func eraseAll() {
        try? fileManager.removeItem(at: directory)
    }

    /// Drops answers past ``maxAge``, then the least recently read until the shelf fits in its byte cap.
    func prune(now: Date = Date()) {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey, .fileSizeKey]
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        var kept: [(url: URL, used: Date, size: Int)] = []
        var removed = 0
        for file in files {
            let values = try? file.resourceValues(forKeys: Set(keys))
            let created = values?.creationDate ?? .distantPast
            if now.timeIntervalSince(created) >= Self.maxAge {
                try? fileManager.removeItem(at: file)
                removed += 1
            } else {
                kept.append((file, values?.contentModificationDate ?? created, values?.fileSize ?? 0))
            }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        for file in kept.sorted(by: { $0.used < $1.used }) where total > byteCap {
            try? fileManager.removeItem(at: file.url)
            total -= file.size
            removed += 1
        }
        MidgarLog.info("response shelf: \(kept.count) kept, \(total / 1024) KB, \(removed) pruned, \(hits) hits, \(misses) misses", category: .api)
    }

    private func startPruning() {
        guard pruning == nil else { return }
        pruning = Task { [weak self] in
            while !Task.isCancelled {
                await self?.prune()
                try? await Task.sleep(for: Self.pruneEvery)
            }
        }
    }

    /// One file per request, named for its method, address and body, so the credentials in its headers never reach disk.
    private func url(for request: HTTPRequest) -> URL {
        var hasher = SHA256()
        hasher.update(data: Data(request.method.rawValue.utf8))
        hasher.update(data: Data(request.url.absoluteString.utf8))
        if let body = request.body { hasher.update(data: body) }
        let name = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name)
    }
}

extension TimeInterval {
    static let day: TimeInterval = 24 * 3600
    static let week: TimeInterval = 7 * day
    static let month: TimeInterval = 30 * day
}
