import UIKit

/// The Floating Player page: a moving picture of what becomes of a stream that is left, then the choices for another page
/// of Embr and for other apps, each drawn as it ends.
extension SettingsViewController {
    func floatingSections() -> [SettingsSection] {
        let settings = store.current
        leavingChoices?.show(choicesInEmbr)
        floatingChatChoices?.show(choicesElsewhere)
        var inEmbr = [SettingsItem(id: "leavingStream", title: String(localized: "In Embr"), kind: .custom { [weak self] in
            let view = FloatingChoicesView(self?.choicesInEmbr ?? [])
            self?.leavingChoices = view
            return view
        })]
        if settings.leavingStream == .withChat { inEmbr.append(linesItem(settings)) }
        if settings.leavingStream != .stop {
            inEmbr.append(SettingsItem(
                id: "floatingPlayerRises", title: String(localized: "Rise into View"), keywords: floatingKeywords,
                kind: .toggle(isOn: settings.floatingPlayerRisesEnabled) { [weak self] on in
                    self?.changeFloating(.inEmbr) { $0.floatingPlayerRisesEnabled = on }
                }
            ))
        }
        var elsewhere = [SettingsItem(id: "pictureInPictureChat", title: String(localized: "Chat in Picture in Picture"), kind: .custom { [weak self] in
            let view = FloatingChoicesView(self?.choicesElsewhere ?? [])
            self?.floatingChatChoices = view
            return view
        })]
        if settings.floatingChat != .off { elsewhere.append(windowItem(settings)) }
        var sections = [
            SettingsSection(id: "floating.demo", items: [
                SettingsItem(id: "floating.demo", title: String(localized: "Floating Player"), kind: .custom { [weak self] in
                    let demo = FloatingDemoView(store: self?.store ?? .shared)
                    self?.floatingDemo = demo
                    return demo
                }),
            ]),
            SettingsSection(
                id: "floating.inEmbr", header: String(localized: "In Embr"),
                footer: String(localized: "What happens when you leave a stream for another page of Embr. Pull the player up or down to change its size as you watch."),
                items: inEmbr
            ),
            SettingsSection(
                id: "floating.elsewhere", header: String(localized: "In Other Apps"),
                footer: String(localized: "The chat goes along when a stream or a past broadcast floats over your other apps."),
                items: elsewhere
            ),
        ]
        if !settings.floatsAsStandard {
            sections.append(SettingsSection(id: "floating.reset", items: [
                SettingsItem(id: "floating.standard", title: String(localized: "Restore Defaults"), kind: .action(role: .accent) { [weak self] _, _ in
                    self?.changeFloating(.inEmbr) { $0.floatAsStandard() }
                }),
            ]))
        }
        return sections
    }

    /// Saves a change and has the moving picture play the half it belongs to.
    private func changeFloating(_ half: FloatingDemoView.Half, _ change: @escaping (inout Settings) -> Void) {
        store.update(change)
        floatingDemo?.play(half)
    }

    private var floatingKeywords: [String] {
        [String(localized: "Floating Player"), String(localized: "Picture in Picture")]
    }

    private var choicesInEmbr: [FloatingChoicesView.Choice] {
        LeavingStreamChoice.allCases.map { value in
            var settings = store.current
            settings.leavingStream = value
            return FloatingChoicesView.Choice(
                title: value.title, scene: FloatingDemoView.ending(of: .inEmbr, with: settings), isChosen: value == store.current.leavingStream
            ) { [weak self] in self?.changeFloating(.inEmbr) { $0.leavingStream = value } }
        }
    }

    private var choicesElsewhere: [FloatingChoicesView.Choice] {
        FloatingChatChoice.allCases.map { value in
            var settings = store.current
            settings.floatingChat = value
            return FloatingChoicesView.Choice(
                title: value.label, scene: FloatingDemoView.ending(of: .elsewhere, with: settings), isChosen: value == store.current.floatingChat
            ) { [weak self] in self?.changeFloating(.elsewhere) { $0.floatingChat = value } }
        }
    }

    private func linesItem(_ settings: Settings) -> SettingsItem {
        let range = Settings.floatingChatLinesRange
        return SettingsItem(id: "floatingPlayerLines", title: String(localized: "Lines of Chat"), keywords: floatingKeywords, kind: .stepper(
            value: Double(settings.floatingChatLines), range: Double(range.lowerBound)...Double(range.upperBound), step: 1,
            format: { Int($0).formatted() },
            commit: { [weak self] value in self?.changeFloating(.inEmbr) { $0.floatingChatLines = Int(value) } }
        ))
    }

    private func windowItem(_ settings: Settings) -> SettingsItem {
        SettingsItem(id: "floatingWindow", title: String(localized: "Window Size"), keywords: floatingKeywords, kind: .menu(
            value: settings.floatingWindowOpening.title,
            choices: FloatingWindowOpening.allCases.map { opening in
                SettingsChoice(title: opening.title, isSelected: opening == settings.floatingWindowOpening) { [weak self] in
                    self?.changeFloating(.elsewhere) { $0.floatingWindowOpening = opening }
                }
            }
        ))
    }
}
