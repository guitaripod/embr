import Foundation

/// How Embr's notifications look and sound beyond which channels send them: a favorite's category changes, a crowd
/// folded into one, the stream's picture, sound, whispers, and quiet hours in which everything still arrives in
/// Notification Center without a sound or lighting the screen.
public nonisolated struct NotificationPreferences: Codable, Sendable, Equatable {
    public var categoryChanges: Bool
    public var groupsCrowds: Bool
    public var streamPicture: Bool
    public var sound: Bool
    public var whispers: Bool
    public var quietHours: Bool
    /// Minutes after midnight, local time.
    public var quietStart: Int
    /// Minutes after midnight, local time; earlier than the start means quiet hours run past midnight.
    public var quietEnd: Int

    public init(
        categoryChanges: Bool = true,
        groupsCrowds: Bool = true,
        streamPicture: Bool = true,
        sound: Bool = true,
        whispers: Bool = true,
        quietHours: Bool = false,
        quietStart: Int = 23 * 60,
        quietEnd: Int = 8 * 60
    ) {
        self.categoryChanges = categoryChanges
        self.groupsCrowds = groupsCrowds
        self.streamPicture = streamPicture
        self.sound = sound
        self.whispers = whispers
        self.quietHours = quietHours
        self.quietStart = quietStart
        self.quietEnd = quietEnd
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = NotificationPreferences()
        categoryChanges = try container.decodeIfPresent(Bool.self, forKey: .categoryChanges) ?? fallback.categoryChanges
        groupsCrowds = try container.decodeIfPresent(Bool.self, forKey: .groupsCrowds) ?? fallback.groupsCrowds
        streamPicture = try container.decodeIfPresent(Bool.self, forKey: .streamPicture) ?? fallback.streamPicture
        sound = try container.decodeIfPresent(Bool.self, forKey: .sound) ?? fallback.sound
        whispers = try container.decodeIfPresent(Bool.self, forKey: .whispers) ?? fallback.whispers
        quietHours = try container.decodeIfPresent(Bool.self, forKey: .quietHours) ?? fallback.quietHours
        quietStart = Self.clamp(try container.decodeIfPresent(Int.self, forKey: .quietStart) ?? fallback.quietStart)
        quietEnd = Self.clamp(try container.decodeIfPresent(Int.self, forKey: .quietEnd) ?? fallback.quietEnd)
    }

    public static let standard = NotificationPreferences()

    /// Whether a notification at `date` arrives quietly: quiet hours are on and the local time falls from the start up
    /// to, not including, the end. A start equal to the end means quiet all day.
    public func isQuiet(at date: Date, calendar: Calendar = .current) -> Bool {
        guard quietHours else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if quietStart == quietEnd { return true }
        if quietStart < quietEnd { return minute >= quietStart && minute < quietEnd }
        return minute >= quietStart || minute < quietEnd
    }

    /// Whether a notification at `date` plays a sound.
    public func plays(at date: Date, calendar: Calendar = .current) -> Bool {
        sound && !isQuiet(at: date, calendar: calendar)
    }

    private static func clamp(_ minutes: Int) -> Int {
        ((minutes % 1440) + 1440) % 1440
    }
}
