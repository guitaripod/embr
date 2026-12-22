import MidgarUI

extension MidgarTheme {
    /// Embr's look in MidgarUI screens: the accent, which a supporter picks, and on Apple TV the dark room of
    /// ``StudioPalette``.
    @MainActor static var embr: MidgarTheme {
        #if os(tvOS)
        MidgarTheme(
            accent: MidgarColor(StudioPalette.emberLight),
            background: MidgarColor(StudioPalette.background),
            surface: MidgarColor(StudioPalette.panel),
            label: MidgarColor(StudioPalette.text),
            secondaryLabel: MidgarColor(StudioPalette.muted),
            separator: MidgarColor(StudioPalette.line)
        )
        #else
        MidgarTheme(accent: MidgarColor(Theme.accent))
        #endif
    }
}
