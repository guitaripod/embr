import MidgarCore
import UIKit

/// The room-level side of the Clips gate: which room to come back to, whether the window can turn, and when to ask
/// the scene to do it. The transition itself is `ClipModeTransition`; this file only decides what the gate covers.
extension RootTabBarController {
    func enterClipsRoom(_ target: UITab) {
        guard !clipGate.isRunning else { return }
        guard let window = view.window else {
            commitRoom(target)
            return
        }
        let previous = selectedRoom
        lastRoom = previous == .clips ? nil : previous
        let phoneShaped = clipsForcesLandscape
        let wasLandscape = window.windowScene.map(OrientationCoordinator.isLandscape) ?? false
        if phoneShaped {
            clipsReturnMask = OrientationCoordinator.phoneMask
            OrientationCoordinator.phoneMask = .landscape
        } else {
            clipsReturnMask = nil
        }
        let needsRotation = phoneShaped && !wasLandscape
        let clipsRoom = clipsNav.viewControllers.first as? ClipsViewController
        clipsRoom?.holdForGate()
        clipGate.enter(
            in: window,
            waitForRotation: needsRotation,
            switchRoom: { [weak self] in self?.commitRoom(target) },
            rotate: { [weak self] in
                guard let self, needsRotation else { return }
                lockClipsLandscape()
            },
            completion: { [weak self] in
                guard let self else { return }
                (self.clipsNav.viewControllers.first as? ClipsViewController)?.releaseForGate()
                self.focusSelectedRoom()
            }
        )
    }

    func leaveClipsRoom(to target: UITab) {
        guard !clipGate.isRunning else { return }
        guard let window = view.window else {
            commitRoom(target)
            return
        }
        if clipsForcesLandscape {
            OrientationCoordinator.phoneMask = clipsReturnMask ?? [.portrait, .landscapeLeft, .landscapeRight]
            setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        (clipsNav.viewControllers.first as? ClipsViewController)?.prepareForExit()
        clipGate.exit(
            in: window,
            switchRoom: { [weak self] in self?.commitRoom(target) },
            completion: { [weak self] in
                guard let self else { return }
                clipsReturnMask = nil
                focusSelectedRoom()
            }
        )
    }

    private var clipsForcesLandscape: Bool {
        guard OrientationCoordinator.isPhone else { return false }
        let size = view.window?.bounds.size ?? view.bounds.size
        return size.width > 0 && size.height > 0 && !OrientationCoordinator.usesTabletLayout(for: size)
    }

    private func lockClipsLandscape() {
        guard let scene = view.window?.windowScene else {
            clipGate.rotationDidSettle()
            return
        }
        setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { [weak self] error in
            MidgarLog.notice("clips enter rotation refused: \(error.localizedDescription)", category: .ui)
            Task { @MainActor in
                guard let self else { return }
                if let restore = self.clipsReturnMask {
                    OrientationCoordinator.phoneMask = restore
                    self.clipsReturnMask = nil
                    self.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
                self.clipGate.rotationDidSettle()
            }
        }
    }

    private func focusSelectedRoom() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .screenChanged, argument: selectedViewController?.view)
    }
}
