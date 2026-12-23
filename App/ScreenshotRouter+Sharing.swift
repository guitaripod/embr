#if DEBUG
import EmbrCore
import MidgarCore
import UIKit

/// Sharing posed for captures and hands-free checks: `sharepicture` turns the newest chat line of `-screenshotChannel` into
/// a picture and leaves it in `Library/Logs/share-picture.png`, `sharecompose` writes a line to send along (`-screenshotShareText`), `sharesheet` opens the system sheet and
/// `lineuppicker` picks a lineup from the favorites. A shared link with words, or a lineup, opens with the `open` route.
extension ScreenshotRouter {
    static func poseSharing(_ route: String, on tabBar: RootTabBarController, deepLinks: DeepLinkRouter) {
        if route == "lineuppicker" {
            tabBar.select(.following)
            after(2) { LineupPickerViewController.present(from: tabBar) }
            return
        }
        ScreenshotHarness.channelPose = route == "sharepicture" ? .chat : ScreenshotHarness.channelPose
        openChannel(option("Channel"), deepLinks: deepLinks, tabBar: tabBar)
        after(option("ShareAt").flatMap(Double.init) ?? 7) {
            guard let page = tabBar.selectedNavigationController?.topViewController as? ChannelViewController else { return }
            switch route {
            case "sharesheet":
                page.share(from: nil)
            case "sharecompose":
                let composer = ShareComposerViewController(page: page.pageToShare)
                let navigation = UINavigationController(rootViewController: composer)
                page.present(navigation, animated: false)
                after(2) { composer.write(option("ShareText") ?? "", signed: option("ShareName") ?? "") }
            default:
                guard let chat = chatController(in: page), let newest = chat.appliedRows.last?.message else { return }
                let picture = ChatPictureViewController(scene: chat.scene(endingWith: newest, page: page.pageToShare))
                page.present(UINavigationController(rootViewController: picture), animated: false)
                let length = option("ShareLength").flatMap(Int.init) ?? 0
                after(1) { picture.pose(length: length, hidesNames: option("HideNames") == "1") }
                after(4) { picture.writePicture() }
            }
        }
    }
}
#endif
