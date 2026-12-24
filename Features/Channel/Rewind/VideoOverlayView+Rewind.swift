import EmbrCore
import UIKit

extension VideoOverlayView {
    /// How far from the play button the skips stand, clear of each other's touch on the narrowest player.
    private static let skipDistance: CGFloat = 84
    /// What is between the scrub card and the bar a finger is on.
    private static let cardGap: CGFloat = 4

    /// Whether a live stream's picture is back in it.
    var isBehind: Bool { rewind.display?.behind != nil }

    func installRewindControls() {
        for button in [rewind.back, rewind.forward] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.isPointerInteractionEnabled = true
            button.alpha = 0
            addSubview(button)
        }
        rewind.back.accessibilityLabel = String(localized: "Skip Back 10 Seconds")
        rewind.back.accessibilityIdentifier = "player.back"
        rewind.back.addTarget(self, action: #selector(didTapSkipBack), for: .touchUpInside)
        rewind.back.menu = UIMenu(title: String(localized: "Go Back"), children: [UIDeferredMenuElement.uncached { [weak self] show in
            show(self.flatMap { $0.delegate?.videoOverlayRewindChoices($0) } ?? [])
        }])
        rewind.back.onMenuPresented = { [weak self] presented in self?.holdControls(presented) }
        rewind.forward.accessibilityLabel = String(localized: "Skip Forward 10 Seconds")
        rewind.forward.accessibilityIdentifier = "player.forward"
        rewind.forward.addTarget(self, action: #selector(didTapSkipForward), for: .touchUpInside)

        rewind.live.accessibilityIdentifier = "player.live"
        rewind.live.isPointerInteractionEnabled = true
        rewind.live.isHidden = true
        rewind.live.setContentHuggingPriority(.required, for: .horizontal)
        rewind.live.setContentCompressionResistancePriority(.required, for: .horizontal)
        rewind.live.addTarget(self, action: #selector(didTapLive), for: .touchUpInside)
        scrubRow.addArrangedSubview(rewind.live)

        for part in [rewind.card, rewind.missed] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        rewind.missed.accessibilityIdentifier = "player.missed"
        rewind.missed.addTarget(self, action: #selector(didTapMissed), for: .touchUpInside)

        let cardMiddle = rewind.card.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -8)
        let cardFoot = rewind.card.bottomAnchor.constraint(lessThanOrEqualTo: scrubRow.topAnchor, constant: -Self.cardGap)
        let cardHead = rewind.card.topAnchor.constraint(greaterThanOrEqualTo: topAnchor)
        rewind.cardHead = cardHead
        for (place, priority) in [(cardMiddle, .defaultLow), (cardFoot, .defaultHigh - 2), (cardHead, .defaultHigh - 1)] as [(NSLayoutConstraint, UILayoutPriority)] {
            place.priority = priority
        }

        NSLayoutConstraint.activate([
            cardMiddle, cardFoot, cardHead,
            rewind.back.centerXAnchor.constraint(equalTo: room.axis.centerXAnchor, constant: -Self.skipDistance),
            rewind.forward.centerXAnchor.constraint(equalTo: room.axis.centerXAnchor, constant: Self.skipDistance),
            rewind.back.centerYAnchor.constraint(equalTo: middle.centerYAnchor),
            rewind.forward.centerYAnchor.constraint(equalTo: middle.centerYAnchor),
            rewind.card.centerXAnchor.constraint(equalTo: room.axis.centerXAnchor),
            rewind.card.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            rewind.card.leadingAnchor.constraint(greaterThanOrEqualTo: room.leadingAnchor, constant: 20),
            rewind.card.trailingAnchor.constraint(lessThanOrEqualTo: room.trailingAnchor, constant: -20),
            rewind.missed.centerXAnchor.constraint(equalTo: room.axis.centerXAnchor),
            rewind.missed.leadingAnchor.constraint(greaterThanOrEqualTo: room.leadingAnchor, constant: 16),
            rewind.missed.trailingAnchor.constraint(lessThanOrEqualTo: room.trailingAnchor, constant: -16),
        ])
    }

    /// Shows how far back a live stream goes and where in it the picture is, or takes the bar away where the stream cannot
    /// be gone back in.
    func setRewind(_ display: RewindDisplay?) {
        guard isLive, display != rewind.display else { return }
        let was = rewind.display
        rewind.display = display
        guard let display else { return hideRewind() }
        if was == nil { showRewindRow() }
        if (was?.behind == nil) != (display.behind == nil) { applyBehind() }
        if !isScrubbing {
            scrubber.isEnabled = display.furthest >= RewindControls.least
            scrubber.value = Float(RewindScale.fraction(behind: display.behind ?? 0, furthest: display.furthest))
        }
        if !isScrubbing { currentTimeLabel.text = display.behind.map(Self.timeBehind) }
        scrubber.accessibilityValue = rewind.spokenPosition
        applySkips()
    }

    private func showRewindRow() {
        durationLabel.isHidden = true
        currentTimeLabel.isHidden = true
        rewind.live.isHidden = false
        scrubber.accessibilityLabel = String(localized: "Position in the Stream")
        scrubber.onStep = { [weak self] forward in
            guard let self else { return }
            self.delegate?.videoOverlay(self, didSkipForward: forward)
        }
        scrubRow.isHidden = false
        scrubRow.alpha = 0
        UIView.animate(withDuration: 0.25) { self.scrubRow.alpha = self.controlsVisible ? 1 : 0 }
        applyBehind()
    }

    private func hideRewind() {
        scrubRow.isHidden = true
        speedButton.isHidden = true
        applyLiveBadge()
        applyLatencyBadges()
        applySkips()
        setNeedsLayout()
    }

    /// Everything that looks different once the picture is back in the stream: the time behind live, the way back to live,
    /// the speed to catch up with, and a badge that no longer says live.
    private func applyBehind() {
        let behind = isBehind
        rewind.live.configuration?.imageColorTransformer = UIConfigurationColorTransformer { _ in behind ? UIColor.white.withAlphaComponent(0.55) : Theme.liveDot }
        rewind.live.configuration?.background.backgroundColor = behind ? UIColor.white.withAlphaComponent(0.2) : .clear
        rewind.live.isUserInteractionEnabled = behind
        rewind.live.accessibilityLabel = behind ? String(localized: "Go to live") : String(localized: "Live")
        rewind.live.accessibilityTraits = behind ? .button : .staticText
        applyLiveBadge()
        applyLatencyBadges()
        let arriving = [currentTimeLabel, speedButton].filter { $0.isHidden && behind }
        currentTimeLabel.isHidden = !behind
        speedButton.isHidden = !behind
        setNeedsLayout()
        arriving.forEach { $0.alpha = 0 }
        UIView.animate(withDuration: 0.25) { arriving.forEach { $0.alpha = 1 } }
    }

    /// The skips stand beside the play button while the controls are up, also while the picture is on its way, so taps on
    /// them add up.
    func applySkips() {
        let stands = controlsVisible && !isShowingNotice && hasReportedPlayback && !isScrubbing
        let canGoBack = isLive ? (rewind.display?.furthest ?? 0) >= RewindControls.least : isSeekable
        let canGoForward = isLive ? isBehind : isSeekable
        for (button, shown) in [(rewind.back, stands && canGoBack), (rewind.forward, stands && canGoForward)] {
            button.alpha = shown ? 1 : 0
            button.isUserInteractionEnabled = shown
        }
        rewind.back.isContextMenuInteractionEnabled = isLive
    }

    /// Offers the part of the stream that went by during a pause, for a while.
    func offerMissed(_ seconds: TimeInterval?, for stay: TimeInterval = 0) {
        rewind.missedWork?.cancel()
        rewind.missedWork = nil
        defer { applyLatencyBadges() }
        guard let seconds else { return rewind.missed.show(nil) }
        rewind.missed.show(.init(text: String(localized: "You missed \(Self.formatTime(seconds)). Watch it"), symbol: "gobackward", isAction: true))
        let work = DispatchWorkItem { [weak self] in self?.offerMissed(nil) }
        rewind.missedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + stay, execute: work)
    }

    /// Keeps the scrub card under the page's own buttons and above the bar, with as many rows of words as fit between them.
    func fitScrubCard(under head: CGFloat) {
        if rewind.cardHead?.constant != head { rewind.cardHead?.constant = head }
        rewind.card.fit(in: scrubRow.frame.minY - Self.cardGap - head)
    }

    func liveScrubBegan() {
        rewind.furthestWhileScrubbing = rewind.display?.furthest ?? 0
        rewind.isAtLiveEnd = !isBehind
        liveScrubChanged()
    }

    /// A slider tells of its place once more just after it was let go, when the card is already on its way out.
    func liveScrubChanged() {
        guard isScrubbing else { return }
        let behind = scrubbedBehind
        let isAtLiveEnd = behind == 0
        if isAtLiveEnd != rewind.isAtLiveEnd {
            rewind.isAtLiveEnd = isAtLiveEnd
            Haptics.selection()
        }
        currentTimeLabel.text = Self.timeBehind(behind)
        rewind.card.show(
            time: isAtLiveEnd ? String(localized: "LIVE") : Self.timeBehind(behind),
            line: delegate?.videoOverlay(self, lineBehind: behind)
        )
    }

    static func timeBehind(_ seconds: Double) -> String { "−" + formatTime(seconds) }

    func liveScrubEnded() {
        rewind.card.hide()
        delegate?.videoOverlay(self, didScrubBehind: scrubbedBehind)
    }

    /// How far behind live the thumb stands, 0 at the bar's live end.
    private var scrubbedBehind: Double {
        let behind = RewindScale.behind(at: Double(scrubber.value), furthest: rewind.furthestWhileScrubbing)
        return behind < RewindControls.liveEnd ? 0 : behind
    }

    @objc private func didTapSkipBack() {
        scheduleAutoHide()
        if !Motion.reduced { rewind.back.imageView?.addSymbolEffect(.bounce) }
        delegate?.videoOverlay(self, didSkipForward: false)
    }

    @objc private func didTapSkipForward() {
        scheduleAutoHide()
        if !Motion.reduced { rewind.forward.imageView?.addSymbolEffect(.bounce) }
        delegate?.videoOverlay(self, didSkipForward: true)
    }

    @objc private func didTapLive() {
        scheduleAutoHide()
        delegate?.videoOverlayDidTapLive(self)
    }

    @objc private func didTapMissed() {
        offerMissed(nil)
        delegate?.videoOverlayDidTapMissed(self)
    }
}
