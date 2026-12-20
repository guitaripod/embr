#if DEBUG
import UIKit
import EmbrCore
import MidgarCore

/// The Library posed for captures and hands-free checks, in memory only: invented clips and broadcasts in the demo
/// world, and on a real device clips and broadcasts fetched live from the curated channels, so the real thumbnails and
/// players are exercised without touching the person's own Library or iCloud.
extension ScreenshotRouter {
    static func poseLibrary(on tabBar: RootTabBarController) {
        Task { @MainActor in
            if option("Library") == "empty" {
                LibraryStore.shared.seedForScreenshots(clips: [], videos: [], progress: [])
                LibraryFreshModel.shared.seedForScreenshots([])
            } else if DemoWorld.isActive {
                poseDemoLibrary()
            } else {
                await poseLiveLibrary(logins: option("Favorites")?.split(separator: ",").map(String.init) ?? ScreenshotHarness.curatedFollowLogins)
            }
            tabBar.select(.library)
            let page = { tabBar.selectedNavigationController?.viewControllers.last { $0 is LibraryViewController } as? LibraryViewController }
            let query = option("LibraryQuery")
            let channel = option("LibraryChannel").flatMap(Int.init)
            if query != nil || channel != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { page()?.poseForScreenshot(query: query, channelIndex: channel) }
            }
            if let seconds = option("LibraryPlay").flatMap(Double.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { page()?.playClips(from: 0, shuffled: false) }
            }
            if let seconds = option("LibraryVOD").flatMap(Double.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                    guard let page = page(), let video = page.firstContinueVideo else { return }
                    MidgarLog.info("library check opens \(video.id) to continue", category: .playback)
                    page.open(video, resuming: true)
                }
            }
            if let seconds = option("LibraryReport").flatMap(Double.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { reportLibrary() }
            }
        }
    }

    /// Logs what the Library holds, for a check that reads `embr.log`.
    private static func reportLibrary() {
        let library = LibraryStore.shared
        let progress = library.progress.values.map { "\($0.id)@\(Int($0.position))" }.sorted().joined(separator: ",")
        MidgarLog.info(
            "Library reads: \(library.clips.count) clips, \(library.videos.count) videos, continue \(library.continueWatching.map(\.id)), fresh \(LibraryFreshModel.shared.videos.count), progress \(progress)",
            category: .persistence)
    }

    private static func poseDemoLibrary() {
        let now = Date()
        let logins = ["lumenfox", "kitsunetea", "pixelpilgrim", "quietmoth", "velvetkraken"]
        var clips: [SavedClip] = []
        for (channelIndex, login) in logins.enumerated() {
            guard let channel = DemoWorld.channel(login: login) else { continue }
            for index in 0..<(channelIndex < 2 ? 4 : 2) {
                guard let clip = demoClip(channel, index: index) else { continue }
                clips.append(SavedClip(clip: clip, savedAt: now.addingTimeInterval(-Double(clips.count) * 5_400)))
            }
        }
        let videos = ["copperlark", "tinkerwick", "bramblejack"].enumerated().compactMap { offset, login in
            DemoWorld.channel(login: login).flatMap { demoVideo($0, index: offset) }.map { SavedVideo(video: $0, savedAt: now.addingTimeInterval(-Double(offset) * 86_400)) }
        }
        let progress = [("orbitalnora", 0, 0.42), ("rookery", 2, 0.71), ("kitsunetea", 3, 0.18)].compactMap { login, index, share -> VideoProgress? in
            guard let channel = DemoWorld.channel(login: login), let video = demoVideo(channel, index: index) else { return nil }
            return VideoProgress(video: video, position: Double(video.durationSeconds) * share, updatedAt: now.addingTimeInterval(-Double(index + 1) * 3_000))
        }
        LibraryStore.shared.seedForScreenshots(clips: clips, videos: videos, progress: progress)
        let fresh = ["crimsoncarto", "thunderpanda", "cobaltcove", "marigoldfm"].compactMap { login in
            DemoWorld.channel(login: login).flatMap { demoVideo($0, index: 0) }
        }
        LibraryFreshModel.shared.seedForScreenshots(fresh)
    }

    private static func demoClip(_ channel: DemoChannel, index: Int) -> Clip? {
        guard let data = try? JSONSerialization.data(withJSONObject: ["data": [DemoTransport.clipItem(channel: channel, index: index)]]) else { return nil }
        return try? HelixDecoder.clips(data).data.first
    }

    private static func demoVideo(_ channel: DemoChannel, index: Int) -> VideoOnDemand? {
        guard let data = try? JSONSerialization.data(withJSONObject: ["data": [DemoTransport.videoItem(channel: channel, index: index)]]) else { return nil }
        return try? HelixDecoder.videos(data).data.first
    }

    private static func poseLiveLibrary(logins: [String]) async {
        let api = AppContainer.shared.api
        let now = Date()
        var clips: [SavedClip] = []
        var videos: [VideoOnDemand] = []
        for login in logins.prefix(5) {
            guard let user = try? await api.user(login: login) else { continue }
            if let page = try? await api.clips(broadcasterID: user.id, after: nil, first: 3) {
                for clip in page.items { clips.append(SavedClip(clip: clip, savedAt: now.addingTimeInterval(-Double(clips.count) * 3_600))) }
            }
            if let page = try? await api.videos(userID: user.id, after: nil, first: 2) { videos += page.items }
        }
        let progress = videos.prefix(2).enumerated().map { offset, video in
            VideoProgress(video: video, position: Double(video.durationSeconds) * (offset == 0 ? 0.35 : 0.6), updatedAt: now.addingTimeInterval(-Double(offset + 1) * 1_800))
        }
        let kept = videos.dropFirst(2).prefix(3).enumerated().map { offset, video in SavedVideo(video: video, savedAt: now.addingTimeInterval(-Double(offset) * 7_200)) }
        LibraryStore.shared.seedForScreenshots(clips: clips, videos: Array(kept), progress: Array(progress))
        LibraryFreshModel.shared.seedForScreenshots(Array(videos.dropFirst(5).prefix(4)))
        MidgarLog.info("library posed live: \(clips.count) clips, \(kept.count) videos, \(progress.count) in progress", category: .persistence)
    }
}
#endif
