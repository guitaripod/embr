import UIKit

/// Where the fold of a foldable phone cuts a view while the device is partly open, in the view's
/// own coordinates and including the margin around the crease that content keeps clear of.
nonisolated enum FoldRegion: Equatable, Sendable {
    case vertical(minX: CGFloat, maxX: CGFloat)
    case horizontal(minY: CGFloat, maxY: CGFloat)

    var thickness: CGFloat {
        switch self {
        case .vertical(let minX, let maxX): return maxX - minX
        case .horizontal(let minY, let maxY): return maxY - minY
        }
    }
}

@MainActor
enum Fold {
    /// The active fold across `view`, or nil on a display without one and while the device is flat.
    /// Read on every layout pass: the system reports regions after the first pass and never again
    /// by itself, and an empty answer means only that nothing is reported yet.
    static func region(in view: UIView) -> FoldRegion? {
        #if DEBUG
        if let posed = posedRegion(in: view) { return posed }
        #endif
        #if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            let regions = view.reservedRegions(kind: .division)
            guard let region = regions.first(where: \.isActive) else { return nil }
            return self.region(for: region.frame)
        }
        #endif
        return nil
    }

    /// The crease a region describes, decided by the band's own shape: a tall narrow band is a
    /// vertical fold, a wide shallow one a horizontal fold. Measured against the region rather
    /// than the window, since a Split View window sees a clipped sliver of a region that lies
    /// mostly outside it.
    private static func region(for frame: CGRect) -> FoldRegion? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        if frame.width <= frame.height {
            return .vertical(minX: frame.minX, maxX: frame.maxX)
        }
        return .horizontal(minY: frame.minY, maxY: frame.maxY)
    }

    #if DEBUG
    /// A crease posed by `-screenshotFold book|laptop`, so the layouts of both halves of a partly
    /// folded device can be photographed on a simulator whose hinge never reports an angle. Only a
    /// capture asks for one; a normal launch reads the system's regions alone.
    private static func posedRegion(in view: UIView) -> FoldRegion? {
        guard let pose = ScreenshotRouter.option("Fold"), view.bounds.width > 0 else { return nil }
        switch pose {
        case "book":
            let middle = view.bounds.midX
            let half: CGFloat = 20
            return .vertical(minX: middle - half, maxX: middle + half)
        case "laptop":
            let middle = view.bounds.midY
            let half: CGFloat = 20
            return .horizontal(minY: middle - half, maxY: middle + half)
        default:
            return nil
        }
    }
    #endif

    /// Rebuilds a grid's layout whenever the hinge moves, so its columns divide on the fold, and
    /// asks for the divided layout once more after the regions have arrived on a page opened onto
    /// an already folded device.
    static func invalidateLayout(of collectionView: UICollectionView) {
        #if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            let interaction = UIHingeInteraction { [weak collectionView] _, _ in
                collectionView?.collectionViewLayout.invalidateLayout()
            }
            collectionView.addInteraction(interaction)
            settle { [weak collectionView] in
                guard let collectionView, collectionView.window != nil else { return }
                collectionView.collectionViewLayout.invalidateLayout()
            }
        }
        #endif
    }

    /// Asks `view` to lay out again whenever the hinge moves, since a change of pose alone does not
    /// resize anything. Only the fact of a change is used; the angle never drives a layout. The
    /// regions arrive after the first pass and nothing reports their arrival, so a page opened onto
    /// an already folded device also lays out a few more times just after it appears.
    static func relayout(_ view: UIView) {
        #if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            let interaction = UIHingeInteraction { [weak view] _, _ in
                view?.setNeedsLayout()
                view?.layoutIfNeeded()
            }
            view.addInteraction(interaction)
            settle { [weak view] in
                guard let view, view.window != nil else { return }
                view.setNeedsLayout()
                view.layoutIfNeeded()
            }
        }
        #endif
    }

    private static func settle(_ pass: @escaping @MainActor () -> Void, remaining: Int = 5) {
        guard remaining > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            MainActor.assumeIsolated {
                pass()
                settle(pass, remaining: remaining - 1)
            }
        }
    }
}
