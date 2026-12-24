import UIKit

/// The top of a detail page: a wide picture fading into the page, and over its foot the poster or face, the name, a
/// line under it and a row of chips.
@MainActor
final class DetailHeroView: UIView {
    enum Poster {
        case cover
        case avatar
    }

    let backdrop = UIImageView()
    let poster = UIImageView()
    let titleLabel = DetailStyle.label(.largeTitle, size: 28, weight: .heavy, lines: 3)
    let subtitleLabel = DetailStyle.label(.subheadline, size: 15, weight: .medium, color: Theme.secondaryText, lines: 2)
    let badges = UIStackView()
    let chips = ChipStrip()
    private let fade = CAGradientLayer()
    private let tint = UIView()
    private let kind: Poster
    private let aspect: CGFloat
    private static let backdropHeights: ClosedRange<CGFloat> = 200...420
    private lazy var backdropShape = backdrop.heightAnchor.constraint(equalTo: widthAnchor, multiplier: 1 / aspect)
    private lazy var backdropLeast = backdrop.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.backdropHeights.lowerBound)
    private lazy var backdropMost = backdrop.heightAnchor.constraint(lessThanOrEqualToConstant: Self.backdropHeights.upperBound)
    private let guide = UILayoutGuide()
    private lazy var guideCenter = guide.centerXAnchor.constraint(equalTo: centerXAnchor)
    private lazy var guideWidth = guide.widthAnchor.constraint(equalTo: widthAnchor, constant: -2 * DetailStyle.gutter)
    private var fitted: (covered: UIEdgeInsets, isShort: Bool)?

    init(poster kind: Poster, aspect: CGFloat) {
        self.kind = kind
        self.aspect = aspect
        super.init(frame: .zero)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        backdrop.backgroundColor = Theme.surface
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.accessibilityIgnoresInvertColors = true
        addSubview(backdrop)

        tint.translatesAutoresizingMaskIntoConstraints = false
        tint.isUserInteractionEnabled = false
        addSubview(tint)
        tint.layer.addSublayer(fade)

        poster.contentMode = .scaleAspectFill
        poster.clipsToBounds = true
        poster.backgroundColor = Theme.surfaceElevated
        poster.layer.cornerCurve = .continuous
        poster.layer.borderWidth = kind == .avatar ? 3 : 1
        poster.layer.borderColor = (kind == .avatar ? Theme.background : UIColor.white.withAlphaComponent(0.15)).cgColor
        poster.layer.cornerRadius = kind == .avatar ? 46 : 10
        poster.translatesAutoresizingMaskIntoConstraints = false
        poster.accessibilityIgnoresInvertColors = true

        badges.axis = .horizontal
        badges.spacing = 6
        badges.alignment = .center

        let text = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, badges])
        text.axis = .vertical
        text.spacing = 4
        text.alignment = .leading
        text.setCustomSpacing(8, after: subtitleLabel)

        let row = UIStackView(arrangedSubviews: [poster, text])
        row.axis = .horizontal
        row.spacing = 14
        row.alignment = .bottom
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        chips.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chips)

        let posterSize: CGSize = kind == .avatar ? CGSize(width: 92, height: 92) : CGSize(width: 104, height: 139)
        backdropShape.priority = .defaultHigh
        addLayoutGuide(guide)
        guideWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropShape,
            backdropLeast,
            backdropMost,
            tint.topAnchor.constraint(equalTo: backdrop.topAnchor),
            tint.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            tint.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: 1),
            guideCenter,
            guide.widthAnchor.constraint(lessThanOrEqualToConstant: DetailStyle.maxContentWidth),
            guideWidth,
            row.topAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: kind == .avatar ? -54 : -84),
            row.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor),
            poster.widthAnchor.constraint(equalToConstant: posterSize.width),
            poster.heightAnchor.constraint(equalToConstant: posterSize.height),
            chips.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 14),
            chips.leadingAnchor.constraint(equalTo: leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: trailingAnchor),
            chips.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        chips.contentInset = .zero
        chips.leadingGuide = guide
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DetailHeroView, _) in
            view.updateFade()
            if view.kind == .avatar { view.poster.layer.borderColor = Theme.background.resolvedColor(with: view.traitCollection).cgColor }
        }
        updateFade()
    }

    /// Fits the header to what covers its page: the bar at the top and, at the sides, the camera, the screen's corners or a
    /// bar standing there. The picture runs under all of it. Half of what covers the top is added to its height, which the
    /// constraints take from the width, so that the row it stands in is measured right before the picture is laid out; on a
    /// short page, a phone's on its side, it keeps to its least height, because at its full one it filled the screen and the
    /// name stood under the edge. The poster and the words keep to the column of the sections below.
    ///
    /// - Returns: Whether anything changed.
    func fit(under covered: UIEdgeInsets, isShort: Bool) -> Bool {
        if let fitted, fitted == (covered, isShort) { return false }
        fitted = (covered, isShort)
        let heights = Self.backdropHeights, top = covered.top / 2
        backdropShape.constant = top
        backdropLeast.constant = heights.lowerBound + top
        backdropMost.constant = (isShort ? heights.lowerBound : heights.upperBound) + top
        guideCenter.constant = (covered.left - covered.right) / 2
        guideWidth.constant = -(covered.left + covered.right + 2 * DetailStyle.gutter)
        chips.setNeedsLayout()
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = tint.bounds
        CATransaction.commit()
    }

    private func updateFade() {
        let base = Theme.background.resolvedColor(with: traitCollection)
        fade.colors = [
            UIColor.black.withAlphaComponent(0.35).cgColor,
            base.withAlphaComponent(0).cgColor,
            base.withAlphaComponent(0.55).cgColor,
            base.cgColor,
        ]
        fade.locations = [0, 0.3, 0.72, 1]
    }

    func setBadges(_ views: [UIView]) {
        badges.arrangedSubviews.forEach { $0.removeFromSuperview() }
        views.forEach(badges.addArrangedSubview)
        badges.isHidden = views.isEmpty
    }
}

/// A capsule with a word or two and an optional symbol, in the accent or plain.
@MainActor
final class DetailBadge: UIView {
    init(text: String, symbol: String? = nil, color: UIColor = Theme.accent, filled: Bool = false) {
        super.init(frame: .zero)
        let label = DetailStyle.label(.caption1, size: 12, weight: .bold, color: filled ? .white : color)
        label.text = text
        let stack = UIStackView(arrangedSubviews: [])
        if let symbol {
            let image = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)))
            image.tintColor = filled ? .white : color
            stack.addArrangedSubview(image)
        }
        stack.addArrangedSubview(label)
        stack.spacing = 4
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        backgroundColor = filled ? color : color.withAlphaComponent(0.16)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
        ])
        isAccessibilityElement = true
        accessibilityLabel = text
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A row of chips that scrolls sideways when it is wider than the page, starting in line with the page's text.
@MainActor
final class ChipStrip: UIScrollView {
    private let row = UIStackView()
    weak var leadingGuide: UILayoutGuide? {
        didSet { alignToGuide() }
    }
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        alwaysBounceHorizontal = false
        row.axis = .horizontal
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let leading = row.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor, constant: DetailStyle.gutter)
        leadingConstraint = leading
        let trailing = row.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor, constant: -DetailStyle.gutter)
        trailingConstraint = trailing
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            leading,
            trailing,
            row.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        alignToGuide()
        super.layoutSubviews()
    }

    private func alignToGuide() {
        guard let guide = leadingGuide, let leadingConstraint, let trailingConstraint else { return }
        let inset = max(guide.layoutFrame.minX - frame.minX, DetailStyle.gutter)
        if abs(leadingConstraint.constant - inset) > 0.5 { leadingConstraint.constant = inset }
        let end = max(frame.maxX - guide.layoutFrame.maxX, DetailStyle.gutter)
        if abs(trailingConstraint.constant + end) > 0.5 { trailingConstraint.constant = -end }
    }

    /// Shows a chip for each title; `action` gets a tapped chip's place, since two chips may read the same.
    func setChips(_ titles: [String], action: ((Int) -> Void)? = nil) {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, title) in titles.enumerated() {
            var config = UIButton.Configuration.gray()
            config.title = title
            config.cornerStyle = .capsule
            config.buttonSize = .small
            config.baseForegroundColor = Theme.primaryText
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = DetailStyle.font(.footnote, size: 13, weight: .semibold)
                return attributes
            }
            let button = UIButton(configuration: config)
            button.isUserInteractionEnabled = action != nil
            if let action { button.addAction(UIAction { _ in action(index) }, for: .touchUpInside) }
            row.addArrangedSubview(button)
        }
        isHidden = titles.isEmpty
    }
}
