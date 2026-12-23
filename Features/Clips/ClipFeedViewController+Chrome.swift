import UIKit
import EmbrCore

/// Building the clip feed's chrome and placing it for the window's shape: the top bar for a sheet and a portrait
/// room, and the bottom hand deck for every sideways or tablet window.
extension ClipFeedViewController {
    private static var chromeSymbol: UIImage.SymbolConfiguration {
        UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
    }

    func buildChrome() {
        configureChromeButton(closeButton, symbol: "xmark", label: String(localized: "Close", comment: "Clip feed close button"), tint: .white)
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        configureChromeButton(muteButton, symbol: muteSymbol, label: muteLabel, tint: muteTint)
        muteButton.addTarget(self, action: #selector(toggleMute), for: .touchUpInside)
        configureChromeButton(moreButton, symbol: "ellipsis", label: String(localized: "More Options", comment: "Clip feed menu button"), tint: .white)
        moreButton.showsMenuAsPrimaryAction = true
        configureChromeButton(shareButton, symbol: "square.and.arrow.up", label: String(localized: "Share", comment: "Clip feed button"), tint: .white)
        shareButton.addAction(UIAction { [weak self] _ in self?.shareCurrentClipFromChrome() }, for: .touchUpInside)
        configureChromeButton(saveButton, symbol: LibraryActions.unsavedSymbol, label: LibraryActions.saveTitle(saved: false), tint: .white)
        saveButton.addAction(UIAction { [weak self] _ in self?.toggleSaveFromChrome() }, for: .touchUpInside)
        configureChromeButton(playerSettingsButton, symbol: "slider.horizontal.3", label: String(localized: "Player Settings", comment: "Clip feed player settings button"), tint: .white)
        playerSettingsButton.addAction(UIAction { [weak self] _ in self?.presentPlayerSettings() }, for: .touchUpInside)
        configureSpeedButton()
        updateMoreMenu()
        if let room {
            closeButton.isHidden = true
            configureChromeButton(exitButton, symbol: "chevron.left", label: String(localized: "Back"), tint: .white)
            exitButton.addAction(UIAction { _ in room.onExit() }, for: .touchUpInside)
            exitButton.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(exitButton)
            orderControl.selectedSegmentIndex = ClipFeedMode.allCases.firstIndex(of: room.mode) ?? 0
            orderControl.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let index = self.orderControl.selectedSegmentIndex
                guard ClipFeedMode.allCases.indices.contains(index) else { return }
                room.onMode(ClipFeedMode.allCases[index])
            }, for: .valueChanged)
            orderControl.selectedSegmentTintColor = UIColor.white.withAlphaComponent(0.28)
            orderControl.setTitleTextAttributes([
                .font: UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .semibold)),
            ], for: .normal)
            orderControl.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(orderControl)
        }
        freshnessLabel.text = room?.freshness
        freshnessLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .semibold))
        freshnessLabel.adjustsFontForContentSizeCategory = true
        freshnessLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        freshnessLabel.textAlignment = .center
        freshnessLabel.adjustsFontSizeToFitWidth = true
        freshnessLabel.minimumScaleFactor = 0.75
        freshnessLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        freshnessLabel.isHidden = room?.freshness == nil
        freshnessLabel.translatesAutoresizingMaskIntoConstraints = false
        freshnessLabel.layer.shadowColor = UIColor.black.cgColor
        freshnessLabel.layer.shadowOpacity = 0.55
        freshnessLabel.layer.shadowRadius = 5
        view.addSubview(freshnessLabel)
        titleLabel.text = String(localized: "Clips", comment: "Clip feed title")
        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.55
        titleLabel.layer.shadowRadius = 6
        titleLabel.layer.shadowOffset = .zero
        [closeButton, muteButton, moreButton, speedButton, shareButton, saveButton, playerSettingsButton, titleLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        let guide = view.safeAreaLayoutGuide
        view.addLayoutGuide(chromeGuide)
        let chromeWidth = chromeGuide.widthAnchor.constraint(equalTo: guide.widthAnchor)
        chromeWidth.priority = .defaultHigh
        chromeMaxWidth = chromeGuide.widthAnchor.constraint(lessThanOrEqualToConstant: ClipFeedCell.columnWidth)
        titleCenterX = titleLabel.centerXAnchor.constraint(equalTo: chromeGuide.centerXAnchor)
        orderWidth = orderControl.widthAnchor.constraint(equalToConstant: 240)
        orderWidth.priority = UILayoutPriority(750)
        NSLayoutConstraint.activate([
            chromeGuide.topAnchor.constraint(equalTo: guide.topAnchor),
            chromeGuide.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            chromeWidth,
            chromeMaxWidth,
            chromeGuide.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            titleCenterX,
            titleLabel.centerYAnchor.constraint(equalTo: chromeGuide.topAnchor, constant: 30),
            freshnessLabel.centerXAnchor.constraint(equalTo: titleLabel.centerXAnchor),
            freshnessLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            freshnessLabel.widthAnchor.constraint(lessThanOrEqualTo: chromeGuide.widthAnchor, constant: -2 * (Self.chromeButtonSide + Self.chromeMargin)),
            closeButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            closeButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            exitButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            exitButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            muteButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            muteButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            moreButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            moreButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            shareButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            shareButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            saveButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            saveButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            playerSettingsButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            playerSettingsButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            speedButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            speedButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),
            orderWidth,
            orderControl.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            orderControl.heightAnchor.constraint(equalToConstant: 32),
        ])
        applyChromeLayout()
    }

    private var topButtonCenterY: CGFloat { 30 }

    /// A button at the head of the chrome, beside the window's own buttons where it has any. It alone gives way to them:
    /// the rest of the chrome stays where it is.
    private func atHead(_ button: UIView) -> [NSLayoutConstraint] {
        let start = button.leadingAnchor.constraint(equalTo: chromeGuide.leadingAnchor, constant: Self.chromeMargin)
        start.priority = UILayoutPriority(500)
        return [start, headStrip.keepsClear(button)]
    }

    private func chromeLayout() -> ChromeLayout {
        guard room != nil else { return .sheet }
        return metrics.usesHandDeck ? .roomDock : .roomTop
    }

    /// Places the chrome for the window's shape: the portrait feed keeps its bar at the top and its order control at the
    /// foot, while every landscape and iPad window moves its controls into bottom corner clusters under the thumbs.
    func applyChromeLayout() {
        let layout = chromeLayout()
        guard layout != currentChromeLayout || chromeConstraints.isEmpty else {
            updateFoldHeader()
            return
        }
        currentChromeLayout = layout
        NSLayoutConstraint.deactivate(chromeConstraints)
        chromeConstraints.removeAll()
        let guide = view.safeAreaLayoutGuide
        let top = topButtonCenterY
        let margin = Self.chromeMargin
        let gap = Self.chromeGap
        switch layout {
        case .sheet:
            closeButton.isHidden = room != nil
            exitButton.isHidden = true
            muteButton.isHidden = false
            moreButton.isHidden = false
            speedButton.isHidden = true
            shareButton.isHidden = true
            saveButton.isHidden = true
            playerSettingsButton.isHidden = true
            orderControl.isHidden = true
            chromeConstraints = atHead(closeButton) + [
                closeButton.centerYAnchor.constraint(equalTo: chromeGuide.topAnchor, constant: top),
                moreButton.trailingAnchor.constraint(equalTo: chromeGuide.trailingAnchor, constant: -margin),
                moreButton.centerYAnchor.constraint(equalTo: chromeGuide.topAnchor, constant: top),
                muteButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -gap),
                muteButton.centerYAnchor.constraint(equalTo: chromeGuide.topAnchor, constant: top),
                titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: gap),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: muteButton.leadingAnchor, constant: -gap),
            ]
        case .roomTop:
            closeButton.isHidden = true
            exitButton.isHidden = false
            muteButton.isHidden = false
            moreButton.isHidden = false
            speedButton.isHidden = false
            shareButton.isHidden = true
            saveButton.isHidden = true
            playerSettingsButton.isHidden = false
            orderControl.isHidden = false
            chromeConstraints = atHead(exitButton) + [
                exitButton.centerYAnchor.constraint(equalTo: chromeGuide.topAnchor, constant: top),
                moreButton.trailingAnchor.constraint(equalTo: chromeGuide.trailingAnchor, constant: -margin),
                moreButton.centerYAnchor.constraint(equalTo: chromeGuide.topAnchor, constant: top),
                muteButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -gap),
                muteButton.centerYAnchor.constraint(equalTo: chromeGuide.topAnchor, constant: top),
                titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: exitButton.trailingAnchor, constant: gap),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: muteButton.leadingAnchor, constant: -gap),
                freshnessLabel.leadingAnchor.constraint(greaterThanOrEqualTo: exitButton.trailingAnchor, constant: gap),
                freshnessLabel.trailingAnchor.constraint(lessThanOrEqualTo: muteButton.leadingAnchor, constant: -gap),
                orderControl.centerXAnchor.constraint(equalTo: chromeGuide.centerXAnchor),
                orderControl.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -10),
                speedButton.leadingAnchor.constraint(equalTo: chromeGuide.leadingAnchor, constant: margin),
                speedButton.centerYAnchor.constraint(equalTo: orderControl.centerYAnchor),
                playerSettingsButton.trailingAnchor.constraint(equalTo: chromeGuide.trailingAnchor, constant: -margin),
                playerSettingsButton.centerYAnchor.constraint(equalTo: orderControl.centerYAnchor),
                orderControl.leadingAnchor.constraint(greaterThanOrEqualTo: speedButton.trailingAnchor, constant: gap),
                orderControl.trailingAnchor.constraint(lessThanOrEqualTo: playerSettingsButton.leadingAnchor, constant: -gap),
            ]
        case .roomDock:
            closeButton.isHidden = true
            exitButton.isHidden = false
            muteButton.isHidden = false
            moreButton.isHidden = false
            speedButton.isHidden = false
            shareButton.isHidden = false
            saveButton.isHidden = false
            playerSettingsButton.isHidden = true
            orderControl.isHidden = false
            let dock = Self.dockMargin
            chromeConstraints = [
                exitButton.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: dock),
                exitButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -10),
                orderControl.leadingAnchor.constraint(equalTo: exitButton.trailingAnchor, constant: gap),
                orderControl.centerYAnchor.constraint(equalTo: exitButton.centerYAnchor),
                orderControl.trailingAnchor.constraint(lessThanOrEqualTo: speedButton.leadingAnchor, constant: -12),
                moreButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -dock),
                moreButton.centerYAnchor.constraint(equalTo: exitButton.centerYAnchor),
                saveButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -gap),
                saveButton.centerYAnchor.constraint(equalTo: exitButton.centerYAnchor),
                shareButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -gap),
                shareButton.centerYAnchor.constraint(equalTo: exitButton.centerYAnchor),
                muteButton.trailingAnchor.constraint(equalTo: shareButton.leadingAnchor, constant: -gap),
                muteButton.centerYAnchor.constraint(equalTo: exitButton.centerYAnchor),
                speedButton.trailingAnchor.constraint(equalTo: muteButton.leadingAnchor, constant: -gap),
                speedButton.centerYAnchor.constraint(equalTo: exitButton.centerYAnchor),
                titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: chromeGuide.leadingAnchor, constant: margin),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chromeGuide.trailingAnchor, constant: -margin),
            ]
        }
        NSLayoutConstraint.activate(chromeConstraints)
        if room != nil { applyRoomChromeAlpha(animated: false) }
        updateFoldHeader()
        view.setNeedsLayout()
    }

    /// Moves the centred header off a vertical fold onto the leading page when the two would collide.
    func updateFoldHeader() {
        guard let titleCenterX else { return }
        var offset: CGFloat = 0
        if let fold = Fold.region(in: view), case .vertical(let minX, let maxX) = fold {
            let safe = view.safeAreaLayoutGuide.layoutFrame
            let titleWidth = titleLabel.intrinsicContentSize.width
            let freshnessWidth = freshnessLabel.isHidden ? 0 : freshnessLabel.intrinsicContentSize.width
            let half = max(titleWidth, freshnessWidth) / 2 + 8
            if safe.midX - half < maxX && safe.midX + half > minX {
                offset = (safe.minX + minX) / 2 - safe.midX
            }
        }
        if abs(titleCenterX.constant - offset) > 0.5 {
            titleCenterX.constant = offset
        }
        if pagePillCenterX != nil, abs(pagePillCenterX.constant - offset) > 0.5 {
            pagePillCenterX.constant = offset
        }
    }

    var roomChromeViews: [UIView] {
        [titleLabel, freshnessLabel, exitButton, muteButton, moreButton, speedButton, shareButton, saveButton, orderControl, playerSettingsButton]
    }

    func applyRoomChromeAlpha(animated: Bool) {
        let visible = !roomChromeHidden
        let changes = {
            for view in self.roomChromeViews {
                view.alpha = visible ? 1 : 0
                view.isUserInteractionEnabled = visible
                view.accessibilityElementsHidden = !visible
            }
        }
        if animated, !Motion.reduced {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState], animations: changes)
        } else {
            changes()
        }
    }

    private func configureChromeButton(_ button: UIButton, symbol: String, label: String, tint: UIColor) {
        var configuration = chromeConfiguration()
        configuration.image = UIImage(systemName: symbol, withConfiguration: Self.chromeSymbol)
        configuration.baseForegroundColor = tint
        configuration.contentInsets = .zero
        configuration.cornerStyle = .capsule
        button.configuration = configuration
        button.accessibilityLabel = label
        button.isPointerInteractionEnabled = true
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.28
        button.layer.shadowRadius = 8
        button.layer.shadowOffset = CGSize(width: 0, height: 2)
    }

    private func chromeConfiguration() -> UIButton.Configuration {
        if #available(iOS 26.0, *) {
            return .glass()
        }
        var configuration = UIButton.Configuration.plain()
        configuration.background.backgroundColor = UIColor.black.withAlphaComponent(0.38)
        configuration.background.strokeColor = UIColor.white.withAlphaComponent(0.14)
        configuration.background.strokeWidth = 0.5
        return configuration
    }

    private func configureSpeedButton() {
        var configuration = chromeConfiguration()
        configuration.title = ClipSpeedText.title(players.rate)
        configuration.baseForegroundColor = speedTint
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
        configuration.cornerStyle = .capsule
        configuration.titleLineBreakMode = .byClipping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
                for: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), maximumPointSize: 18)
            return attributes
        }
        speedButton.configuration = configuration
        speedButton.showsMenuAsPrimaryAction = true
        speedButton.isPointerInteractionEnabled = true
        speedButton.accessibilityLabel = String(localized: "Playback Speed", comment: "Clip feed speed button")
        speedButton.layer.shadowColor = UIColor.black.cgColor
        speedButton.layer.shadowOpacity = 0.28
        speedButton.layer.shadowRadius = 8
        speedButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        updateSpeedButton()
    }

    private var speedTint: UIColor { players.rate == 1 ? .white : Theme.accent }

    func updateSpeedButton() {
        guard var configuration = speedButton.configuration else { return }
        let title = ClipSpeedText.title(players.rate)
        configuration.title = title
        configuration.baseForegroundColor = speedTint
        speedButton.configuration = configuration
        speedButton.accessibilityValue = title
        speedButton.menu = makeSpeedMenu()
    }

    func updateChromeControls() {
        updateMuteButton()
        updateSpeedButton()
        updateSaveButton()
        updateMoreMenu()
    }

    /// The dock's star: filled in the accent while the clip on screen is in the Library.
    func updateSaveButton() {
        guard var configuration = saveButton.configuration else { return }
        let saved = currentClip.map { library.isSaved(clipID: $0.id) } ?? false
        configuration.image = UIImage(
            systemName: saved ? LibraryActions.savedSymbol : LibraryActions.unsavedSymbol, withConfiguration: Self.chromeSymbol)
        configuration.baseForegroundColor = saved ? Theme.accent : .white
        saveButton.configuration = configuration
        saveButton.accessibilityLabel = LibraryActions.saveTitle(saved: saved)
    }

    private var muteSymbol: String { players.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill" }
    private var muteTint: UIColor { players.isMuted ? Theme.accent : .white }
    private var muteLabel: String {
        players.isMuted
            ? String(localized: "Unmute", comment: "Clip feed sound button")
            : String(localized: "Mute", comment: "Clip feed sound button")
    }

    func updateMuteButton() {
        guard var configuration = muteButton.configuration else { return }
        configuration.image = UIImage(systemName: muteSymbol, withConfiguration: Self.chromeSymbol)
        configuration.baseForegroundColor = muteTint
        muteButton.configuration = configuration
        muteButton.accessibilityLabel = muteLabel
    }
}
