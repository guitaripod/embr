import Foundation

extension SubtitleLook {
    /// The presets' shelves, in the order the sheet shows them.
    public enum Shelf: String, Sendable, CaseIterable {
        case calm
        case show
    }

    public static let shelves: [(shelf: Shelf, looks: [SubtitleLook])] = [
        (.calm, [
            .standard,
            SubtitleLook(template: "film", text: Ink(0xFFE36E), backing: .none, edge: .outline, mark: .star),
            SubtitleLook(template: "clear", backing: .none, edge: .shadow),
            SubtitleLook(template: "teletext", typeface: .mono, strength: 1),
            SubtitleLook(template: "paper", typeface: .serif, text: Ink(0x2B2118), back: Ink(0xF6EBD6), strength: 0.95, mark: .flower),
            SubtitleLook(template: "midnight", typeface: .rounded, text: Ink(0xD9CCFF), back: Ink(0x15102B), strength: 0.8, mark: .sparkle),
        ]),
        (.show, [
            SubtitleLook(
                template: "karaoke", typeface: .rounded, back: Ink(0x2A0A3C), strength: 0.75,
                followsWords: true, said: Ink(0xFF6FB1), mark: .note
            ),
            SubtitleLook(template: "neon", typeface: .rounded, text: Ink(0xE9FEFF), backing: .none, edge: .shadow, glow: Ink(0x18D9FF), mark: .bolt),
            SubtitleLook(template: "comic", typeface: .rounded, text: .black, backing: .bubble, back: .white, strength: 1, mark: .star),
            SubtitleLook(template: "fansub", typeface: .rounded, backing: .none, edge: .outline, edgeInk: Ink(0x5B2BE0), mark: .heart),
            SubtitleLook(template: "terminal", typeface: .mono, text: Ink(0x5CFF9D), back: Ink(0x04140A), strength: 0.9, followsWords: true),
            SubtitleLook(template: "campfire", text: Ink(0xFFF1DC), backing: .none, edge: .shadow, glow: Ink(0xFF6A1F), mark: .sparkle),
            SubtitleLook(template: "sakura", typeface: .rounded, text: Ink(0xFFE4EF), backing: .bubble, back: Ink(0x7A2B53), strength: 0.8, mark: .flower),
            SubtitleLook(template: "arcade", typeface: .mono, text: Ink(0xFFD23F), backing: .none, edge: .outline, edgeInk: Ink(0xA3134F), mark: .bolt),
            SubtitleLook(
                template: "gold", typeface: .serif, text: Ink(0xFFF3CF), back: Ink(0x1C1404), strength: 0.7, glow: Ink(0xB98100),
                followsWords: true, said: Ink(0xFFC531), mark: .star
            ),
            SubtitleLook(template: "frost", text: Ink(0xEAF8FF), backing: .none, edge: .outline, edgeInk: Ink(0x0B4F7D), glow: Ink(0x6FD3FF), mark: .sparkle),
        ]),
    ]

    /// Every preset, shelf by shelf.
    public static let templates: [SubtitleLook] = shelves.flatMap(\.looks)

    public static func template(id: String) -> SubtitleLook? {
        templates.first { $0.template == id }
    }
}
