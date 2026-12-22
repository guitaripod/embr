import Foundation

/// Where a page listens. The end of a live stream is listened to as it comes, always ahead of the picture, so going back
/// over what was heard takes nothing. A part nobody listened to is caught up on before the picture gets there: from the
/// tape of the stream's sound when it still holds it, which then goes on to the stream's end, or else from the recording
/// Twitch is writing, a little ahead of the picture.
public nonisolated enum ListeningPlan {
    public enum Place: Sendable, Equatable {
        case stream
        case recording
    }

    /// How close the picture is to a part nobody listened to when something is done about it: starting to listen and
    /// writing down the first words takes a few seconds.
    static let notice: Double = 20
    /// How far behind the first unheard moment the listening may be and still get there in time, since sound that was
    /// said long ago is listened to faster than it was said.
    static let delay: Double = 20
    private static let slack: Double = 1.5

    /// Where to begin anew, at `known`; nil while what is listened to now will do.
    /// - Parameters:
    ///   - place: what is listened to now.
    ///   - position: the moment that has come to, nil before its first sound.
    ///   - isAtEnd: whether there is nothing more of it for now, as when the picture is nearly where the recording ends.
    ///   - picture: the moment on the picture while it is back in the stream, nil while it is live.
    ///   - known: until when everything from the picture on was listened to.
    ///   - tapeHolds: whether the tape of the stream's sound has what was said at `known`.
    ///   - recording: when the recording begins, nil without one.
    public static func change(
        from place: Place, at position: Double?, isAtEnd: Bool, picture: Double?, known: Double, tapeHolds: Bool, recording: Double?
    ) -> Place? {
        guard let picture else { return place == .stream ? nil : .stream }
        guard known - picture < notice else { return nil }
        let isOnItsWay = position.map { $0 <= known + slack && $0 >= known - delay } ?? true
        if isOnItsWay, place == .stream || !tapeHolds || !isAtEnd { return nil }
        if tapeHolds { return .stream }
        return recording.map { known >= $0 } == true ? .recording : nil
    }
}
