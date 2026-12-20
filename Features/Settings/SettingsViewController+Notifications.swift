import UIKit
import UserNotifications
import EmbrCore
import MidgarCore

/// The Notifications page: whether iOS lets Embr notify, which channels send live alerts, what a notification carries,
/// and quiet hours. iOS Settings links here from Embr's notifications.
extension SettingsViewController {
    func notificationSections() -> [SettingsSection] {
        let preferences = store.current.notificationPreferences
        var sections = [systemSection()]
        sections.append(SettingsSection(
            id: "notifications.live",
            header: String(localized: "Live Alerts"),
            footer: String(localized: "Every channel is quiet until you pick it, or press and hold any channel and choose Notify Me When Live. Category Changes tells you when a favorite switches game mid-stream. Group When Many Go Live puts everyone but your favorites in one notification when more than three go live at once."),
            items: liveAlertItems(preferences)
        ))
        sections.append(SettingsSection(
            id: "notifications.style",
            header: String(localized: "Style"),
            footer: String(localized: "Stream Picture shows what is on screen as a channel goes live when you press and hold its notification."),
            items: [
                notificationToggle("notifications.picture", String(localized: "Stream Picture"), preferences.streamPicture, keywords: [String(localized: "Thumbnail"), String(localized: "Rich")]) { $0.streamPicture = $1 },
                notificationToggle("notifications.sound", String(localized: "Sound"), preferences.sound) { $0.sound = $1 },
                notificationToggle("notifications.whispers", String(localized: "Whispers"), preferences.whispers, keywords: [String(localized: "Messages")]) { $0.whispers = $1 },
            ]
        ))
        var quiet = [notificationToggle("notifications.quiet", String(localized: "Quiet Hours"), preferences.quietHours, keywords: [String(localized: "Do Not Disturb"), String(localized: "Night")]) { $0.quietHours = $1 }]
        if preferences.quietHours {
            quiet.append(quietTimeItem("notifications.quietStart", String(localized: "From"), minutes: preferences.quietStart) { $0.quietStart = $1 })
            quiet.append(quietTimeItem("notifications.quietEnd", String(localized: "Until"), minutes: preferences.quietEnd) { $0.quietEnd = $1 })
        }
        sections.append(SettingsSection(
            id: "notifications.quietHours",
            footer: String(localized: "In quiet hours notifications still arrive in Notification Center, without a sound and without lighting the screen."),
            items: quiet
        ))
        return sections
    }

    private var notificationsAllowed: Bool {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    private func systemSection() -> SettingsSection {
        switch notificationStatus {
        case .notDetermined:
            return SettingsSection(id: "notifications.system", footer: String(localized: "Let Embr tell you when a channel you pick goes live, with the stream's picture."), items: [
                SettingsItem(id: "notifications.allow", title: String(localized: "Allow Notifications"), kind: .action(role: .accent) { [weak self] _, _ in
                    self?.requestNotifications()
                }),
            ])
        case .denied:
            return SettingsSection(id: "notifications.system", footer: String(localized: "Notifications are off for Embr in iOS Settings, so nothing below reaches your lock screen."), items: [
                SettingsItem(id: "notifications.allow", title: String(localized: "Turn On in iOS Settings"), kind: .action(role: .accent) { _, _ in
                    Self.openSystemNotificationSettings()
                }),
            ])
        default:
            return SettingsSection(id: "notifications.system", footer: String(localized: "Banner style, the Lock Screen and Notification Summary are set in iOS Settings."), items: [
                SettingsItem(id: "notifications.system", title: String(localized: "iOS Notification Settings"), keywords: [String(localized: "Banner"), String(localized: "Lock Screen")], kind: .link(value: notificationsAllowed ? String(localized: "On") : nil) { _ in
                    Self.openSystemNotificationSettings()
                }),
            ])
        }
    }

    private func liveAlertItems(_ preferences: NotificationPreferences) -> [SettingsItem] {
        let center = LiveAlertCenter.shared
        let modes: [(LiveAlertMode, String)] = [
            (.picked, String(localized: "Channels I Pick", comment: "Live alerts mode, the default: only channels the viewer turned on")),
            (.favorites, String(localized: "Favorites and Channels I Pick", comment: "Live alerts mode")),
            (.everyone, String(localized: "Everyone I Follow", comment: "Live alerts mode")),
            (.off, String(localized: "Off", comment: "Live alerts mode")),
        ]
        var items = [SettingsItem(id: "notifications.mode", title: String(localized: "Notify Me About", comment: "Live alerts menu"), keywords: [String(localized: "Live Alerts"), String(localized: "Go Live")], kind: .menu(
            value: modes.first { $0.0 == center.mode }?.1 ?? "",
            choices: modes.map { mode, title in
                SettingsChoice(title: title, isSelected: mode == center.mode) { [weak self] in
                    center.mode = mode
                    if mode != .off, self?.notificationStatus == .notDetermined { self?.requestNotifications() }
                }
            }
        ))]
        if case .authenticated = authState {
            let picked = center.pickedCount
            items.append(SettingsItem(id: "notifications.channels", title: String(localized: "Choose Channels", comment: "Title of the page that picks which channels send live alerts"), kind: .link(value: picked > 0 ? picked.formatted() : nil) { presenter in
                presenter.navigationController?.pushViewController(LiveAlertChannelsViewController(), animated: true)
            }))
        }
        if center.mode != .off {
            items.append(notificationToggle("notifications.category", String(localized: "Category Changes"), preferences.categoryChanges, keywords: [String(localized: "Game")]) { $0.categoryChanges = $1 })
            items.append(notificationToggle("notifications.group", String(localized: "Group When Many Go Live"), preferences.groupsCrowds, keywords: [String(localized: "Digest")]) { $0.groupsCrowds = $1 })
        }
        return items
    }

    /// A switch row that writes one notification preference.
    private func notificationToggle(_ id: String, _ title: String, _ isOn: Bool, keywords: [String] = [], set: @escaping (inout NotificationPreferences, Bool) -> Void) -> SettingsItem {
        let store = store
        return SettingsItem(id: id, title: title, keywords: keywords + [String(localized: "Notifications")], kind: .toggle(isOn: isOn) { on in
            store.update { settings in
                var preferences = settings.notificationPreferences
                set(&preferences, on)
                settings.notifications = preferences
            }
        })
    }

    /// A menu of the day's half hours for one end of quiet hours.
    private func quietTimeItem(_ id: String, _ title: String, minutes: Int, set: @escaping (inout NotificationPreferences, Int) -> Void) -> SettingsItem {
        let store = store
        let times = stride(from: 0, to: 1440, by: 30).map { $0 }
        return SettingsItem(id: id, title: title, keywords: [String(localized: "Quiet Hours")], kind: .menu(
            value: Self.clockTime(minutes),
            choices: times.map { time in
                SettingsChoice(title: Self.clockTime(time), isSelected: time == minutes) {
                    store.update { settings in
                        var preferences = settings.notificationPreferences
                        set(&preferences, time)
                        settings.notifications = preferences
                    }
                }
            }
        ))
    }

    /// "23:00" or "11:00 PM", as the viewer's locale writes a time of day.
    private static func clockTime(_ minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func requestNotifications() {
        Task {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: LiveAlertCenter.authorizationOptions)) ?? false
            MidgarLog.info("notifications authorization from Settings granted=\(granted)", category: .app)
            self.readNotificationStatus()
        }
    }

    private static func openSystemNotificationSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
