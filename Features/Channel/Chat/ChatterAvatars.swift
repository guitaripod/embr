import Combine
import UIKit
import EmbrCore
import MidgarCore

/// Profile pictures for the people in a chat list, by Twitch user id. Rows ask for the ones they show; the ids are
/// gathered for a moment and looked up a hundred at a time, each picture is decoded at the size it is drawn, and
/// `loaded` names the ids whose pictures arrived so their rows can redraw. Until then a row shows its letter on its
/// name color. Everything stays in memory for the session.
@MainActor
final class ChatterAvatars {
    static let shared = ChatterAvatars()
    static let side: CGFloat = 34

    /// Ids whose pictures arrived since the last announcement.
    let loaded = PassthroughSubject<Set<String>, Never>()

    private let api: TwitchAPIClient
    private let images: ImageLoading
    private var urls: [String: URL] = [:]
    private var missing = Set<String>()
    private var pending = Set<String>()
    private var loading = Set<String>()
    private var arrived = Set<String>()
    private var flush: Task<Void, Never>?
    private var announce: Task<Void, Never>?
    private let pictures = NSCache<NSString, UIImage>()
    private let letters = NSCache<NSString, UIImage>()
    private let lookupLimit = 100
    private let memoryLimit = 20_000

    init(api: TwitchAPIClient = .shared, images: ImageLoading = AppContainer.shared.images) {
        self.api = api
        self.images = images
        pictures.countLimit = 600
        letters.countLimit = 400
    }

    func picture(for userID: String) -> UIImage? {
        pictures.object(forKey: userID as NSString)
    }

    /// Asks for someone's picture; a row calls this as it comes on screen.
    func want(_ userID: String, scale: CGFloat) {
        guard !userID.isEmpty, !userID.hasPrefix("login:"), picture(for: userID) == nil,
              !missing.contains(userID), !loading.contains(userID) else { return }
        if let url = urls[userID] {
            load(userID, from: url, scale: scale)
            return
        }
        pending.insert(userID)
        guard flush == nil else { return }
        flush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            await self?.lookUpPending(scale: scale)
        }
    }

    /// Someone's first letter on their name color, the picture's stand-in.
    func letter(_ name: String, color: UIColor, traits: UITraitCollection) -> UIImage {
        let initial = name.first.map { String($0).uppercased() } ?? "?"
        let fill = color.resolvedColor(with: traits)
        let key = "\(initial)|\(fill.description)|\(traits.displayScale)" as NSString
        if let cached = letters.object(forKey: key) { return cached }
        let side = Self.side
        let format = UIGraphicsImageRendererFormat()
        format.scale = traits.displayScale
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            fill.withAlphaComponent(0.22).setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).fill()
            let text = initial as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: side * 0.42, weight: .bold),
                .foregroundColor: fill
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), withAttributes: attributes)
        }
        letters.setObject(image, forKey: key)
        return image
    }

    private func lookUpPending(scale: CGFloat) async {
        flush = nil
        let batch = Array(pending.prefix(lookupLimit))
        pending.subtract(batch)
        if !pending.isEmpty {
            flush = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                await self?.lookUpPending(scale: scale)
            }
        }
        loading.formUnion(batch)
        let users = (try? await api.users(ids: batch)) ?? []
        loading.subtract(batch)
        forgetIfFull()
        var found = Set<String>()
        for user in users {
            guard let url = user.profileImageURL else { continue }
            urls[user.id] = url
            found.insert(user.id)
        }
        missing.formUnion(Set(batch).subtracting(found))
        for id in found {
            if let url = urls[id] { load(id, from: url, scale: scale) }
        }
    }

    private func load(_ userID: String, from url: URL, scale: CGFloat) {
        loading.insert(userID)
        Task { [weak self] in
            guard let self else { return }
            let image = await self.images.avatarImage(for: url, side: Self.side, scale: scale)
            self.loading.remove(userID)
            guard let image else {
                self.missing.insert(userID)
                return
            }
            self.pictures.setObject(image, forKey: userID as NSString)
            self.arrived.insert(userID)
            self.announceSoon()
        }
    }

    /// Pictures arrive one by one; rows redraw for them a few times a second rather than once each.
    private func announceSoon() {
        guard announce == nil else { return }
        announce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            self.announce = nil
            let ids = self.arrived
            self.arrived.removeAll()
            if !ids.isEmpty { self.loaded.send(ids) }
        }
    }

    private func forgetIfFull() {
        guard urls.count + missing.count > memoryLimit else { return }
        urls.removeAll()
        missing.removeAll()
    }
}
