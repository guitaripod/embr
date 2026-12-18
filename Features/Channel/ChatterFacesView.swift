import UIKit
import EmbrCore

/// One recent chatter as the stream line draws them: their first letter on their name color.
nonisolated struct ChatterFace: Sendable, Equatable {
    let id: String
    let initial: String
    let color: ChatColor?
    let supporterColor: SupporterAccent?

    init(chatter: Chatter, supporterColor: SupporterAccent?) {
        id = chatter.id
        initial = chatter.user.displayName.first.map { String($0).uppercased() } ?? "?"
        color = chatter.user.color
        self.supporterColor = supporterColor
    }

    /// The newest people to speak, leaving bots out, newest first.
    static func recent(in roster: ChatRoster, limit: Int = 3, supporter: (String) -> SupporterAccent?) -> [ChatterFace] {
        roster.sections()
            .flatMap(\.chatters)
            .filter { $0.role != .bot }
            .sorted { $0.lastSeen > $1.lastSeen }
            .prefix(limit)
            .map { ChatterFace(chatter: $0, supporterColor: supporter($0.user.id)) }
    }
}

/// The last few chatters as small overlapping letters, newest in front, so the viewer count reads as people to meet.
@MainActor
final class ChatterFacesView: UIView {
    private static let diameter: CGFloat = 18
    private static let overlap: CGFloat = 6
    private var faces: [ChatterFace] = []
    private var bubbles: [String: UILabel] = [:]
    private lazy var width = widthAnchor.constraint(equalToConstant: 0)

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.diameter),
            width
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        isHidden = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.restyle() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var count: Int { faces.count }

    func show(_ newFaces: [ChatterFace]) {
        guard newFaces != faces else { return }
        let arriving = Set(newFaces.map(\.id)).subtracting(faces.map(\.id))
        faces = newFaces
        for (id, bubble) in bubbles where !newFaces.contains(where: { $0.id == id }) {
            bubble.removeFromSuperview()
            bubbles[id] = nil
        }
        for (index, face) in newFaces.enumerated().reversed() {
            let bubble = bubbles[face.id] ?? makeBubble()
            bubbles[face.id] = bubble
            style(bubble, as: face)
            bringSubviewToFront(bubble)
            bubble.frame = frame(at: index)
        }
        width.constant = newFaces.isEmpty ? 0 : frame(at: newFaces.count - 1).maxX
        isHidden = newFaces.isEmpty
        if !Motion.reduced {
            arriving.compactMap { bubbles[$0] }.forEach(popIn)
        }
    }

    private func restyle() {
        for face in faces {
            if let bubble = bubbles[face.id] { style(bubble, as: face) }
        }
    }

    private func frame(at index: Int) -> CGRect {
        CGRect(x: CGFloat(index) * (Self.diameter - Self.overlap), y: 0, width: Self.diameter, height: Self.diameter)
    }

    private func makeBubble() -> UILabel {
        let bubble = UILabel()
        bubble.textAlignment = .center
        bubble.font = .systemFont(ofSize: 9, weight: .heavy)
        bubble.layer.cornerRadius = Self.diameter / 2
        bubble.layer.borderWidth = 1.5
        bubble.layer.masksToBounds = true
        addSubview(bubble)
        return bubble
    }

    private func style(_ bubble: UILabel, as face: ChatterFace) {
        let name = face.supporterColor.map { Theme.readableNameColor($0.color) } ?? Theme.readableUsernameColor(face.color)
        bubble.text = face.initial
        bubble.backgroundColor = name.resolvedColor(with: traitCollection)
        bubble.textColor = Theme.background.resolvedColor(with: traitCollection)
        bubble.layer.borderColor = Theme.surface.resolvedColor(with: traitCollection).cgColor
    }

    /// A newcomer grows into place, which is the only movement the line makes.
    private func popIn(_ bubble: UILabel) {
        bubble.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
        bubble.alpha = 0
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
            bubble.transform = .identity
            bubble.alpha = 1
        }
    }
}

/// The viewer count as a quiet capsule that opens In Chat: the newest chatters' letters, the count and a small chevron.
@MainActor
final class ChattersButton: UIControl {
    let faces = ChatterFacesView()
    private let content: UIStackView
    private var leading: NSLayoutConstraint?

    init(stat: UIView) {
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold)))
        chevron.tintColor = Theme.secondaryText
        chevron.contentMode = .scaleAspectFit
        content = UIStackView(arrangedSubviews: [faces, stat, chevron])
        super.init(frame: .zero)
        content.axis = .horizontal
        content.spacing = 5
        content.setCustomSpacing(4, after: stat)
        content.alignment = .center
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        backgroundColor = Theme.surface
        layer.cornerCurve = .continuous
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        let leading = content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        self.leading = leading
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            leading,
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 24)
        ])
        updateLeadingInset()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    func show(_ newFaces: [ChatterFace]) {
        faces.show(newFaces)
        updateLeadingInset()
    }

    /// Letters sit close to the rounded end; the eye alone needs a little more room from it.
    private func updateLeadingInset() {
        leading?.constant = faces.isHidden ? 8 : 3
    }
}
