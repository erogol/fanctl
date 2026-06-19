import Foundation

public final class ProfileManager {
    private let controller: FanController
    private let reader: TemperatureReader
    private let sleep: (TimeInterval) -> Void
    private let log: (String) -> Void
    private var activeProfile: FanProfile?
    private var worker: Thread?
    private var stopRequested = false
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

    public var activeProfileName: String? { activeProfile?.rawValue }

    public func sensorStatus() -> String {
        let readings = reader.readings()
        if readings.isEmpty { return "No valid temperature sensors found" }
        return readings.map { "\($0.key): \($0.celsius)°C" }.joined(separator: "\n")
    }

    public func start(_ profile: FanProfile) throws -> String {
        stop()
        _ = try tick(profile: profile, forceWrite: true)
        activeProfile = profile
        stopRequested = false
        worker = Thread { [weak self] in
            guard let self else { return }
            while !self.stopRequested {
                do { _ = try self.tick(profile: profile, forceWrite: false) }
                catch { self.log("profile \(profile.rawValue) tick failed: \(error)") }
                self.sleep(2.0)
            }
        }
        worker?.name = "fanctl-profile-\(profile.rawValue)"
        worker?.start()
        return "Started temperature-driven \(profile.rawValue) profile. Use 'fanctl auto' to stop."
    }

    public func stop() {
        stopRequested = true
        activeProfile = nil
        lastTargets = [:]
    }

    public func tick(profile: FanProfile, forceWrite: Bool) throws -> ProfileTickResult {
        let temp = try reader.controlTemperature()
        let fans = try controller.status()
        let curve = ThermalCurve.curve(for: profile)
        var targets: [Int: Int] = [:]
        var shouldWrite = forceWrite
        for fan in fans {
            let rawTarget = curve.targetRPM(temp: temp.celsius, fan: fan)
            let limited = rampLimitedTarget(rawTarget, fan: fan, emergency: temp.celsius >= 95)
            targets[fan.index] = limited
            if abs((lastTargets[fan.index] ?? fan.targetRPM) - limited) >= 150 { shouldWrite = true }
        }
        if shouldWrite {
            for fan in fans {
                guard let rpm = targets[fan.index] else { continue }
                try controller.setFan(index: fan.index, rpm: rpm)
            }
            lastTargets = targets
        }
        return ProfileTickResult(profile: profile, temperature: temp, targets: targets, wroteTargets: shouldWrite)
    }

    private func rampLimitedTarget(_ target: Int, fan: FanInfo, emergency: Bool) -> Int {
        if emergency { return fan.maxRPM }
        guard let previous = lastTargets[fan.index] else { return target }
        if target > previous { return min(target, previous + 700) }
        if target < previous { return max(target, previous - 500) }
        return target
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