import Foundation
import FanCtlCore

// Debug fixture states. Launch with --fixture <state> or FANCTL_FIXTURE=<state>.
// Every fixture is read-only: writes are always rejected, so fixture mode can
// never touch real fan hardware.
public enum FixtureState: String, CaseIterable {
    case normal
    case manual
    case profile
    case hot
    case critical
    case disconnected
    case noSensors = "no-sensors"
    case sensorFailure = "sensor-failure"
    case noFans = "no-fans"
    case disjointRange = "disjoint-range"
    case malformed
    case stale
    case loading
}

// Fixture transport: returns pre-defined responses for UI development/screenshots.
// Rejects ALL write commands — status and sensors are read-only.
public final class FixtureTransport: FanTransport, @unchecked Sendable {
    public let state: FixtureState

    private let lock = NSLock()
    private var statusCallCount = 0

    public init(state: FixtureState) {
        self.state = state
    }

    /// Number of status requests served so far (the `stale` fixture answers once).
    public var servedStatusRequests: Int {
        lock.lock()
        defer { lock.unlock() }
        return statusCallCount
    }

    public func send(_ request: DaemonRequest) async throws -> String {
        switch request {
        case .status: return try await statusBody()
        case .sensors: return try await sensorsBody()
        case .auto, .max, .set, .profile:
            throw FixtureError.writesRejected
        }
    }

    private func recordStatusCall() -> Int {
        lock.lock()
        defer { lock.unlock() }
        statusCallCount += 1
        return statusCallCount
    }

    private static let twoFansAuto = """
    Fan 0: 2148 RPM (target 2148, min 1200, max 5500, mode auto)
    Fan 1: 2203 RPM (target 2203, min 1200, max 5500, mode auto)
    """

    private static let normalSensors = """
    TC0P: 63°C
    TG0P: 58°C
    TC0E: 55°C
    """

    private func statusBody() async throws -> String {
        let call = recordStatusCall()
        switch state {
        case .loading:
            // Simulate a very slow response so the loading state is visible.
            try await Task.sleep(nanoseconds: 30_000_000_000)
            throw FixtureError.timeout
        case .disconnected:
            throw FixtureError.disconnected
        case .stale:
            // Answer exactly once, then go quiet so the UI ages deterministically
            // into the stale state (and after 30s into disconnected).
            if call == 1 { return Self.twoFansAuto }
            throw FixtureError.disconnected
        case .normal, .sensorFailure, .noSensors:
            return Self.twoFansAuto
        case .malformed:
            return """
            Fan 0: 2148 RPM (target 2148, min 1200, max ????, mode auto)
            Fan 1: 2203 RPM
            """
        case .noFans:
            return "No controllable fans found"
        case .disjointRange:
            // Fan ranges do not intersect, so there is no shared supported RPM.
            return """
            Fan 0: 1600 RPM (target 1600, min 1200, max 2000, mode auto)
            Fan 1: 3400 RPM (target 3400, min 3000, max 5500, mode auto)
            """
        case .manual:
            return """
            Fan 0: 3150 RPM (target 3200, min 1200, max 5500, mode manual)
            Fan 1: 3180 RPM (target 3200, min 1200, max 5500, mode manual)
            """
        case .profile:
            return """
            Fan 0: 2760 RPM (target 2760, min 1200, max 5500, mode auto)
            Fan 1: 2810 RPM (target 2810, min 1200, max 5500, mode auto)
            Active profile: balanced
            """
        case .hot:
            return """
            Fan 0: 4800 RPM (target 4800, min 1200, max 5500, mode auto)
            Fan 1: 4900 RPM (target 4900, min 1200, max 5500, mode auto)
            """
        case .critical:
            return """
            Fan 0: 5480 RPM (target 5500, min 1200, max 5500, mode auto)
            Fan 1: 5500 RPM (target 5500, min 1200, max 5500, mode auto)
            """
        }
    }

    private func sensorsBody() async throws -> String {
        switch state {
        case .loading:
            try await Task.sleep(nanoseconds: 30_000_000_000)
            throw FixtureError.timeout
        case .disconnected:
            throw FixtureError.disconnected
        case .stale:
            if servedStatusRequests <= 1 { return Self.normalSensors }
            throw FixtureError.disconnected
        case .sensorFailure:
            // Status succeeds, sensors fail: fan controls must stay available.
            throw FixtureError.sensorsUnavailable
        case .hot:
            return """
            TC0P: 88°C
            TG0P: 82°C
            TC0E: 79°C
            """
        case .critical:
            return """
            TC0P: 97°C
            TG0P: 96°C
            TC0E: 91°C
            """
        case .noSensors:
            return "No valid temperature sensors found"
        case .normal, .manual, .profile, .noFans, .malformed, .disjointRange:
            return Self.normalSensors
        }
    }
}

public enum FixtureError: Error, LocalizedError, Equatable {
    case writesRejected
    case disconnected
    case timeout
    case sensorsUnavailable

    public var errorDescription: String? {
        switch self {
        case .writesRejected: return "Fixture transport is read-only; writes are rejected"
        case .disconnected: return "Fixture: disconnected state (simulated)"
        case .timeout: return "Fixture: loading state timeout (simulated)"
        case .sensorsUnavailable: return "Fixture: temperature sensors unreadable (simulated)"
        }
    }
}