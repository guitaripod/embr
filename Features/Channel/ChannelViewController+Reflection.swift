import UIKit

/// The picture's reflection behind the status bar, wherever the picture stands under it.
extension ChannelViewController {
    var reflectsPicture: Bool { currentLayout.showsPlayerChrome && !UIAccessibility.isReduceTransparencyEnabled }

    override var preferredStatusBarStyle: UIStatusBarStyle { reflectsPicture ? .lightContent : .default }

    func setUpReflection() {
        reflection.translatesAutoresizingMaskIntoConstraints = false
        reflection.picture = { [weak self] in
            guard let self, let video = videoController else { return self?.hasHandedOff == true ? .unchanged : .nothing }
            return video.reflectedPicture(in: reflection)
        }
        view.insertSubview(reflection, aboveSubview: containerStack)
        NSLayoutConstraint.activate([
            reflection.topAnchor.constraint(equalTo: view.topAnchor),
            reflection.bottomAnchor.constraint(equalTo: containerStack.topAnchor),
            reflection.leadingAnchor.constraint(equalTo: containerStack.leadingAnchor),
            reflection.trailingAnchor.constraint(equalTo: containerStack.trailingAnchor)
        ])
        NotificationCenter.default.addObserver(
            self, selector: #selector(applyReflection),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil
        )
    }

    @objc func applyReflection() {
        reflection.isHidden = !reflectsPicture
        setNeedsStatusBarAppearanceUpdate()
    }
}
