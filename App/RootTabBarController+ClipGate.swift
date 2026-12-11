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

    /// Leaves the room for `target`; `arrive` runs on the new room as soon as it is selected, behind the closed gate.
    func leaveClipsRoom(to target: UITab, arrive: (() -> Void)? = nil) {
        guard !clipGate.isRunning else { return }
        guard let window = view.window else {
            commitRoom(target)
            arrive?()
            return
        }
        if clipsForcesLandscape {
            OrientationCoordinator.phoneMask = clipsReturnMask ?? [.portrait, .landscapeLeft, .landscapeRight]
            setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        (clipsNav.viewControllers.first as? ClipsViewController)?.prepareForExit()
        clipGate.exit(
            in: window,
            switchRoom: { [weak self] in
                self?.commitRoom(target)
                arrive?()
            },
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
        DispatchQueue.main.async { [weak self] in
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                Task { @MainActor in
                    await self?.settleRefusedTurn(in: scene, error: error)
                }
            }
        }
    }

    /// A refused request is not always a refused turn. iOS 18 refuses the request whenever the phone's rotation lock is
    /// on, while the landscape-only mask turns the window by itself a moment later, or not at all until the mask is
    /// offered again; undoing the mask at the refusal sent the window back upright under a feed laid out sideways. The
    /// window gets a second and a half, with the mask offered again every quarter second, and only a window still
    /// upright after that puts the orientations back.
    private func settleRefusedTurn(in scene: UIWindowScene, error: Error) async {
        for tick in 1...30 where !OrientationCoordinator.isLandscape(scene) {
            try? await Task.sleep(for: .milliseconds(50))
            guard tick.isMultiple(of: 5), !OrientationCoordinator.isLandscape(scene) else { continue }
            setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in }
        }
        guard !OrientationCoordinator.isLandscape(scene) else {
            MidgarLog.info("clips enter rotation request refused, window turned by its mask", category: .ui)
            clipGate.rotationDidSettle()
            return
        }
        MidgarLog.notice("clips enter rotation refused: \(error.localizedDescription)", category: .ui)
        if let restore = clipsReturnMask {
            OrientationCoordinator.phoneMask = restore
            clipsReturnMask = nil
            setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        clipGate.rotationDidSettle()
    }

    private func focusSelectedRoom() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .screenChanged, argument: selectedViewController?.view)
    }
}
