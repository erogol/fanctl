import Foundation
import FanCtlCore

// Lightweight error used by parsers so Result<T, ParseError> compiles.
public struct ParseError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ message: String) { self.description = message }
}

// MARK: - Parsed status from daemon response body

public struct ParsedFanStatus: Equatable {
    public let fans: [FanInfo]
    public let activeProfile: FanProfile?
    public let rawResponse: String
    public let timestamp: Date

    public init(fans: [FanInfo], activeProfile: FanProfile?, rawResponse: String, timestamp: Date) {
        self.fans = fans
        self.activeProfile = activeProfile
        self.rawResponse = rawResponse
        self.timestamp = timestamp
    }

    public var controlMode: ControlMode {
        if let p = activeProfile { return .profile(p) }
        guard !fans.isEmpty else { return .automatic }
        let anyManual = fans.contains { $0.manualMode }
        if !anyManual { return .automatic }
        let targets = Set(fans.map(\.targetRPM))
        return .manual(targetRPM: targets.count == 1 ? targets.first : nil)
    }

    public var commonRPMRange: RPMRange {
        guard !fans.isEmpty else { return .unavailable }
        let lower = fans.map(\.minRPM).max()!
        let upper = fans.map(\.maxRPM).min()!
        if lower > upper { return .unavailable }
        if lower == upper { return .single(lower) }
        return .range(lower...upper)
    }

    public var hasFans: Bool { !fans.isEmpty }
}

// MARK: - Common RPM range

public enum RPMRange: Equatable {
    case unavailable
    case single(Int)
    case range(ClosedRange<Int>)

    public var lowerBound: Int? {
        switch self {
        case .unavailable: return nil
        case .single(let v): return v
        case .range(let r): return r.lowerBound
        }
    }

    public var upperBound: Int? {
        switch self {
        case .unavailable: return nil
        case .single(let v): return v
        case .range(let r): return r.upperBound
        }
    }

    public var isAvailable: Bool {
        if case .unavailable = self { return false }
        return true
    }

    public var displayString: String {
        switch self {
        case .unavailable:
            return "No shared supported RPM"
        case .single(let v):
            return "\(formatted(v)) RPM (exact)"
        case .range(let r):
            return "\(formatted(r.lowerBound))–\(formatted(r.upperBound)) RPM"
        }
    }

    private func formatted(_ n: Int) -> String {
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        return fmt.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

// MARK: - Control mode

public enum ControlMode: Equatable {
    case automatic
    case profile(FanProfile)
    case manual(targetRPM: Int?)

    public var isAutomatic: Bool {
        if case .automatic = self { return true }
        return false
    }

    public var isNonAutomatic: Bool { !isAutomatic }

    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .profile(let p): return "\(p.rawValue.capitalized) profile"
        case .manual(.some(let rpm)): return "Manual: \(formattedRPM(rpm)) RPM"
        case .manual(.none): return "Manual control"
        }
    }

    /// Short, lowercase mode token for the menu bar. Deliberately lowercase so
    /// it can never be read as the uppercase temperature unit suffix
    /// (the old single-letter "C" for the cool profile rendered as "46°C C").
    public var compactModeLabel: String {
        switch self {
        case .automatic: return "auto"
        case .profile(let p): return Self.shortProfileName(p)
        case .manual: return "man"
        }
    }

    /// Profile names lowercased, clipped to 4 characters when longer than 5,
    /// so the whole menu bar string stays short.
    private static func shortProfileName(_ profile: FanProfile) -> String {
        let name = profile.rawValue.lowercased()
        return name.count > 5 ? String(name.prefix(4)) : name
    }
}

private func formattedRPM(_ rpm: Int) -> String {
    let fmt = NumberFormatter()
    fmt.numberStyle = .decimal
    return fmt.string(from: NSNumber(value: rpm)) ?? "\(rpm)"
}

// MARK: - Sensor status

public struct ParsedSensorStatus: Equatable {
    public let readings: [TemperatureReading]
    public let rawResponse: String
    public let timestamp: Date

    public init(readings: [TemperatureReading], rawResponse: String, timestamp: Date) {
        self.readings = readings
        self.rawResponse = rawResponse
        self.timestamp = timestamp
    }

    public var hottest: TemperatureReading? {
        readings.max(by: { $0.celsius < $1.celsius })
    }

    public var hasReadings: Bool { !readings.isEmpty }
}

// MARK: - Thermal descriptor (presentation label only, not daemon state)

public enum ThermalDescriptor: String, Equatable {
    case normal = "Normal"
    case warm = "Warm"
    case hot = "Hot"
    case critical = "95°C+"

    public static func from(celsius: Int) -> ThermalDescriptor {
        if celsius >= 95 { return .critical }
        if celsius >= 85 { return .hot }
        if celsius >= 70 { return .warm }
        return .normal
    }
}

// MARK: - Connection / freshness state

public enum ConnectionState: Equatable {
    case connecting
    case connected
    case stale
    case disconnected(String)

    public var isWritable: Bool {
        if case .connected = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .stale: return "Stale"
        case .disconnected: return "Disconnected"
        }
    }

    public var errorMessage: String? {
        if case .disconnected(let msg) = self { return msg }
        return nil
    }
}
