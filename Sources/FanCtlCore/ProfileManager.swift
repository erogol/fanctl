import Foundation

public final class ProfileManager {
    private let controller: FanController
    private let reader: TemperatureReader
    private let sleep: (TimeInterval) -> Void
    private let log: (String) -> Void

    // All mutable state below is shared between the daemon's request-handling
    // thread (start/stop/activeProfileName) and the background worker Thread
    // spawned by start(). Every access goes through `lock`.
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var activeProfile: FanProfile?
    private var worker: Thread?
    private var lastTargets: [Int: Int] = [:]

    public init(
        controller: FanController,
        reader: TemperatureReader,
        sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        log: @escaping (String) -> Void = { _ in }
    ) {
        self.controller = controller
        self.reader = reader
        self.sleep = sleep
        self.log = log
    }

    public var activeProfileName: String? {
        lock.lock(); defer { lock.unlock() }
        return activeProfile?.rawValue
    }

    public func sensorStatus() -> String {
        let readings = reader.readings()
        if readings.isEmpty { return "No valid temperature sensors found" }
        return readings.map { "\($0.key): \($0.celsius)°C" }.joined(separator: "\n")
    }

    /// Starts a temperature-driven control loop for `profile`, superseding any
    /// previously running loop.
    ///
    /// Every worker thread is tagged with a monotonically increasing generation
    /// token captured at spawn time; a worker keeps looping only while its token
    /// is still the current one. This replaces a prior design that used a single
    /// shared `stopRequested` boolean: `start()` reset that flag back to `false`
    /// right after calling `stop()`, so a previous worker that was asleep between
    /// ticks and hadn't yet rechecked the flag would see it as `false` again and
    /// keep looping forever with its stale `profile` value, fully concurrently
    /// with the new worker (both writing competing fan targets). A generation
    /// counter can only invalidate a worker, never accidentally un-invalidate one,
    /// and it's cheap to check without blocking `start()`/`stop()` on the old
    /// worker's ~2s tick/sleep cycle (which the UI's 2s command timeout can't
    /// tolerate).
    public func start(_ profile: FanProfile) throws -> String {
        let token = invalidateCurrentWorker()

        _ = try tick(profile: profile, forceWrite: true)

        guard publish(profile: profile, token: token) else {
            // A concurrent stop()/start() superseded us while the forced tick ran.
            return "Profile start superseded by a newer command"
        }

        let thread = Thread { [weak self] in
            guard let self else { return }
            while self.isCurrent(token) {
                do { _ = try self.tick(profile: profile, forceWrite: false) }
                catch { self.log("profile \(profile.rawValue) tick failed: \(error)") }
                guard self.isCurrent(token) else { break }
                self.sleep(2.0)
            }
        }
        thread.name = "fanctl-profile-\(profile.rawValue)"

        lock.lock()
        worker = thread
        lock.unlock()

        thread.start()
        return "Started temperature-driven \(profile.rawValue) profile. Use 'fanctl auto' to stop."
    }

    public func stop() {
        _ = invalidateCurrentWorker()
    }

    public func tick(profile: FanProfile, forceWrite: Bool) throws -> ProfileTickResult {
        let temp = try reader.controlTemperature()
        let fans = try controller.status()
        let curve = ThermalCurve.curve(for: profile)

        let previousTargets = lock.withLockUnchecked { lastTargets }

        var targets: [Int: Int] = [:]
        var shouldWrite = forceWrite
        for fan in fans {
            let rawTarget = curve.targetRPM(temp: temp.celsius, fan: fan)
            let limited = rampLimitedTarget(rawTarget, fan: fan, emergency: temp.celsius >= 95, previous: previousTargets)
            targets[fan.index] = limited
            if abs((previousTargets[fan.index] ?? fan.targetRPM) - limited) >= 150 { shouldWrite = true }
        }
        if shouldWrite {
            for fan in fans {
                guard let rpm = targets[fan.index] else { continue }
                try controller.setFan(index: fan.index, rpm: rpm)
            }
            lock.withLockUnchecked { lastTargets = targets }
        }
        return ProfileTickResult(profile: profile, temperature: temp, targets: targets, wroteTargets: shouldWrite)
    }

    private func rampLimitedTarget(_ target: Int, fan: FanInfo, emergency: Bool, previous: [Int: Int]) -> Int {
        if emergency { return fan.maxRPM }
        guard let previousValue = previous[fan.index] else { return target }
        if target > previousValue { return min(target, previousValue + 700) }
        if target < previousValue { return max(target, previousValue - 500) }
        return target
    }

    // MARK: - Generation bookkeeping

    /// Bumps the generation (invalidating any currently running worker), clears
    /// published state, and returns the new generation token.
    @discardableResult
    private func invalidateCurrentWorker() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        activeProfile = nil
        worker = nil
        lastTargets.removeAll()
        return generation
    }

    /// Publishes `profile` as active for `token`, unless a newer generation has
    /// already superseded it (e.g. a stop()/start() that ran while our forced
    /// tick was in flight).
    private func publish(profile: FanProfile, token: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard generation == token else { return false }
        activeProfile = profile
        return true
    }

    private func isCurrent(_ token: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == token
    }
}

private extension NSLock {
    /// `NSLock.withLock` requires a newer SDK than this package's macOS 13
    /// deployment target guarantees; this is the same pattern without relying
    /// on that availability.
    func withLockUnchecked<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}

public final class DaemonController {
    private let runner: CommandRunner
    private let profileManager: ProfileManager

    public init(runner: CommandRunner, profileManager: ProfileManager) {
        self.runner = runner
        self.profileManager = profileManager
    }

    public func handle(_ request: DaemonRequest) throws -> String {
        switch request {
        case .profile(let profile):
            return try profileManager.start(profile)
        case .sensors:
            return profileManager.sensorStatus()
        case .auto:
            profileManager.stop()
            return try runner.run(.auto)
        case .set(let rpm):
            profileManager.stop()
            return try runner.run(.set(rpm))
        case .max:
            profileManager.stop()
            return try runner.run(.max)
        case .status:
            let base = try runner.run(.status)
            if let profile = profileManager.activeProfileName {
                return base + "\nActive profile: \(profile)"
            }
            return base
        }
    }
}
