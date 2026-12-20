import UIKit

/// The one grid chat lines up on: message rows, the composer and every bar over the chat share its side margin, so a
/// message's first character, the composer's text and the pills all start on the same vertical line.
enum ChatMetrics {
    #if os(tvOS)
    static let edge: CGFloat = 8
    #else
    static let edge: CGFloat = 12
    #endif

    static let rowVertical: CGFloat = 4

    /// How far a highlighted or notice row's tinted card sits in from the sides; the text keeps to `edge`.
    static let cardInset: CGFloat = 4
    static let cardRadius: CGFloat = 8
    static let cardBar: CGFloat = 3
    /// The corner of the bubble a chat style draws behind each message.
    static let bubbleRadius: CGFloat = 14

    /// The composer field's single-line height, which the send button matches so their centers line up.
    static let field: CGFloat = 40
    static let fieldMaxHeight: CGFloat = 136
    static let fieldTextInsets = UIEdgeInsets(top: 10, left: 14, bottom: 10, right: 44)
    static let sendDiameter: CGFloat = 34
    static let rowSpacing: CGFloat = 8
    static let composerVertical: CGFloat = 8
    /// The open composer's capsule while it rests at the chat's foot: its side inset and its one-line height.
    static let footComposerInset: CGFloat = 8
    static let footComposerHeight: CGFloat = 48
    /// The room under the newest line while the composer rests at the chat's foot, which runs to the screen's edge.
    static let footRoom: CGFloat = 18
    /// How far the chat is pulled up past its newest line, at rest at the foot, before letting go opens the composer.
    static let pullToWrite: CGFloat = 44
    /// How tall the chat beam's flames, curtains or arcs stand at rest, before a busy chat lifts them.
    static let beamHeight: CGFloat = 22
    /// The strip the beam draws in, tall enough for a lifted beam and the sparks it sends up.
    static let beamStage: CGFloat = 84
    /// While the viewer writes in the full-screen band: the chat it keeps above the composer, and the least picture.
    static let bandLineWhileWriting: CGFloat = 30
    static let bandPictureWhileWriting: CGFloat = 100

    /// Twitch drops chat messages longer than this.
    static let messageLimit = 500
    /// The remaining-characters count shows once a draft gets this close to the limit.
    static let counterThreshold = 60
}
