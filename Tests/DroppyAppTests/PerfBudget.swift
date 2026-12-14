import Foundation
import XCTest

/// Shared timing primitives for performance regression tests.
///
/// CPU-bound synchronous work is measured with CPU clocks, not wall time: a
/// busy host can deschedule the test thread for hundreds of milliseconds
/// without making the measured code slower. Asynchronous user-visible paths
/// still need wall-clock ceilings; `loadScaledMilliseconds` scales only those
/// ceilings from the one-minute load average read once for the test process.
/// The scale is `max(1, loadAverage / processorCount)`, capped at 4×. The cap
/// is deliberate: it absorbs queueing noise on a shared host without allowing
/// a loaded machine to excuse an unbounded product regression.
enum PerfBudget {
    private static let loadAverageOnce: Double = {
        var samples = [Double](repeating: 0, count: 3)
        guard getloadavg(&samples, 3) == 3 else { return 0 }
        return samples[0]
    }()

    private static let processorCountOnce = max(1, ProcessInfo.processInfo.processorCount)

    static var processLoadAverage: Double { loadAverageOnce }
    static var processLoadScale: Double {
        scale(loadAverage: loadAverageOnce, processorCount: processorCountOnce)
    }

    static func scale(loadAverage: Double, processorCount: Int, floor: Double = 1, cap: Double = 4) -> Double {
        precondition(processorCount > 0, "processor count must be positive")
        precondition(floor >= 0, "scale floor must be non-negative")
        precondition(cap >= floor, "scale cap must be at least the floor")
        guard loadAverage.isFinite, loadAverage > 0 else { return floor }
        return min(cap, max(floor, 1.5 * loadAverage / Double(processorCount)))
    }

    /// Ceiling for an asynchronous wall-clock measurement, or for a CPU-time
    /// guard whose memory/cache cost measurably rises under host contention.
    /// The bounded scale absorbs that contention while remaining far below a
    /// genuinely quadratic or redraw-on-main regression.
    static func loadScaledMilliseconds(_ baseMs: Double, cap: Double = 4) -> Double {
        baseMs * scale(loadAverage: loadAverageOnce, processorCount: processorCountOnce, cap: cap)
    }

    static func threadCPUMilliseconds() -> Double {
        var stamp = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &stamp) == 0 else {
            XCTFail("CLOCK_THREAD_CPUTIME_ID is unavailable")
            return 0
        }
        return Double(stamp.tv_sec) * 1_000 + Double(stamp.tv_nsec) / 1_000_000
    }

    static func processCPUMilliseconds() -> Double {
        var stamp = timespec()
        guard clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &stamp) == 0 else {
            XCTFail("CLOCK_PROCESS_CPUTIME_ID is unavailable")
            return 0
        }
        return Double(stamp.tv_sec) * 1_000 + Double(stamp.tv_nsec) / 1_000_000
    }

    /// CPU milliseconds consumed by `body` on the calling thread. Use this for
    /// synchronous work whose regression is computational; do not use it for a
    /// genuinely asynchronous publishing or timeout measurement.
    static func measureThreadCPUMs(_ body: () -> Void) -> Double {
        let start = threadCPUMilliseconds()
        body()
        return threadCPUMilliseconds() - start
    }

    /// CPU milliseconds consumed by the whole process while `body` runs. This
    /// is useful for a synchronous API that internally uses helper threads;
    /// because the suite runs serially, unrelated test work is not concurrent.
    static func measureProcessCPUMs(_ body: () -> Void) -> Double {
        let start = processCPUMilliseconds()
        body()
        return processCPUMilliseconds() - start
    }

    /// Best-of-several thread-CPU measurement for cache-sensitive synchronous
    /// work. Unlike best-of wall time, a descheduled pass contributes no CPU,
    /// so the minimum is not merely a measure of host queue noise.
    static func measureMinThreadCPUMs(_ repetitions: Int = 3, _ body: () -> Void) -> Double {
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<max(1, repetitions) {
            best = min(best, measureThreadCPUMs(body))
        }
        return best
    }

    /// Wall-clock diagnostic/benchmark measurement retained for printed
    /// diagnostics. Assertions should use a CPU helper or an explicit
    /// load-scaled asynchronous ceiling rather than raw wall time.
    static func measureMinWallMs(_ repetitions: Int = 3, _ body: () -> Void) -> Double {
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<max(1, repetitions) {
            let started = CFAbsoluteTimeGetCurrent()
            body()
            best = min(best, (CFAbsoluteTimeGetCurrent() - started) * 1_000)
        }
        return best
    }
}
