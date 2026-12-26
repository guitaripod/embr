import MidgarStage
import UIKit

/// How the Founding Member screens look on the stage every Midgar app shares (`MidgarHeroView`): the flame in the
/// color being tried on, cut out, in a glow of that color with embers rising from it. A purchase celebrates on the
/// same stage, in the member's color.
@MainActor
enum SupporterHeroStage {
    static func look(for accent: SupporterAccent) -> MidgarHeroLook {
        let base = components(of: accent.color)
        let bright = mixed(base, toward: 1, by: 0.4)
        let deep = mixed(base, toward: 0, by: 0.28)
        return MidgarHeroLook(
            atmosphere: .glow,
            palette: [base, bright, deep, base],
            paletteOnLight: [deep, base, mixed(base, toward: 0, by: 0.45), deep],
            motes: .embers,
            moteCount: 44,
            arrangement: .spotlight,
            cardHeight: 0.8
        )
    }

    /// The colors the sidebar's stage hangs a flame of, in the order its hand shows them: the flame's own ember first.
    static let sidebarFlames: [SupporterAccent] = [.ember, .violet, .rose, .gold, .mint, .ocean, .frost]

    /// The sidebar's Founding Member stage: a fanned hand of flames in embers, lit by whichever flame is in front.
    static var sidebarLook: MidgarHeroLook {
        let ember = components(of: SupporterAccent.ember.color)
        return MidgarHeroLook(
            atmosphere: .glow,
            palette: [ember, mixed(ember, toward: 1, by: 0.4), mixed(ember, toward: 0, by: 0.28), ember],
            motes: .embers,
            moteCount: 36,
            arrangement: .fan,
            lightFollowsCards: true,
            cardHeight: 0.78
        )
    }

    /// The sidebar's Studio Pro stage, in the colors Studio wears.
    static var studioLook: MidgarHeroLook {
        MidgarHeroLook(
            atmosphere: .glow,
            palette: [StudioPalette.ember, StudioPalette.emberLight, StudioPalette.rose, StudioPalette.violet].map(components),
            motes: .embers,
            moteCount: 36,
            arrangement: .spotlight,
            cardHeight: 0.78
        )
    }

    /// The flame in `accent`, as the one card the stage hangs.
    static func card(for accent: SupporterAccent) -> [MidgarHeroCard] {
        guard let flame = accent.flameImage?.cgImage else { return [] }
        return [MidgarHeroCard(id: "flame." + accent.rawValue, image: flame, corner: 0, isCutout: true)]
    }

    private static func components(of color: UIColor) -> MidgarHeroColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return MidgarHeroColor(red: Double(red), green: Double(green), blue: Double(blue))
    }

    /// `color` moved `share` of the way to white (`level` 1) or black (`level` 0).
    private static func mixed(_ color: MidgarHeroColor, toward level: Double, by share: Double) -> MidgarHeroColor {
        MidgarHeroColor(
            red: color.red + (level - color.red) * share,
            green: color.green + (level - color.green) * share,
            blue: color.blue + (level - color.blue) * share
        )
    }
}
