import Foundation

extension ChatBeam {
    /// The presets the beam sheet opens with, in the order it shows them.
    public static let templates: [ChatBeam] = [
        .standard,
        ChatBeam(form: .ember, colors: [ChatStyle.Ink(0xFFD27A), ChatStyle.Ink(0xFF6A1F), ChatStyle.Ink(0xC2185B)], brightness: 1.1, template: "campfire"),
        ChatBeam(form: .aurora, colors: [ChatStyle.Ink(0x3DFFB0), ChatStyle.Ink(0x2E9BFF), ChatStyle.Ink(0xB04DFF)], speed: 0.7, height: 1.3, template: "northern-lights"),
        ChatBeam(form: .plasma, colors: [ChatStyle.Ink(0xE6F4FF), ChatStyle.Ink(0x4FC3FF), ChatStyle.Ink(0x7A3CFF)], brightness: 1.2, speed: 1.3, template: "storm"),
        ChatBeam(form: .tide, colors: [ChatStyle.Ink(0x7FF6FF), ChatStyle.Ink(0x0FA3B1), ChatStyle.Ink(0x16407A)], speed: 0.8, height: 1.2, template: "lagoon"),
        ChatBeam(form: .prism, colors: [ChatStyle.Ink(0xFF5FA2), ChatStyle.Ink(0xFFE066), ChatStyle.Ink(0x5CE1E6)], template: "prism"),
        ChatBeam(form: .comet, colors: [ChatStyle.Ink(0xFFFFFF), ChatStyle.Ink(0xFF2E97), ChatStyle.Ink(0x6A00FF)], brightness: 1.15, speed: 1.4, template: "neon-run"),
        ChatBeam(form: .aurora, colors: [ChatStyle.Ink(0xFFC2D9), ChatStyle.Ink(0xFF7AB0), ChatStyle.Ink(0xC59BFF)], speed: 0.6, height: 1.1, template: "sakura"),
        ChatBeam(form: .plasma, colors: [ChatStyle.Ink(0xD8FF5C), ChatStyle.Ink(0x39FF14), ChatStyle.Ink(0x00A86B)], brightness: 1.1, speed: 1.6, template: "toxic"),
        ChatBeam(form: .ember, colors: [ChatStyle.Ink(0xFFF3C4), ChatStyle.Ink(0xF5B700), ChatStyle.Ink(0xA86B00)], brightness: 1.05, speed: 0.8, template: "gold"),
        ChatBeam(form: .tide, colors: [ChatStyle.Ink(0xFFFFFF), ChatStyle.Ink(0xA0A8B8), ChatStyle.Ink(0x3A4150)], brightness: 0.9, speed: 0.6, height: 0.8, template: "silver"),
        ChatBeam(form: .comet, colors: [ChatStyle.Ink(0xFFB3B3), ChatStyle.Ink(0xFF1E1E), ChatStyle.Ink(0x5A0000)], brightness: 1.2, speed: 2, height: 0.9, template: "redline"),
    ]

    public static func template(id: String) -> ChatBeam? {
        templates.first { $0.template == id }
    }
}
