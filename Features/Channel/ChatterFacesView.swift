import Combine
import UIKit
import EmbrCore

/// One of the chat's top talkers as the stream line draws them: their profile picture, and until it arrives their first
/// letter on their name color.
nonisolated struct ChatterFace: Sendable, Equatable {
    let id: String
    let userID: String
    let initial: String
    let color: ChatColor?
    let supporterColor: SupporterAccent?

    init(chatter: Chatter, supporterColor: SupporterAccent?) {
        id = chatter.id
        userID = chatter.user.id
        initial = chatter.user.displayName.first.map { String($0).uppercased() } ?? "?"
        color = chatter.user.color
        self.supporterColor = supporterColor
    }

    /// The people who have said the most since the chat opened, leaving bots out, most first.
    static func top(in roster: ChatRoster, limit: Int = 3, supporter: (String) -> SupporterAccent?) -> [ChatterFace] {
        roster.topTalkers(limit).map { ChatterFace(chatter: $0, supporterColor: supporter($0.user.id)) }
    }

    /// The new faces in the places the old ones held: someone who stays keeps their seat and a newcomer takes the seat
    /// someone left, so a change in rank alone moves nothing.
    static func seated(_ incoming: [ChatterFace], keeping previous: [ChatterFace]) -> [ChatterFace] {
        let incomingIDs = Set(incoming.map(\.id))
        let previousIDs = Set(previous.map(\.id))
        var newcomers = incoming.filter { !previousIDs.contains($0.id) }.makeIterator()
        let byID = Dictionary(incoming.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seats: [ChatterFace] = previous.compactMap { face in
            incomingIDs.contains(face.id) ? byID[face.id] : newcomers.next()
        }
        while let newcomer = newcomers.next() { seats.append(newcomer) }
        return seats
    }
}

/// The chat's top talkers as small overlapping pictures, first in front, so the viewer count reads as people to meet.
/// Each face is one image view with its own rounded layer and no sublayers, so the line costs no offscreen pass; the
/// pictures come from `ChatterAvatars`, which the list of who is in chat shares.
@MainActor
final class ChatterFacesView: UIView {
    private static let diameter: CGFloat = 18
    private static let overlap: CGFloat = 6
    private static let letters = NSCache<NSString, UIImage>()
    private let avatars: ChatterAvatars
    private var faces: [ChatterFace] = []
    private var bubbles: [String: UIImageView] = [:]
    private var pictureFeed: AnyCancellable?
    private lazy var width = widthAnchor.constraint(equalToConstant: 0)

    init(avatars: ChatterAvatars = .shared) {
        self.avatars = avatars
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
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (self: Self, _) in self.restyle() }
        pictureFeed = avatars.loaded.sink { [weak self] ids in self?.picturesArrived(ids) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var count: Int { faces.count }

    func show(_ incoming: [ChatterFace]) {
        let newFaces = ChatterFace.seated(incoming, keeping: faces)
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
            avatars.want(face.userID, scale: traitCollection.displayScale)
        }
        width.constant = newFaces.isEmpty ? 0 : frame(at: newFaces.count - 1).maxX
        isHidden = newFaces.isEmpty
        if !Motion.reduced {
            arriving.compactMap { bubbles[$0] }.forEach(popIn)
        }
    }

    private func picturesArrived(_ ids: Set<String>) {
        for face in faces where ids.contains(face.userID) {
            if let bubble = bubbles[face.id] { style(bubble, as: face) }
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

    private func makeBubble() -> UIImageView {
        let bubble = UIImageView()
        bubble.contentMode = .scaleAspectFill
        bubble.layer.cornerRadius = Self.diameter / 2
        bubble.layer.borderWidth = 1.5
        bubble.layer.masksToBounds = true
        addSubview(bubble)
        return bubble
    }

    private func style(_ bubble: UIImageView, as face: ChatterFace) {
        bubble.image = avatars.picture(for: face.userID) ?? letter(for: face)
        bubble.layer.borderColor = Theme.surface.resolvedColor(with: traitCollection).cgColor
    }

    /// The stand-in before a picture arrives: the first letter on the name color, drawn once per letter, color and
    /// scale.
    private func letter(for face: ChatterFace) -> UIImage {
        let name = face.supporterColor.map { Theme.readableNameColor($0.color) } ?? Theme.readableUsernameColor(face.color)
        let fill = name.resolvedColor(with: traitCollection)
        let ink = Theme.background.resolvedColor(with: traitCollection)
        let scale = traitCollection.displayScale
        let key = "\(face.initial)|\(fill.description)|\(ink.description)|\(scale)" as NSString
        if let cached = Self.letters.object(forKey: key) { return cached }
        let side = Self.diameter
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            fill.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let text = face.initial as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9, weight: .heavy),
                .foregroundColor: ink
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), withAttributes: attributes)
        }
        Self.letters.setObject(image, forKey: key)
        return image
    }

    /// A newcomer grows into place, which is the only movement the line makes.
    private func popIn(_ bubble: UIImageView) {
        bubble.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
        bubble.alpha = 0
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
            bubble.transform = .identity
            bubble.alpha = 1
        }
    }
}

/// The viewer count as a quiet capsule that opens In Chat: the top talkers' faces, the count and a small chevron.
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

    /// Faces sit close to the rounded end; the eye alone needs a little more room from it.
    private func updateLeadingInset() {
        leading?.constant = faces.isHidden ? 8 : 3
    }
}
