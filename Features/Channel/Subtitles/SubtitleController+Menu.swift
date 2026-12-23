import EmbrCore
import UIKit

extension SubtitleController {
    /// The menu under the player's subtitle button, built as it opens so it knows what is on the device.
    func menuElements() async -> [UIMenuElement] {
        let spoken = listening.spokenLanguage
        let locale: Locale? = if let spoken { await languages.speechLocale(for: spoken) } else { nil }
        var sections: [UIMenuElement] = []
        if let spoken, locale == nil {
            sections.append(UIAction(title: SubtitleCopy.unsupported(spoken), attributes: .disabled) { _ in })
        } else {
            sections.append(UIMenu(title: SubtitleCopy.title, options: [.displayInline, .singleSelection], children: await choiceActions(spoken: locale)))
        }
        sections.append(UIMenu(
            title: SubtitleCopy.streamerSpeaks,
            subtitle: spoken.map(SubtitleCopy.name(of:)) ?? SubtitleCopy.twitchSays(nil),
            image: UIImage(systemName: "person.wave.2"),
            children: spokenLanguageMenu.children
        ))
        if locale != nil {
            sections.append(UIAction(title: SubtitleCopy.whatWasSaid, image: UIImage(systemName: "text.quote")) { [weak self] _ in self?.showList() })
        }
        if offersWait {
            sections.append(UIAction(
                title: SubtitleCopy.waitForWords, subtitle: SubtitleCopy.waitCost, image: UIImage(systemName: "hourglass"), state: waitsForWords ? .on : .off
            ) { [weak self] _ in self.map { $0.setWaitsForWords(!$0.waitsForWords) } })
        } else if let delay {
            sections.append(UIAction(
                title: SubtitleCopy.waitForWords, subtitle: SubtitleCopy.fartherBehind(delay), image: UIImage(systemName: "hourglass"), state: declinesDelay ? .off : .on
            ) { [weak self] _ in self.map { $0.setDeclinesDelay(!$0.declinesDelay) } })
        }
        sections.append(UIAction(title: SubtitleCopy.styleAndSize, image: UIImage(systemName: "textformat.size")) { [weak self] _ in self?.showLook() })
        if NetworkMonitor.shared.costs.value {
            let on = store.current.subtitlePreferences.usesMobileData
            sections.append(UIAction(
                title: SubtitleCopy.mobileData, subtitle: SubtitleCopy.mobileDataCost,
                image: UIImage(systemName: "antenna.radiowaves.left.and.right"), state: on ? .on : .off
            ) { [weak self] _ in self?.setUsesMobileData(!on) })
        }
        return sections
    }

    private func choiceActions(spoken: Locale?) async -> [UIMenuElement] {
        let understood = SubtitlePreferences.isRead(spoken?.identifier, by: Self.viewerLanguages)
        let near = nearLanguages(spoken: spoken)
        let modelMissing: Bool = if let spoken { await languages.speechReadiness(of: spoken) == .needsDownload } else { false }
        var translations: [UIMenuElement] = []
        for language in near {
            translations.append(await translationAction(to: language, from: spoken, modelMissing: modelMissing))
        }
        let asSpoken = UIAction(
            title: spoken.map { SubtitleCopy.name(of: $0.identifier) } ?? SubtitleCopy.asSpoken,
            subtitle: modelMissing ? SubtitleCopy.modelSize : spoken == nil ? nil : SubtitleCopy.asSpoken,
            state: choice == .asSpoken ? .on : .off
        ) { [weak self] _ in self?.choose(.asSpoken) }
        let off = UIAction(title: SubtitleCopy.off, state: choice == .off ? .on : .off) { [weak self] _ in self?.choose(.off) }
        let more = UIMenu(title: SubtitleCopy.moreLanguages, options: .singleSelection, children: [UIDeferredMenuElement.uncached { [weak self] show in
            Task { @MainActor in show(await self?.farLanguageActions(spoken: spoken, near: near) ?? []) }
        }])
        return [off] + (understood ? [asSpoken] + translations : translations + [asSpoken]) + [more]
    }

    /// The viewer's own languages besides the one spoken, three at most, and the one in use if it is another.
    private func nearLanguages(spoken: Locale?) -> [Locale.Language] {
        var seen = Set([spoken?.language.languageCode?.identifier].compactMap { $0 })
        var near = Self.viewerLanguages.map(Locale.Language.init(identifier:))
            .filter { seen.insert($0.languageCode?.identifier ?? $0.minimalIdentifier).inserted }
            .prefix(3)
        if case .translated(let current) = choice, !near.contains(where: { $0.isEquivalent(to: Locale.Language(identifier: current)) }) {
            near.append(Locale.Language(identifier: current))
        }
        return Array(near)
    }

    private func translationAction(to language: Locale.Language, from spoken: Locale?, modelMissing: Bool) async -> UIAction {
        let readiness: ListeningLanguages.Readiness = if let spoken { await languages.translationReadiness(from: spoken, to: language) } else { .ready }
        let subtitle: String? = switch (readiness, modelMissing) {
        case (.unsupported, _): spoken.map { SubtitleCopy.untranslatable(from: $0, to: language) }
        case (_, true): SubtitleCopy.modelSize
        case (.needsDownload, _): SubtitleCopy.needsDownload
        case (.ready, _): nil
        }
        return UIAction(
            title: SubtitleCopy.targetName(of: language), subtitle: subtitle,
            attributes: readiness == .unsupported ? .disabled : [], state: isChosen(language) ? .on : .off
        ) { [weak self] _ in self?.choose(.translated(language.minimalIdentifier)) }
    }

    private func isChosen(_ language: Locale.Language) -> Bool {
        guard case .translated(let current) = choice else { return false }
        return Locale.Language(identifier: current).isEquivalent(to: language)
    }

    private func farLanguageActions(spoken: Locale?, near: [Locale.Language]) async -> [UIMenuElement] {
        await languages.translationTargets()
            .filter { language in language.languageCode != spoken?.language.languageCode && !near.contains { $0.isEquivalent(to: language) } }
            .map { language in (SubtitleCopy.targetName(of: language), language) }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            .map { name, language in
                UIAction(title: name, state: isChosen(language) ? .on : .off) { [weak self] _ in self?.choose(.translated(language.minimalIdentifier)) }
            }
    }

    /// Every language Embr can write down, to correct what Twitch says about this channel.
    var spokenLanguageMenu: UIMenu {
        UIMenu(title: SubtitleCopy.streamerSpeaks, children: [UIDeferredMenuElement.uncached { [weak self] show in
            Task { @MainActor in show(await self?.spokenLanguageActions() ?? []) }
        }])
    }

    private func spokenLanguageActions() async -> [UIMenuElement] {
        let current = listening.viewersLanguage.map(SpokenLanguage.code(of:))
        let automatic = UIAction(
            title: SubtitleCopy.automatic, subtitle: SubtitleCopy.twitchSays(listening.twitchsLanguage), state: current == nil ? .on : .off
        ) { [weak self] _ in self?.correctLanguage(nil) }
        let spoken = await languages.spokenLanguages()
            .map { (SubtitleCopy.name(of: $0.identifier), $0) }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            .map { name, locale in
                let code = SpokenLanguage.code(of: locale.identifier)
                return UIAction(title: name, state: current == code ? .on : .off) { [weak self] _ in self?.correctLanguage(code) }
            }
        return [UIMenu(options: [.displayInline, .singleSelection], children: [automatic]), UIMenu(options: [.displayInline, .singleSelection], children: spoken)]
    }
}
