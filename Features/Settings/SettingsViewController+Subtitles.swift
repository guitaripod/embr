import EmbrCore
import UIKit

/// The Subtitles page: what is written on streams the viewer understands and on all others, how it looks, what it may
/// cost, and the marks on chat messages the streamer reads aloud, which the same listening finds.
extension SettingsViewController {
    func subtitleSections() -> [SettingsSection] {
        let preferences = store.current.subtitlePreferences
        let languages = SubtitleController.viewerLanguages.map(SubtitleCopy.name(of:)).formatted(.list(type: .and))
        var messages = [subtitleToggle("subtitles.ticks", String(localized: "Mark Messages Read Aloud"), preferences.marksAnswers, keywords: [String(localized: "Read aloud"), String(localized: "Chat")]) { $0.ticks = $1 ? nil : false }]
        if preferences.marksAnswers {
            messages.append(subtitleToggle("subtitles.buzz", String(localized: "Buzz Before Mine"), preferences.buzzesForAnswers, keywords: [String(localized: "Haptics"), String(localized: "Vibration")]) { $0.buzzes = $1 ? nil : false })
        }
        return [
            SettingsSection(
                id: "subtitles.streams",
                header: String(localized: "When the Streamer Speaks", comment: "Settings header above a choice for My Languages and one for Other Languages"),
                footer: String(localized: "My Languages are the ones in iOS Settings: \(languages). The subtitle button on a stream changes the same choices. Embr writes everything down on this device and forgets it when you leave the stream."),
                items: [
                    subtitleChoice("subtitles.own", String(localized: "My Languages", comment: "Settings: what to write when the streamer speaks a language the viewer reads"), preferences.own, asSpokenFirst: true) { $0.own = $1 },
                    subtitleChoice("subtitles.foreign", String(localized: "Other Languages", comment: "Settings: what to write when the streamer speaks a language the viewer does not read"), preferences.foreign, asSpokenFirst: false) { $0.foreign = $1 },
                ]
            ),
            SettingsSection(id: "subtitles.look", items: [
                SettingsItem(id: "subtitles.style", title: SubtitleCopy.styleAndSize, keywords: [String(localized: "Font", comment: "Subtitle look part"), String(localized: "Text Size"), String(localized: "Founding Member")], kind: .link(value: SubtitleLookStore.shared.look(for: nil).title) { presenter in
                    presenter.present(SubtitleLookViewController.sheet(from: presenter), animated: true)
                }),
                subtitleToggle("subtitles.slurs", String(localized: "Hide Slurs"), preferences.hidesSlurs, keywords: [String(localized: "Safety & Moderation")]) { $0.writesSlurs = $1 ? nil : true },
            ]),
            SettingsSection(
                id: "subtitles.data",
                footer: String(localized: "Subtitles read the stream's sound a second time, about 72 MB an hour."),
                items: [subtitleToggle("subtitles.mobileData", SubtitleCopy.mobileData, preferences.usesMobileData, keywords: [String(localized: "Cellular")]) { $0.onMobileData = $1 ? true : nil }]
            ),
            SettingsSection(
                id: "subtitles.messages",
                header: String(localized: "Your Messages"),
                footer: String(localized: "When the streamer reads a chat message aloud, Embr marks it in chat. Embr hears the stream a few seconds before you do, so it can buzz just before yours is read. Without subtitles it listens for a minute after you write."),
                items: messages
            ),
        ]
    }

    /// Every language Apple translates into, for the page's menus, asked for once.
    func loadSubtitleTargets() {
        guard subtitleTargets.isEmpty, ListeningLanguages.isOffered else { return }
        Task {
            subtitleTargets = await ListeningLanguages.shared.translationTargets()
            if !subtitleTargets.isEmpty { redrawPages() }
        }
    }

    /// A menu of what to write: nothing, the streamer's own words, or a translation, the viewer's languages first.
    private func subtitleChoice(_ id: String, _ title: String, _ stored: String?, asSpokenFirst: Bool, set: @escaping (inout SubtitlePreferences, String?) -> Void) -> SettingsItem {
        let current = SubtitleChoice(stored: stored)
        var translations = SubtitleController.viewerLanguages.map(Locale.Language.init(identifier:))
        let others = subtitleTargets
            .map { (SubtitleCopy.targetName(of: $0), $0) }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            .map(\.1)
        for language in others where !translations.contains(where: { $0.isEquivalent(to: language) }) { translations.append(language) }
        if case .translated(let chosen) = current {
            let language = Locale.Language(identifier: chosen)
            if !translations.contains(where: { $0.isEquivalent(to: language) }) { translations.append(language) }
        }
        var choices: [SubtitleChoice] = [.off] + translations.map { .translated($0.minimalIdentifier) }
        choices.insert(.asSpoken, at: asSpokenFirst ? 1 : 2)
        let chosen = choices.first { $0.isSame(as: current) } ?? .off
        return SettingsItem(
            id: id, title: title, keywords: [String(localized: "Captions"), "CC", String(localized: "Translation")],
            kind: .menu(value: SubtitleCopy.title(of: chosen), choices: choices.map { choice in
                SettingsChoice(title: SubtitleCopy.title(of: choice), isSelected: choice == chosen) { [weak self] in
                    self?.updateSubtitles { set(&$0, choice.stored) }
                }
            })
        )
    }

    private func subtitleToggle(_ id: String, _ title: String, _ isOn: Bool, keywords: [String] = [], set: @escaping (inout SubtitlePreferences, Bool) -> Void) -> SettingsItem {
        SettingsItem(id: id, title: title, keywords: keywords + [SubtitleCopy.title], kind: .toggle(isOn: isOn) { [weak self] on in
            self?.updateSubtitles { set(&$0, on) }
        })
    }

    private func updateSubtitles(_ edit: (inout SubtitlePreferences) -> Void) {
        var preferences = store.current.subtitlePreferences
        edit(&preferences)
        store.update { $0.subtitles = preferences }
    }
}

private extension SubtitleChoice {
    /// The same choice, however its language is written: "en" and "en-US" are one.
    func isSame(as other: SubtitleChoice) -> Bool {
        guard case .translated(let mine) = self, case .translated(let theirs) = other else { return self == other }
        return Locale.Language(identifier: mine).isEquivalent(to: Locale.Language(identifier: theirs))
    }
}
