import UIKit
import MidgarKit
import MidgarUI

/// The Help & Feedback and About pages and their actions: the bug board, sharing the logs and the app, the source
/// code. Each action presents from the page the row was tapped on, which is the one on screen.
extension SettingsViewController {
    func helpSections() -> [SettingsSection] {
        [
            SettingsSection(id: "help.contact", items: [
                bugBoardItem(),
                SettingsItem(id: "shareLogs", title: String(localized: "Share Diagnostic Logs"), kind: .action(role: .accent) { [weak self] presenter, source in
                    self?.shareLogs(from: presenter, source: source)
                }),
            ]),
            SettingsSection(id: "help.share", items: [
                SettingsItem(id: "rateApp", title: String(localized: "Rate Embr"), kind: .action(role: .accent) { _, _ in
                    UIApplication.shared.open(AppStoreLinks.writeReview)
                }),
                SettingsItem(id: "shareApp", title: String(localized: "Share Embr"), kind: .action(role: .accent) { [weak self] presenter, source in
                    self?.shareApp(from: presenter, source: source)
                }),
            ]),
        ]
    }

    func aboutSections() -> [SettingsSection] {
        [
            SettingsSection(id: "about.app", footer: String(localized: "Embr is an independent, open-source Twitch client. Not affiliated with Twitch."), items: [
                SettingsItem(id: "version", title: String(localized: "Version"), kind: .value(Self.versionString)),
                SettingsItem(id: "github", title: String(localized: "GitHub"), keywords: [String(localized: "Source Code")], kind: .link(value: nil) { [weak self] presenter in
                    self?.openGitHub(from: presenter)
                }),
                SettingsItem(id: "usageCounts", title: MidgarUsageCounts.title, kind: .link(value: MidgarUsageCounts.status) { [weak self] presenter in
                    self?.push(MidgarUsageCountsViewController(), from: presenter)
                }),
                SettingsItem(id: "termsOfUse", title: String(localized: "Terms of Use"), kind: .link(value: nil) { [weak self] presenter in
                    self?.push(LegalViewController(title: LegalText.termsTitle, body: LegalText.terms), from: presenter)
                }),
                SettingsItem(id: "privacyPolicy", title: String(localized: "Privacy Policy"), kind: .link(value: nil) { [weak self] presenter in
                    self?.push(LegalViewController(title: LegalText.privacyTitle, body: LegalText.privacy), from: presenter)
                }),
            ]),
        ]
    }

    static var versionString: String {
        MidgarVersionInfo().display
    }

    func openGitHub(from presenter: UIViewController) {
        guard let url = URL(string: "https://github.com/guitaripod/embr") else { return }
        presenter.openWebLink(url)
    }

    func shareLogs(from presenter: UIViewController, source sourceView: UIView?) {
        let urls = MidgarLog.logFileURLs
        guard !urls.isEmpty else {
            let alert = UIAlertController(title: String(localized: "No Logs Yet"), message: String(localized: "Diagnostic logs will appear here after you use the app."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            presenter.present(alert, animated: true)
            return
        }
        present(UIActivityViewController(activityItems: urls, applicationActivities: nil), from: presenter, source: sourceView)
    }

    func shareApp(from presenter: UIViewController, source sourceView: UIView?) {
        present(UIActivityViewController(activityItems: AppStoreLinks.shareItems, applicationActivities: nil), from: presenter, source: sourceView)
    }

    private func present(_ activity: UIActivityViewController, from presenter: UIViewController, source sourceView: UIView?) {
        if let popover = activity.popoverPresentationController {
            popover.sourceView = sourceView ?? presenter.view
            popover.sourceRect = (sourceView ?? presenter.view).bounds
        }
        presenter.present(activity, animated: true)
    }
}
