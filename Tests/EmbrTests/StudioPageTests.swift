import EmbrCore
import Testing
import UIKit

@testable import Embr

/// Studio's page in the shapes a phone gives it, with the moments of the sample stream on it.
@MainActor
@Suite struct StudioPageTests {
    /// An iPhone SE and an iPhone 17 Pro, and what the camera takes from the sides of one that lies on its side.
    nonisolated static let phones: [(upright: CGSize, camera: CGFloat)] = [(CGSize(width: 375, height: 667), 0), (CGSize(width: 402, height: 874), 62)]

    private func open(_ moment: String, letters: UIContentSizeCategory) throws -> (page: StudioViewController, window: TurningWindow) {
        let page = StudioLauncher.samplePage(), window = try TurningWindow(UINavigationController(rootViewController: page))
        page.traitOverrides.preferredContentSizeCategory = letters
        page.showMomentForScreenshot(moment)
        return (page, window)
    }

    private func turn(_ page: StudioViewController, in window: TurningWindow, to size: CGSize, beside camera: CGFloat) async throws {
        try await window.turn(to: size, beside: UIEdgeInsets(top: 0, left: camera, bottom: 0, right: camera), laidOutFirst: true)
        page.relayout(for: size)
        for _ in 0 ..< 3 {
            try await Task.sleep(for: .milliseconds(50))
            page.view.layoutIfNeeded()
        }
    }

    /// Studio's own words in sight that have less room than they ask for or stand past an edge of what cuts them off. The
    /// chat's rows and the stream's title are the streamer's and may be cut.
    private func cutWords(on page: StudioViewController) -> [String] {
        let chat = page.children.first?.view ?? UIView()
        return page.view.descendants(of: UILabel.self).filter { label in
            guard let text = label.text, !text.isEmpty, text != StudioSample.channel.title, !label.isDescendant(of: chat) else { return false }
            let holders = Array(sequence(first: label as UIView, next: { $0 === page.view ? nil : $0.superview }))
            guard holders.allSatisfy({ !$0.isHidden && $0.alpha > 0 }) else { return false }
            let whole = label.textRect(forBounds: CGRect(x: 0, y: 0, width: label.numberOfLines == 1 ? 10_000 : label.bounds.width, height: 10_000), limitedToNumberOfLines: 0).size
            let shrinks = label.adjustsFontSizeToFitWidth && label.minimumScaleFactor > 0
            if label.bounds.height < whole.height - 1 || (!shrinks && label.bounds.width < whole.width - 1) { return true }
            let scroll = holders.firstIndex { $0 is UIScrollView } ?? holders.endIndex - 1
            return holders[...scroll].dropFirst().contains { holder in
                guard holder.clipsToBounds || holder === page.view else { return false }
                let place = label.convert(label.bounds, to: holder)
                if let scroll = holder as? UIScrollView { return place.maxY > scroll.contentSize.height + 1 }
                return !holder.bounds.insetBy(dx: -1, dy: -1).contains(place)
            }
        }.map { "\($0.text ?? "") \($0.convert($0.bounds, to: page.view))" }
    }

    /// Chat, the ad clock and the alerts under one another have no room on a page less than 400 points high: the goal under the
    /// channel's name was cut in half, the switch between chat and alerts was a line, and a poll showed its bars without a word.
    @Test(arguments: phones, [UIContentSizeCategory.large, .extraExtraExtraLarge])
    func nothingIsCutOnAPhoneLyingOnItsSide(phone: (upright: CGSize, camera: CGFloat), letters: UIContentSizeCategory) async throws {
        for moment in ["", "poll", "prediction", "hype", "raid", "adsoon", "adrun", "spam", "away"] {
            let (page, window) = try open(moment, letters: letters)
            defer { window.close() }
            try await turn(page, in: window, to: phone.upright, beside: 0)
            try await turn(page, in: window, to: CGSize(width: phone.upright.height, height: phone.upright.width), beside: phone.camera)
            let cut = cutWords(on: page)
            #expect(cut.isEmpty, "\(moment.isEmpty ? "nothing" : moment) on the page cuts \(cut.joined(separator: ", "))")
        }
    }

    @Test(arguments: phones, [UIContentSizeCategory.large, .extraExtraExtraLarge])
    func everythingIsBackInItsPlaceOnceThePhoneStandsAgain(phone: (upright: CGSize, camera: CGFloat), letters: UIContentSizeCategory) async throws {
        for moment in ["poll", "spam"] {
            let (page, window) = try open(moment, letters: letters)
            defer { window.close() }
            try await turn(page, in: window, to: phone.upright, beside: 0)
            let words = { page.view.descendants(of: UILabel.self).filter { !$0.isDescendant(of: page.children[0].view) && $0.text?.isEmpty == false } }
            let places = { Dictionary(words().map { ($0.text ?? "", $0.convert($0.bounds, to: page.view)) }, uniquingKeysWith: { first, _ in first }) }
            let before = places()
            #expect(cutWords(on: page).isEmpty)
            try await turn(page, in: window, to: CGSize(width: phone.upright.height, height: phone.upright.width), beside: phone.camera)
            try await turn(page, in: window, to: phone.upright, beside: 0)
            #expect(cutWords(on: page).isEmpty)
            for (text, now) in places() {
                guard let place = before[text] else { continue }
                #expect(abs(now.minX - place.minX) < 1 && abs(now.minY - place.minY) < 1 && abs(now.height - place.height) < 1, "\(moment), \(text): \(place) before, \(now) after")
            }
        }
    }
}
