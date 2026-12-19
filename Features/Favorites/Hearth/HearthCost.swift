import Foundation
import MidgarCore

/// What the hearth's frames cost: the stage thread's time to move the field and encode a frame, and the GPU's time to
/// draw it. Logged as each stretch of one pace ends, next to the stage's own frame counts, so a device run reads both.
final class HearthCost: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    private var cpu = 0.0
    private var worstCPU = 0.0
    private var drawn = 0
    private var gpu = 0.0
    private var worstGPU = 0.0

    /// Frames in one report at most, so a long stretch still reports.
    static let longestStretch = 1_200

    func addCPU(_ seconds: Double) -> Int {
        lock.withLock {
            frames += 1
            cpu += seconds
            worstCPU = max(worstCPU, seconds)
            return frames
        }
    }

    func addGPU(_ seconds: Double) {
        guard seconds > 0, seconds < 1 else { return }
        lock.withLock {
            drawn += 1
            gpu += seconds
            worstGPU = max(worstGPU, seconds)
        }
    }

    /// Logs the stretch that just ended and starts a new count.
    func report(_ phase: String) {
        let line: String? = lock.withLock {
            defer {
                frames = 0
                cpu = 0
                worstCPU = 0
                drawn = 0
                gpu = 0
                worstGPU = 0
            }
            guard frames > 0 else { return nil }
            let gpuAverage = drawn > 0 ? gpu / Double(drawn) : 0
            return "Favorites hearth \(phase) costs GPU \(Self.ms(gpuAverage)) ms a frame (worst \(Self.ms(worstGPU))), "
                + "CPU \(Self.ms(cpu / Double(frames))) ms (worst \(Self.ms(worstCPU))), \(frames) frames"
        }
        if let line { MidgarLog.info(line, category: .ui) }
    }

    private static func ms(_ seconds: Double) -> String {
        String(format: "%.2f", seconds * 1000)
    }
}
