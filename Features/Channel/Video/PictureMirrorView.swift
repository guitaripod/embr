import UIKit

/// Holds the player's picture and, when asked, draws it a second time upside down above its own top edge. The copy is
/// made where the screen is composed, so it is always the frame on show and nothing is decoded or read back for it.
final class PictureMirrorView: UIView {
    override static var layerClass: AnyClass { CAReplicatorLayer.self }

    private var replicator: CAReplicatorLayer { layer as! CAReplicatorLayer }

    var isReflecting = false {
        didSet { replicator.instanceCount = isReflecting ? 2 : 1 }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        replicator.instanceCount = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        replicator.instanceTransform = Self.reflection(height: bounds.height)
    }

    /// Turns the picture over its top edge, told from the middle of the layer as a replicator reads it.
    static func reflection(height: CGFloat) -> CATransform3D {
        CATransform3DScale(CATransform3DMakeTranslation(0, -height, 0), 1, -1, 1)
    }
}
