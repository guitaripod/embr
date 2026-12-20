import Foundation

extension ChatBeam {
    /// The shelves the presets stand on, each for the streams and the people it was drawn from: the classics, cute and
    /// cozy streams and VTubers, shooters and retro games, hype moments, lo-fi and IRL, and horror nights.
    public enum Shelf: String, Sendable, CaseIterable {
        case classic
        case cozy
        case gamer
        case hype
        case chill
        case spooky
    }

    private static func ink(_ light: UInt32, _ body: UInt32, _ depth: UInt32) -> [ChatStyle.Ink] {
        [ChatStyle.Ink(light), ChatStyle.Ink(body), ChatStyle.Ink(depth)]
    }

    /// Every preset on its shelf, in the order the beam sheet shows them.
    public static let shelves: [(shelf: Shelf, beams: [ChatBeam])] = [
        (.classic, [
            .standard,
            ChatBeam(form: .ember, colors: ink(0xFFD27A, 0xFF6A1F, 0xC2185B), brightness: 1.1, template: "campfire"),
            ChatBeam(form: .plasma, colors: ink(0xE6F4FF, 0x4FC3FF, 0x7A3CFF), brightness: 1.2, speed: 1.3, template: "storm"),
            ChatBeam(form: .prism, colors: ink(0xFF5FA2, 0xFFE066, 0x5CE1E6), template: "prism"),
            ChatBeam(form: .ember, colors: ink(0xFFF3C4, 0xF5B700, 0xA86B00), brightness: 1.05, speed: 0.8, template: "gold"),
            ChatBeam(form: .tide, colors: ink(0xFFFFFF, 0xA0A8B8, 0x3A4150), brightness: 0.9, speed: 0.6, height: 0.8, template: "silver"),
        ]),
        (.cozy, [
            ChatBeam(form: .hearts, colors: ink(0xFFE3EE, 0xFF4D8D, 0xB3005E), brightness: 1.1, template: "love-bomb"),
            ChatBeam(form: .hearts, colors: ink(0xFFFFFF, 0xFFB3D9, 0xB39DFF), speed: 0.8, template: "kawaii"),
            ChatBeam(form: .petals, colors: ink(0xFFFFFF, 0xFFB7CE, 0xE05A8A), speed: 0.7, height: 1.1, template: "sakura"),
            ChatBeam(form: .bubbles, colors: ink(0xFFF4E0, 0xC8A2C8, 0x6B4226), speed: 0.8, template: "bubble-tea"),
            ChatBeam(form: .glitter, colors: ink(0xFFFFFF, 0xFFD1E8, 0xFFB000), brightness: 1.1, template: "glitter-bomb"),
            ChatBeam(form: .glitter, colors: ink(0xE0FFFF, 0xFF6FD8, 0x7B5CFF), brightness: 1.15, speed: 1.2, template: "idol-stage"),
            ChatBeam(form: .aurora, colors: ink(0xFFD6F0, 0x9AD0FF, 0xD6A8FF), speed: 0.6, height: 1.2, template: "cotton-candy"),
            ChatBeam(form: .ember, colors: ink(0xFFE0A3, 0xFF8A3D, 0x7A2E0E), speed: 0.7, height: 0.9, template: "cozy-cabin"),
        ]),
        (.gamer, [
            ChatBeam(form: .pixels, colors: ink(0xFFF35C, 0xFF3B3B, 0x3B5BFF), brightness: 1.1, template: "arcade"),
            ChatBeam(form: .pixels, colors: ink(0xFFF1A8, 0xFF7A00, 0xB00000), height: 1.1, template: "retro-fire"),
            ChatBeam(form: .horizon, colors: ink(0xFFD66B, 0xFF2BD6, 0x2B1B6B), brightness: 1.1, speed: 0.9, height: 1.2, template: "synthwave"),
            ChatBeam(form: .codeRain, colors: ink(0xD6FFD6, 0x00FF66, 0x004D1A), speed: 1.1, template: "code-rain"),
            ChatBeam(form: .comet, colors: ink(0xFFFFFF, 0xFF2E97, 0x6A00FF), brightness: 1.15, speed: 1.4, template: "neon-run"),
            ChatBeam(form: .comet, colors: ink(0xFFFFFF, 0xFFB000, 0xFF4000), brightness: 1.2, speed: 2.2, height: 0.8, template: "tracer"),
            ChatBeam(form: .comet, colors: ink(0xFFB3B3, 0xFF1E1E, 0x5A0000), brightness: 1.2, speed: 2, height: 0.9, template: "redline"),
            ChatBeam(form: .plasma, colors: ink(0xD8FF5C, 0x39FF14, 0x00A86B), brightness: 1.1, speed: 1.6, template: "toxic"),
            ChatBeam(form: .plasma, colors: ink(0xFFFFFF, 0xFF3030, 0x5A0000), brightness: 1.2, speed: 1.8, template: "overclock"),
        ]),
        (.hype, [
            ChatBeam(form: .equalizer, colors: ink(0xFFE066, 0x9146FF, 0x3D1A99), brightness: 1.15, speed: 1.2, template: "full-hype"),
            ChatBeam(form: .equalizer, colors: ink(0xFFFFFF, 0x00E5FF, 0xFF00C8), brightness: 1.1, speed: 1.5, template: "bass-drop"),
            ChatBeam(form: .prism, colors: ink(0xE3D5FF, 0x9146FF, 0x4B1FA8), brightness: 1.1, template: "purple-reign"),
            ChatBeam(form: .glitter, colors: ink(0xFF5E5E, 0x5EE1FF, 0xFFE15E), brightness: 1.2, speed: 1.4, height: 1.2, template: "confetti"),
            ChatBeam(form: .glitter, colors: ink(0xFFFFFF, 0xFFD54A, 0xB8860B), brightness: 1.2, template: "champion"),
        ]),
        (.chill, [
            ChatBeam(form: .equalizer, colors: ink(0xE6E6FF, 0x8C9EFF, 0x3A3F7A), brightness: 0.8, speed: 0.5, height: 0.8, template: "lofi-night"),
            ChatBeam(form: .aurora, colors: ink(0x3DFFB0, 0x2E9BFF, 0xB04DFF), speed: 0.7, height: 1.3, template: "northern-lights"),
            ChatBeam(form: .tide, colors: ink(0x7FF6FF, 0x0FA3B1, 0x16407A), speed: 0.8, height: 1.2, template: "lagoon"),
            ChatBeam(form: .tide, colors: ink(0xFFE29A, 0xFF7E5F, 0x7B2FF7), speed: 0.7, height: 1.1, template: "sunset-drive"),
            ChatBeam(form: .bubbles, colors: ink(0xD0F4FF, 0x3FA9F5, 0x0B2A5B), speed: 0.6, height: 1.2, template: "deep-sea"),
            ChatBeam(form: .aurora, colors: ink(0xFFFFFF, 0xB8C6FF, 0x4A5A8A), brightness: 0.85, speed: 0.5, template: "moonlight"),
        ]),
        (.spooky, [
            ChatBeam(form: .heartbeat, colors: ink(0xE8FFE8, 0x39FF14, 0x0B3D0B), template: "vital-signs"),
            ChatBeam(form: .heartbeat, colors: ink(0xFFD6D6, 0xFF1E1E, 0x4A0000), brightness: 1.1, speed: 1.3, template: "fright-night"),
            ChatBeam(form: .aurora, colors: ink(0xD8FFD0, 0x66FF99, 0x6A00A8), speed: 0.6, height: 1.3, template: "haunted"),
            ChatBeam(form: .lava, colors: ink(0xFFE08A, 0xFF4500, 0x5A0A00), speed: 0.8, template: "lava"),
            ChatBeam(form: .petals, colors: ink(0xE0B0FF, 0x7B2CBF, 0x240046), speed: 0.6, template: "witching-hour"),
        ]),
    ]

    /// Every preset, shelf by shelf.
    public static let templates: [ChatBeam] = shelves.flatMap(\.beams)

    public static func template(id: String) -> ChatBeam? {
        templates.first { $0.template == id }
    }
}
