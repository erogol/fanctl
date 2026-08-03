import Foundation
import FanCtlCore

// Debug fixture states. Launch with --fixture <state> or FANCTL_FIXTURE=<state>.
public enum FixtureState: String, CaseIterable {
    case normal
    case manual
    case profile
    case hot
    case disconnected
    case noSensors = "no-sensors"
    case loading
}

// Fixture transport: returns pre-defined responses for UI development/screenshots.
// Rejects ALL write commands — status and sensors are read-only.
public final class FixtureTransport: FanTransport {
    public let state: FixtureState

    public init(state: FixtureState) {
        self.state = state
    }

    public func send(_ request: DaemonRequest) async throws -> String {
        switch request {
        case .status: return try await statusBody()
        case .sensors: return try await sensorsBody()
        case .auto, .max, .set, .profile:
            throw FixtureError.writesRejected
        }
    }

    private func statusBody() async throws -> String {
        switch state {
        case .loading:
            // Simulate a very slow response so the loading state is visible.
            try await Task.sleep(nanoseconds: 30_000_000_000)
            throw FixtureError.timeout
        case .disconnected:
            throw FixtureError.disconnected
        case .normal:
            return """
            Fan 0: 2148 RPM (target 2148, min 1200, max 5500, mode auto)
            Fan 1: 2203 RPM (target 2203, min 1200, max 5500, mode auto)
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
        case .noSensors:
            return """
            Fan 0: 2148 RPM (target 2148, min 1200, max 5500, mode auto)
            Fan 1: 2203 RPM (target 2203, min 1200, max 5500, mode auto)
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
        case .hot:
            return """
            TC0P: 88°C
            TG0P: 82°C
            TC0E: 79°C
            """
        case .noSensors:
            return "No valid temperature sensors found"
        default:
            return """
            TC0P: 63°C
            TG0P: 58°C
            TC0E: 55°C
            """
        }
    }
}

public enum FixtureError: Error, LocalizedError, Equatable {
    case writesRejected
    case disconnected
    case timeout

    public var errorDescription: String? {
        switch self {
        case .writesRejected: return "Fixture transport is read-only; writes are rejected"
        case .disconnected: return "Fixture: disconnected state (simulated)"
        case .timeout: return "Fixture: loading state timeout (simulated)"
        }
    }
}
