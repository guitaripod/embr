#if DEBUG
import EmbrCore
import UIKit

/// Pages that are otherwise reached only by a tap inside another one, opened by themselves with
/// `-screenshotRoute page -screenshotPage keywords|blocked|terms|privacy|permissions|quickmessages|adinfo|article`.
extension ScreenshotRouter {
    static func openPage(_ name: String?, on tabBar: RootTabBarController) {
        guard let page = page(name) else { return }
        guard name != "adinfo" else {
            after(1) {
                SheetShape.prepare(page, from: tabBar)
                tabBar.present(page, animated: false)
            }
            return
        }
        let isArticle = name == "article"
        tabBar.select(isArticle ? .top : .settings)
        after(0.6) {
            (isArticle ? tabBar.selectedNavigationController : tabBar.settingsNavigationController)?.pushViewController(page, animated: false)
        }
    }

    private static func page(_ name: String?) -> UIViewController? {
        switch name {
        case "keywords":
            if DemoWorld.isActive { SettingsStore.shared.update { $0.mutedKeywords = ["spoiler", "final boss", "giveaway"] } }
            return MutedKeywordsViewController()
        case "blocked": return BlockedUsersViewController()
        case "terms": return LegalViewController(title: LegalText.termsTitle, body: LegalText.terms)
        case "privacy": return LegalViewController(title: LegalText.privacyTitle, body: LegalText.privacy)
        case "permissions": return StudioPermissionsViewController(granted: [.chat, .followers, .support]) { _, _ in }
        case "quickmessages": return StudioQuickMessagesViewController()
        case "adinfo": return AdInfoViewController()
        case "article": return ArticleReaderViewController(article: posedArticle, chapter: nil)
        default: return nil
        }
    }

    private static var posedArticle: GrokipediaArticle {
        let words = "Hollow Circuit is a roguelike about a workshop under a city, where every run hands the player a different set of tools and a different door to leave by."
        return GrokipediaArticle(
            slug: "hollow-circuit", title: "Hollow Circuit", lead: [.paragraph(words)],
            sections: ["Development and release", "Gameplay", "Reception among players and critics"].map {
                .init(title: $0, level: 2, blocks: [.paragraph(words), .bullet("Forty tools"), .bullet("Nine doors")])
            })
    }
}
#endif
