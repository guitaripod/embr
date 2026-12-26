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
        var turn: ClipModeTransition.Turn?
        if clipsForcesLandscape {
            clipsFoundWindowSideways = OrientationCoordinator.isLandscape(window.windowScene)
            clipsReturnMask = OrientationCoordinator.phoneMask
            OrientationCoordinator.phoneMask = .landscape
            if !clipsFoundWindowSideways { turn = { [weak self] in await self?.unanimated { await self?.turnForClips() } } }
        } else {
            clipsReturnMask = nil
        }
        (clipsNav.viewControllers.first as? ClipsViewController)?.holdForGate()
        clipGate.enter(
            in: window,
            turn: turn,
            switchRoom: { [weak self] in self?.commitRoom(target) },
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
        (clipsNav.viewControllers.first as? ClipsViewController)?.prepareForExit()
        var turn: ClipModeTransition.Turn?
        if clipsReturnMask != nil { turn = { [weak self] in await self?.unanimated { await self?.turnBackFromClips() } } }
        clipGate.exit(
            in: window,
            turn: turn,
            switchRoom: { [weak self] in
                self?.commitRoom(target)
                arrive?()
            },
            completion: { [weak self] in self?.focusSelectedRoom() }
        )
    }

    private var clipsForcesLandscape: Bool {
        guard OrientationCoordinator.isPhone else { return false }
        let size = view.window?.bounds.size ?? view.bounds.size
        return size.width > 0 && size.height > 0 && !OrientationCoordinator.usesTabletLayout(for: size)
    }

    /// Turns behind the black take no time over it: nobody sees the turn, and iOS would spend a third of a second on it.
    private func unanimated(_ turn: () async -> Void) async {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        await turn()
    }

    /// Turns the window sideways for the tape. One that will not turn gets its orientations back, and the tape is
    /// played upright.
    private func turnForClips() async {
        guard await !turnWindow(sideways: true) else { return }
        OrientationCoordinator.phoneMask = clipsReturnMask ?? .allButUpsideDown
        clipsReturnMask = nil
        setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    /// Gives the window back the way the viewer holds the phone, before the next room is seen: upright, unless the phone
    /// is held sideways and free to turn. One that cannot tell, lying on a table, goes back to how the room found it.
    private func turnBackFromClips() async {
        let restored = clipsReturnMask ?? .allButUpsideDown
        clipsReturnMask = nil
        if clipsForcesLandscape, !(OrientationCoordinator.isHeldSideways ?? clipsFoundWindowSideways) {
            OrientationCoordinator.phoneMask = .portrait
            _ = await turnWindow(sideways: false)
        }
        OrientationCoordinator.phoneMask = restored
        setNeedsUpdateOfSupportedInterfaceOrientations()
        await windowComesToRest()
    }

    /// Turns the window and returns once it has turned, or false for one that has not after a second and a half.
    ///
    /// A refused request is not a refused turn. With the phone's rotation lock on, iOS refuses every request while the
    /// mask turns the window by itself a moment later, or not until the mask is offered again, so both are offered again
    /// every tenth of a second and only the window's own shape is believed.
    private func turnWindow(sideways: Bool) async -> Bool {
        guard let scene = view.window?.windowScene else { return false }
        let began = CACurrentMediaTime()
        let isThere = { [weak self] in
            guard let self, let size = view.window?.bounds.size else { return true }
            return !isWindowTurning && (size.width > size.height) == sideways
                && OrientationCoordinator.isLandscape(scene) == sideways
        }
        for tick in 0..<150 where !isThere() {
            if tick.isMultiple(of: 10), !isWindowTurning {
                setNeedsUpdateOfSupportedInterfaceOrientations()
                await Task.yield()
                OrientationCoordinator.rotate(scene, to: sideways ? .landscapeRight : .portrait) { error in
                    MidgarLog.info("clips turn refused: \(error.localizedDescription)", category: .ui)
                }
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        let turned = isThere()
        let ms = Int((CACurrentMediaTime() - began) * 1000)
        MidgarLog.info("clips window \(turned ? "turned" : "would not turn") \(sideways ? "sideways" : "upright") in \(ms) ms", category: .ui)
        return turned
    }

    /// Waits out a turn that iOS makes of its own accord once it may, for no longer than half a second.
    private func windowComesToRest() async {
        try? await Task.sleep(for: .milliseconds(30))
        for _ in 0..<50 where isWindowTurning {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func focusSelectedRoom() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .screenChanged, argument: selectedViewController?.view)
    }
}
