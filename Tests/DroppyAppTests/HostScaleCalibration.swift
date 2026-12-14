import Foundation

/// Synchronous layout benchmarks report monotonic elapsed time and guard
/// the actual main-thread work separately. A preempted test thread consumes
/// no CPU. Explicit probe and icon counters still detect blocking file access.
/// Use only across synchronous operations on the same thread.
struct LayoutTimer {
    private let wall = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    private let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)

    func elapsed() -> (wall: Double, cpu: Double) {
        let cpuMs = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1_000_000
        let wallMs = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - wall) / 1_000_000
        return (wallMs, cpuMs)
    }
}

/// Adjust best-of-three throughput budgets for contention. The fixed
/// reference is much shorter than the work it estimates, so a fast sample
/// must never reduce the quiet-host budget.
enum HostScaleCalibration {
    /// Calibration reference point captured on a quiet host (Apple Silicon,
    /// load < 2). Chosen so the factor is ~1.0 on an uncontended machine.
    private static let quietReferenceMs: Double = 2.0

    /// Runs the fixed reference workload and returns how many times slower
    /// the current host is versus the quiet reference, clamped to a sane
    /// range so a hiccup cannot produce absurd budgets either way.
    static func factor() -> Double {
        let probes = (0..<200).map { "reference string \($0) alpha beta gamma" }
        let started = CFAbsoluteTimeGetCurrent()
        var acc = 0
        for _ in 0..<40 {
            for probe in probes {
                acc += probe.count + (probe.hasPrefix("reference") ? 1 : 0)
            }
        }
        let ms = (CFAbsoluteTimeGetCurrent() - started) * 1_000
        precondition(acc > 0)
        return min(20, max(1, ms / quietReferenceMs))
    }

    /// The budget scaled to current host speed. Quiet hosts keep the original.
    static func budget(_ baseMs: Double) -> Double {
        baseMs * factor()
    }
    /// Best-of-three wall-clock measurement. Host contention is transient and
    /// asymmetric — a fully loaded machine steals the CPU unevenly — so a
    /// single measurement is dominated by whoever else ran during it. The
    /// minimum of three repetitions measures the code's true throughput when
    /// it actually gets the processor; failure then requires sustained
    /// contention across all three passes, which calibration scaling covers.
    static func measureMinMs(_ repetitions: Int = 3, _ body: () -> Void) -> Double {
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<repetitions {
            let started = CFAbsoluteTimeGetCurrent()
            body()
            best = min(best, (CFAbsoluteTimeGetCurrent() - started) * 1_000)
        }
        return best
    }

}
