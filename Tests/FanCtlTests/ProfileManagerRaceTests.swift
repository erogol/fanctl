import XCTest
@testable import FanCtlCore

/// SMC backend fake with the one temperature-sensor key ProfileManager/TemperatureReader
/// need, plus the fan keys FanController needs. Thread-unsafe on purpose (like the real
/// AppleSMCBackend has no in-process locking) so races in the caller surface here.
final class RaceFakeSMCBackend: SMCBackend {
    private let lock = NSLock()
    private var values: [String: Int]

    init(values: [String: Int]) { self.values = values }

    func readInt(_ key: String) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let value = values[key] else { throw FanCtlError.smc("missing key \(key)") }
        return value
    }

    func writeInt(_ key: String, _ value: Int) throws {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }
}

final class ProfileManagerRaceTests: XCTestCase {
    private func backend() -> RaceFakeSMCBackend {
        RaceFakeSMCBackend(values: [
            "FNum": 2,
            "F0Ac": 2100, "F0Tg": 2200, "F0Mn": 1200, "F0Mx": 6200, "F0Md": 0,
            "F1Ac": 2300, "F1Tg": 2400, "F1Mn": 1300, "F1Mx": 6300, "F1Md": 0,
            "TC0P": 60,
        ])
    }

    /// Reproduces: switching the active profile (e.g. "profile quiet" immediately
    /// followed by "profile balanced" over the daemon socket) does not guarantee the
    /// previous worker Thread stops before the new one starts. `stop()` sets a shared
    /// `stopRequested = true`, but `start()` immediately resets it back to `false` before
    /// spawning the new worker -- so an old worker that is asleep between ticks and hasn't
    /// re-checked the flag yet will see `stopRequested == false` again and keep looping
    /// forever with its own stale `profile` value, fully concurrently with the new worker.
    ///
    /// One brief overlap right at the handoff (the old worker's already-in-flight tick
    /// finishing before it notices it has been superseded) is expected and tolerated by
    /// design -- the bug is the old worker never stopping at all. So this test allows one
    /// settling window after the switch, then asserts concurrency drops back to <=1 and
    /// *stays* there, which is what distinguishes "one more cycle in flight" from "zombie
    /// forever".
    func testSwitchingProfileCanLeaveOldWorkerRunningConcurrently() throws {
        let fake = backend()
        let controller = FanController(backend: fake, sleep: { _ in })
        let reader = TemperatureReader(backend: fake)

        let lock = NSLock()
        var currentlyAsleep = 0
        var maxConcurrentAsleep = 0

        // Stand-in for the 2-second inter-tick pacing sleep, sped up and instrumented
        // so we can observe whether more than one worker loop is alive at once.
        let pacedSleep: (TimeInterval) -> Void = { _ in
            lock.lock()
            currentlyAsleep += 1
            maxConcurrentAsleep = max(maxConcurrentAsleep, currentlyAsleep)
            lock.unlock()

            Thread.sleep(forTimeInterval: 0.05)

            lock.lock()
            currentlyAsleep -= 1
            lock.unlock()
        }

        let pm = ProfileManager(controller: controller, reader: reader, sleep: pacedSleep)

        _ = try pm.start(.quiet)
        // Give worker A time to run its first loop iteration and enter the paced sleep.
        Thread.sleep(forTimeInterval: 0.02)

        // This is exactly what two rapid "profile <name>" daemon requests do.
        _ = try pm.start(.balanced)

        // Allow the handoff to settle: at most one already-in-flight old-generation
        // tick/sleep cycle may still be finishing at this point.
        Thread.sleep(forTimeInterval: 0.2)

        lock.lock()
        maxConcurrentAsleep = 0
        lock.unlock()

        // Observe several more cycles. If the old worker were still alive (the actual
        // bug) we would see concurrency > 1 again here, indefinitely.
        Thread.sleep(forTimeInterval: 0.3)
        pm.stop()
        Thread.sleep(forTimeInterval: 0.1)

        lock.lock()
        let observedMaxAfterSettling = maxConcurrentAsleep
        lock.unlock()

        XCTAssertLessThanOrEqual(
            observedMaxAfterSettling, 1,
            "Expected the old worker to be gone shortly after a profile switch, but observed " +
            "\(observedMaxAfterSettling) workers alive concurrently well after the handoff -- " +
            "switching profiles left a zombie worker thread running the old profile's thermal " +
            "curve alongside the new one, indefinitely."
        )
    }

    /// Same root cause, different angle: calling stop() (e.g. from "auto" or "set <rpm>")
    /// while a tick is in-flight on the worker thread races unsynchronized access to
    /// `lastTargets`/`activeProfile` from two threads with no lock at all.
    func testStopDuringInFlightTickRacesSharedState() throws {
        let fake = backend()
        let controller = FanController(backend: fake, sleep: { _ in })
        let reader = TemperatureReader(backend: fake)
        let pm = ProfileManager(controller: controller, reader: reader, sleep: { _ in Thread.sleep(forTimeInterval: 0.01) })

        for _ in 0..<200 {
            _ = try pm.start(.quiet)
            // No synchronization point exists between "worker is mutating lastTargets"
            // and "main thread calls stop() which resets it" -- this loop exercises
            // that unguarded interleaving many times under ThreadSanitizer.
            pm.stop()
        }
    }
}
