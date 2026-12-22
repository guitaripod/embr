#if DEBUG
import EmbrCore
import MidgarCore
import UIKit

extension ListeningController {
    /// `-screenshotHear <language>` listens to the page's stream for as long as it is open, spoken in that language, and
    /// logs every line's lead and once a minute what the device pays for it: heat, battery, processor time and memory.
    /// `-screenshotHearPlain 1` leaves the lines untranslated. `-screenshotHearOn <minutes>` with
    /// `-screenshotHearOff <minutes>` takes turns, so both halves of a run meet the same stream and the same air.
    func beginCheckIfAsked() {
        guard let language = ScreenshotRouter.option("Hear") else { return }
        setChosenLanguage(language)
        allowModel()
        setTarget(ScreenshotRouter.option("HearPlain") == "1" ? nil : ChatTranslator.viewerLanguage())
        ListeningCheck.shared.begin(with: self)
    }
}

/// The device check: writes to the log what listening costs and how early its lines are.
@MainActor
final class ListeningCheck {
    static let shared = ListeningCheck()

    private weak var controller: ListeningController?
    private var lines: AnyObject?
    private var total = ListeningTally()
    private var minute = 0
    private var processor = 0.0
    private var firstPicture: Double?

    func begin(with controller: ListeningController) {
        self.controller = controller
        UIDevice.current.isBatteryMonitoringEnabled = true
        UIApplication.shared.isIdleTimerDisabled = true
        lines = controller.listener.lines.sink { [weak self] line in self?.note(line) }
        processor = Self.processorSeconds()
        controller.need(.check, true)
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.report() }
        }
        MidgarLog.info("listening check: begins, battery \(Self.battery), \(UIDevice.current.systemVersion)", category: .listening)
    }

    private func note(_ line: SpokenLine) {
        guard let picture = line.ready, let lead = line.lead else {
            MidgarLog.info("listening check: line before the picture is there", category: .listening)
            return
        }
        firstPicture = firstPicture ?? picture
        if let firstPicture, line.from > firstPicture + 6 { total.add(lead: lead) }
        MidgarLog.info(String(format: "listening check: line lead %.1f, spoken %.1f s, live end %.1f s ahead, %d letters", lead, line.to - line.from, Date().timeIntervalSince1970 - picture, line.spoken.count), category: .listening)
    }

    private func report() {
        minute += 1
        let now = Self.processorSeconds()
        let state = controller?.status.value
        MidgarLog.info(String(
            format: "listening check: minute %d, %@, so far %@, needs %.1f s more for 95 of 100, thermal %d, battery %@, processor %.1f s, memory %d MB",
            minute, String(describing: state ?? .off), total.summary, total.delay(for: 0.95),
            ProcessInfo.processInfo.thermalState.rawValue, Self.battery, now - processor, Self.memory
        ), category: .listening)
        processor = now
        takeTurns()
    }

    private func takeTurns() {
        guard let on = ScreenshotRouter.option("HearOn").flatMap(Int.init), let off = ScreenshotRouter.option("HearOff").flatMap(Int.init), on + off > 0 else { return }
        let listens = minute % (on + off) < on
        controller?.need(.check, listens)
        if minute % (on + off) == 0 || minute % (on + off) == on {
            MidgarLog.info("listening check: turn \(listens ? "on" : "off") at minute \(minute), battery \(Self.battery)", category: .listening)
        }
    }

    private static var battery: String {
        let state = UIDevice.current.batteryState
        return String(format: "%.0f%%%@", UIDevice.current.batteryLevel * 100, state == .charging || state == .full ? " charging" : "")
    }

    private static func processorSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private static var memory: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }
}
#endif
