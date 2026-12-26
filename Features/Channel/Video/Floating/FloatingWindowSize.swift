import CoreGraphics
import Foundation

/// How large the viewer wants the window of a floating stream with its chat, kept between launches.
///
/// iOS opens every window small and keeps a size the viewer has pinched for eight hours only. The one thing that makes it
/// open a window wide is a picture so low that its least height asks for the whole width, and a window keeps its longer side
/// when its picture takes another shape. So a stream's window opens as a strip across its middle (`FloatingLayout.opening`)
/// and gets its whole height as soon as it is open, unless the viewer has made it smaller before.
@MainActor
struct FloatingWindowSize {
    private static let smallKey = "floatingWindow.isSmall"
    private static let widestKey = "floatingWindow.widest"
    /// A window at least this large, against the widest there was, counts as one the viewer wants wide.
    private static let wideShare = 0.85
    /// No wide window is smaller than this on any device. Builds of 2026-12-26 kept the size of one that was
    /// still on its way.
    private static let leastWide = 250.0

    let defaults: UserDefaults

    let store: SettingsStore

    init(defaults: UserDefaults = .standard, store: SettingsStore = .shared) {
        self.defaults = defaults
        self.store = store
    }

    /// Whether the next window opens as wide as the device allows.
    var opensWide: Bool { opensWide(with: store.current.floatingWindowOpening) }

    func opensWide(with opening: FloatingWindowOpening) -> Bool {
        switch opening {
        case .asLeft: !defaults.bool(forKey: Self.smallKey)
        case .wide: true
        case .small: false
        }
    }

    /// The longer side of the widest window there was on this device, in points.
    var widest: CGFloat? {
        let widest = defaults.double(forKey: Self.widestKey)
        return widest >= Self.leastWide ? widest : nil
    }

    /// A window has come to rest at `size`: right after it opened wide, or because the viewer pinched it.
    func rested(at size: CGSize, afterOpeningWide: Bool) {
        let side = max(size.width, size.height)
        guard side > 1 else { return }
        if afterOpeningWide {
            guard side >= Self.leastWide else { return }
            return defaults.set(Double(side), forKey: Self.widestKey)
        }
        guard let widest else { return }
        defaults.set(side < widest * Self.wideShare, forKey: Self.smallKey)
    }
}
