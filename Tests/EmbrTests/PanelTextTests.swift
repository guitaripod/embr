import Testing
import UIKit
import EmbrCore
@testable import Embr

@Suite("Profile panels")
@MainActor
struct PanelTextTests {
    @Test("Markdown reads as Twitch shows it, and only real links open")
    func markdown() {
        let text = PanelText.attributed("# Rules\n- **Be** kind\n\n\n\nSee [the site](https://example.com/a_b) or www.twitch.tv\n![x](https://e.com/i.png)[bad](javascript:alert(1))")
        #expect(text.string.hasPrefix("Rules\n• Be kind\nSee the site or www.twitch.tv"))
        #expect(!text.string.contains("i.png"))
        var links: [String] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let url = value as? URL { links.append(url.absoluteString) }
        }
        #expect(links == ["https://example.com/a_b", "http://www.twitch.tv"])
        let mail = PanelText.attributed("For business inquiries--zack@example.com")
        let address = (mail.string as NSString).range(of: "zack")
        #expect((mail.attribute(.link, at: address.location, effectiveRange: nil) as? URL)?.absoluteString == "mailto:zack@example.com")
        #expect(mail.attribute(.link, at: address.location - 3, effectiveRange: nil) == nil)
        #expect(!PanelText.hasLinks(PanelText.attributed("Just words")))
        #expect(PanelText.hasLinks(PanelText.attributed("me@example.com")))
    }

    @Test("A site is named without the scheme and www")
    func sites() throws {
        #expect(PanelText.site(of: try #require(URL(string: "https://www.YouTube.com/c/x"))) == "youtube.com")
        #expect(PanelText.site(of: try #require(URL(string: "https://otk.to/cd"))) == "otk.to")
    }

    @Test("A row held too low for its pictures keeps its width", arguments: [320.0, 420.0, 700.0])
    func widthHolds(width: Double) throws {
        let page = DetailPageView()
        page.frame = CGRect(x: 0, y: 0, width: width, height: 800)
        let window = UIWindow(frame: page.frame)
        window.addSubview(page)
        window.isHidden = false
        let pictures = (0..<8).map { _ in UIView() }
        NSLayoutConstraint.activate(pictures.map { $0.heightAnchor.constraint(equalTo: $0.widthAnchor, multiplier: 1.2) })
        let section = UIStackView(arrangedSubviews: pictures)
        section.axis = .vertical
        page.setBlocks([DetailBlock("pictures", "1") { section }])
        page.layoutIfNeeded()
        page.scrollView.scrollToRow(at: IndexPath(row: 0, section: 1), at: .top, animated: false)
        page.layoutIfNeeded()
        #expect(abs(section.bounds.width - page.contentWidth) < 1)
        let cell = try #require(page.scrollView.cellForRow(at: IndexPath(row: 0, section: 1)))
        cell.frame.size.height = 320
        cell.layoutIfNeeded()
        #expect(abs(section.bounds.width - page.contentWidth) < 1)
    }

    @Test("The wall fills the page's width with every panel")
    func wall() throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 400)).image { _ in }
        let url = try #require(URL(string: "https://example.com/p.png"))
        let panels = (0..<5).map { StreamerProfile.Panel(id: "\($0)", title: $0 == 2 ? "Rules" : "", text: "", imageURL: url, linkURL: url) }
        let wall = PanelWall(panels, pictures: [url: picture], width: 388, singleColumn: false) { _ in }
        #expect(wall.bands == [.columns([[0], [1]]), .spanning(2), .columns([[3], [4]])])
        let row = wall.view(of: wall.bands[0])
        let size = row.systemLayoutSizeFitting(CGSize(width: 388, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        #expect(size.width == 388)
        #expect(size.height > 188 * 1.25)
    }
}
